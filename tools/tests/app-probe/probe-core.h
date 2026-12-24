// The machinery both probes share (app-probe/mvprobe.m and cockpit-e2e/e2eprobe.m): the log, windows that are hidden from the
// start, the choice of the window the steps act on, events, the step runner and the injection into the app. A probe includes
// this header once, then defines its own steps, `FindStep` and `MainWindow`.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static NSString *OutDir;
static FILE *LogF;
static NSArray<NSString *> *Script;
static NSUInteger Step;

static void L(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void L(NSString *fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    fprintf(LogF, "%s\n", s.UTF8String);
    fflush(LogF);
}

static void After(NSTimeInterval seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

// ---- Hidden windows -----------------------------------------------------------------------------------------------------

static void hideWindow(NSWindow *w) {
    if (![w isKindOfClass:[NSWindow class]]) return;
    w.alphaValue = 0;
    w.ignoresMouseEvents = YES;
    w.hasShadow = NO;
}

/// The designated initializers of NSWindow, exchanged with ones that hide the window as soon as it exists. After the exchange
/// the `mv_` selector names the original initializer.
@interface NSWindow (MVProbeHidden)
- (instancetype)mv_initWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)m backing:(NSBackingStoreType)b defer:(BOOL)d __attribute__((objc_method_family(init)));
- (instancetype)mv_initWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)m backing:(NSBackingStoreType)b defer:(BOOL)d screen:(NSScreen *)s __attribute__((objc_method_family(init)));
@end

@implementation NSWindow (MVProbeHidden)
- (instancetype)mv_initWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)m backing:(NSBackingStoreType)b defer:(BOOL)d {
    self = [self mv_initWithContentRect:r styleMask:m backing:b defer:d];
    hideWindow(self);
    return self;
}
- (instancetype)mv_initWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)m backing:(NSBackingStoreType)b defer:(BOOL)d screen:(NSScreen *)s {
    self = [self mv_initWithContentRect:r styleMask:m backing:b defer:d screen:s];
    hideWindow(self);
    return self;
}
@end

static void ExchangeInitializer(SEL original, SEL hidden) {
    method_exchangeImplementations(class_getInstanceMethod([NSWindow class], original), class_getInstanceMethod([NSWindow class], hidden));
}

// ---- System notifications --------------------------------------------------------------------------------------------------

/// The app would ask the person at this Mac for permission in the probe's name: the probe grants it without asking, and a
/// notification the app sends is written to the log instead of the screen.
static void CatchNotifications(void) {
    Class center = NSClassFromString(@"UNUserNotificationCenter");
    Method ask = class_getInstanceMethod(center, NSSelectorFromString(@"requestAuthorizationWithOptions:completionHandler:"));
    Method add = class_getInstanceMethod(center, NSSelectorFromString(@"addNotificationRequest:withCompletionHandler:"));
    if (ask) method_setImplementation(ask, imp_implementationWithBlock(^(id self, NSUInteger options, void (^done)(BOOL, NSError *)) {
        if (done) done(YES, nil);
    }));
    if (add) method_setImplementation(add, imp_implementationWithBlock(^(id self, id request, void (^done)(NSError *)) {
        id content = [request valueForKey:@"content"];
        L(@"system notification title='%@' body='%@'", [content valueForKey:@"title"], [content valueForKey:@"body"]);
        if (done) done(nil);
    }));
}

// ---- The window the steps act on ----------------------------------------------------------------------------------------

static int Pick = -1;
static NSString *PickTitle = nil;

/// A visible window with content that is not a panel, a popover or Settings.
static BOOL IsProjectWindow(NSWindow *w) {
    NSString *cn = NSStringFromClass([w class]);
    if (!w.isVisible || [cn containsString:@"Panel"] || [cn containsString:@"Popover"] || w.contentView == nil) return NO;
    return ![w.title containsString:@"Settings"];
}

static NSWindow *WindowTitled(NSString *part) {
    for (NSWindow *w in NSApp.windows) {
        if (w.isVisible && w.contentView && [w.title containsString:part]) return w;
    }
    return nil;
}

static NSArray<NSWindow *> *ProjectWindows(void) {
    NSMutableArray *eligible = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows) if (IsProjectWindow(w)) [eligible addObject:w];
    return eligible;
}

static NSWindow *LargestWindow(NSArray<NSWindow *> *windows) {
    NSWindow *best = nil;
    CGFloat bestArea = 0;
    for (NSWindow *w in windows) {
        CGFloat area = w.frame.size.width * w.frame.size.height;
        if (area > bestArea) { best = w; bestArea = area; }
    }
    return best;
}

/// The window chosen with `picktitle` or `pick`; the largest project window when nothing was chosen.
static NSWindow *PickedWindow(void) {
    if (PickTitle.length) return WindowTitled(PickTitle);
    NSArray<NSWindow *> *eligible = ProjectWindows();
    if (Pick >= 0 && eligible.count) return eligible[MIN((NSUInteger)Pick, eligible.count - 1)];
    return LargestWindow(eligible);
}

// ---- Mouse events (window content coordinates, top-left origin) ---------------------------------------------------------

static NSPoint WindowPoint(NSWindow *w, CGFloat x, CGFloat yTop) {
    NSView *cv = w.contentView;
    CGFloat y = cv.isFlipped ? yTop : cv.bounds.size.height - yTop;
    return [cv convertPoint:NSMakePoint(x, y) toView:nil];
}

static void SendMouse(NSWindow *w, NSEventType type, NSPoint location, CGFloat pressure) {
    NSEvent *e = [NSEvent mouseEventWithType:type location:location modifierFlags:0 timestamp:[NSProcessInfo processInfo].systemUptime
                                windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:pressure];
    [w sendEvent:e];
}

static void ClickAt(NSWindow *w, CGFloat x, CGFloat yTop, BOOL down) {
    SendMouse(w, down ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp, WindowPoint(w, x, yTop), down ? 1 : 0);
}

static void MoveTo(NSWindow *w, CGFloat x, CGFloat yTop) {
    NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:WindowPoint(w, x, yTop) modifierFlags:0 timestamp:[NSProcessInfo processInfo].systemUptime
                                windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0];
    [w sendEvent:e];
}

/// Moves to the point, presses the button and releases it a moment later.
static void Click(NSWindow *w, CGFloat x, CGFloat yTop) {
    MoveTo(w, x, yTop);
    ClickAt(w, x, yTop, YES);
    After(0.08, ^{ ClickAt(w, x, yTop, NO); });
}

// ---- The step runner ----------------------------------------------------------------------------------------------------

/// One line of the script, as a step sees it.
typedef struct {
    NSString *line;
    NSArray<NSString *> *parts;
    NSWindow *window;
} ProbeStep;

/// Runs a step and returns how long to wait before the next one; `NoNextStep` ends the script.
typedef NSTimeInterval (*StepHandler)(const ProbeStep *step);
static const NSTimeInterval NoNextStep = -DBL_MAX;
static const NSTimeInterval StepDelay = 0.05;

typedef struct {
    const char *name;
    StepHandler run;
    /// How many arguments the step reads after its name.
    int arguments;
} StepEntry;

static const StepEntry *EntryNamed(const StepEntry *entries, size_t count, NSString *name) {
    for (size_t i = 0; i < count; i++) if ([name isEqualToString:@(entries[i].name)]) return &entries[i];
    return NULL;
}

/// Each probe: the step with that name, the window its steps act on, and whether a step with too few arguments stops it.
static const StepEntry *FindStep(NSString *name);
static NSWindow *MainWindow(void);
static const BOOL ChecksArguments;

/// A step with fewer arguments than it reads is a script error: it is reported and the probe exits, because an exception in the
/// probed app is a crash with a system dialog on the screen of whoever runs the probe.
static void RequireArguments(const StepEntry *entry, NSArray<NSString *> *parts, NSString *line) {
    if (!ChecksArguments || !entry || (NSInteger)parts.count - 1 >= entry->arguments) return;
    L(@"script error at step %lu: '%@' needs %d argument(s), the line is '%@'; the probe stops", (unsigned long)Step, parts.firstObject, entry->arguments, line);
    _exit(2);
}

static void RunNext(void);

static void Later(NSTimeInterval s) {
    After(s, ^{ RunNext(); });
}

static void RunNext(void) {
    if (Step >= Script.count) { L(@"script finished"); return; }
    NSString *line = Script[Step++];
    NSArray<NSString *> *p = [line componentsSeparatedByString:@" "];
    const StepEntry *entry = FindStep(p.firstObject);
    RequireArguments(entry, p, line);
    for (NSWindow *w in NSApp.windows) hideWindow(w);
    ProbeStep step = { line, p, MainWindow() };
    NSTimeInterval delay = StepDelay;
    if (entry) delay = entry->run(&step);
    else L(@"unknown step: %@", line);
    if (delay != NoNextStep) Later(delay);
}

// ---- Injection ----------------------------------------------------------------------------------------------------------

/// Only the GUI process of MarkView is probed. Child processes of the app (the indexer, MCP servers) inherit the environment,
/// and so do the applications it launches (the QA native player starts an application of its own, through Launch Services, with
/// this environment): their windows must stay visible to the player's pictures and they must not run the script.
static BOOL IsProbedProcess(void) {
    for (NSString *a in [NSProcessInfo processInfo].arguments) if ([a hasPrefix:@"--"]) return NO;
    return strcmp(getprogname(), "MarkView") == 0;
}

/// The lines of the script file, without empty lines and `#` comments.
static NSArray<NSString *> *ScriptLines(const char *path) {
    NSString *text = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:path] encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *l in [text componentsSeparatedByString:@"\n"]) if (l.length && ![l hasPrefix:@"#"]) [lines addObject:l];
    return lines;
}

static void StartWhenLaunched(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        L(@"launched, %lu steps", (unsigned long)Script.count);
        Later(1.0);
    }];
}

__attribute__((constructor)) static void Init(void) {
    const char *script = getenv("MV_PROBE_SCRIPT");
    const char *out = getenv("MV_PROBE_OUT");
    if (!script || !out || !IsProbedProcess()) return;
    OutDir = [NSString stringWithUTF8String:out];
    [[NSFileManager defaultManager] createDirectoryAtPath:OutDir withIntermediateDirectories:YES attributes:nil error:nil];
    LogF = fopen([[OutDir stringByAppendingPathComponent:@"log.txt"] UTF8String], "w");
    Script = ScriptLines(script);

    ExchangeInitializer(@selector(initWithContentRect:styleMask:backing:defer:), @selector(mv_initWithContentRect:styleMask:backing:defer:));
    ExchangeInitializer(@selector(initWithContentRect:styleMask:backing:defer:screen:), @selector(mv_initWithContentRect:styleMask:backing:defer:screen:));
    CatchNotifications();
    StartWhenLaunched();
    // Whatever happens, the probe never outlives its script by more than a minute.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (getenv("MV_PROBE_SECONDS") ? atoi(getenv("MV_PROBE_SECONDS")) : 90) * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ L(@"watchdog exit"); _exit(3); });
}
