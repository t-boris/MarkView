// The steps both probes understand: picking and sizing a window, snapshots and layer motion, mouse and key events, and what the
// app's windows are. A probe lists them in its step table through `SharedStep`.
#import "probe-core.h"

/// The rest of the line after the step's name, without the surrounding spaces.
static NSString *Argument(const ProbeStep *s) {
    return [[s->line substringFromIndex:s->parts.firstObject.length + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

// ---- Views and pictures -------------------------------------------------------------------------------------------------

static NSView *FindView(NSView *root, NSString *needle) {
    if ([NSStringFromClass([root class]) containsString:needle]) return root;
    for (NSView *v in root.subviews) { NSView *f = FindView(v, needle); if (f) return f; }
    return nil;
}

static void WritePNG(NSBitmapImageRep *rep, NSString *name) {
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [png writeToFile:[OutDir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}

static void Snap(NSView *v, NSString *name) {
    NSRect b = v.bounds;
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:b];
    [v cacheDisplayInRect:b toBitmapImageRep:rep];
    WritePNG(rep, name);
    L(@"snap %@ %.0fx%.0f", name, b.size.width, b.size.height);
}

// The presentation layer tree of a view (what the render server shows now), drawn into a PNG.
static void PresentationFrame(NSView *v, NSString *name) {
    CALayer *layer = v.layer;
    if (!layer) { L(@"frame %@: no layer", name); return; }
    [CATransaction flush];
    CALayer *p = layer.presentationLayer ?: layer;
    size_t w = (size_t)v.bounds.size.width, h = (size_t)v.bounds.size.height;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(ctx, 0.08, 0.09, 0.12, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    [p renderInContext:ctx];
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    WritePNG([[NSBitmapImageRep alloc] initWithCGImage:img], name);
    CGImageRelease(img); CGContextRelease(ctx); CGColorSpaceRelease(cs);
    L(@"frame %@ %zux%zu", name, w, h);
}

static NSArray<NSValue *> *Positions(CALayer *root) {
    [CATransaction flush];
    NSMutableArray *a = [NSMutableArray array];
    for (CALayer *l in root.sublayers) {
        CALayer *p = l.presentationLayer;
        [a addObject:[NSValue valueWithPoint:p ? NSMakePoint(p.position.x, p.position.y) : NSMakePoint(-1e9, -1e9)]];
    }
    return a;
}

// ---- Accessibility ------------------------------------------------------------------------------------------------------

/// SwiftUI hands out attributed strings for some labels: the plain text of one, anything else as it is.
static id PlainText(id value) {
    return [value isKindOfClass:NSAttributedString.class] ? [value string] : value;
}
static id AXLabel(id el) { return PlainText([el respondsToSelector:@selector(accessibilityLabel)] ? [el accessibilityLabel] : nil); }
static id AXTitle(id el) { return PlainText([el respondsToSelector:@selector(accessibilityTitle)] ? [el accessibilityTitle] : nil); }

/// What `clicklabel` looks for, where it looks and what it found.
typedef struct {
    NSWindow *window;
    NSString *name;
    /// The label or title may only contain the name (`clickcontains`).
    BOOL contains;
    int visited;
    /// The centre of the element found (window content coordinates, top-left origin).
    CGPoint centre;
} AXSearch;

static BOOL TextMatches(id text, const AXSearch *search) {
    if (!search->contains) return [text isEqual:search->name];
    return [text isKindOfClass:NSString.class] && [(NSString *)text containsString:search->name];
}

/// Looks for the first accessibility element under `el` whose label or title is the searched name; NO when there is none.
static BOOL FindAX(id el, AXSearch *search, int depth) {
    if (depth > 14 || search->visited > 1500) return NO;
    NSArray *kids = [el respondsToSelector:@selector(accessibilityChildren)] ? [el accessibilityChildren] : nil;
    for (id k in kids) {
        search->visited++;
        id label = AXLabel(k), title = AXTitle(k);
        if (TextMatches(label, search) || TextMatches(title, search)) {
            NSRect wf = [search->window convertRectFromScreen:[k accessibilityFrame]];
            search->centre = CGPointMake(NSMidX(wf), search->window.contentView.bounds.size.height - NSMidY(wf));
            return YES;
        }
        if (FindAX(k, search, depth + 1)) return YES;
    }
    return NO;
}

// ---- Steps --------------------------------------------------------------------------------------------------------------

static NSTimeInterval StepWait(const ProbeStep *s) {
    return s->parts[1].doubleValue;
}

static NSTimeInterval StepPick(const ProbeStep *s) {
    Pick = s->parts[1].intValue;
    PickTitle = nil;
    L(@"pick %d", Pick);
    return StepDelay;
}

static NSTimeInterval StepPickTitle(const ProbeStep *s) {
    PickTitle = Argument(s);
    L(@"picktitle %@", PickTitle);
    return StepDelay;
}

static NSTimeInterval StepKey(const ProbeStep *s) {
    NSWindow *w = s->window;
    if (w) { [w makeKeyWindow]; L(@"key: keyWindow=%d NSApp.keyWindow=%@ main=%d", w.isKeyWindow, NSApp.keyWindow ? @"set" : @"nil", w.isMainWindow); }
    return StepDelay;
}

static NSTimeInterval StepSize(const ProbeStep *s) {
    NSWindow *w = s->window;
    if (w) { [w setContentSize:NSMakeSize(s->parts[1].doubleValue, s->parts[2].doubleValue)]; [w setFrameOrigin:NSMakePoint(40, 40)]; L(@"size now %@", NSStringFromRect(w.contentView.bounds)); }
    return StepDelay;
}

static NSTimeInterval StepSnap(const ProbeStep *s) {
    if (s->window) Snap(s->window.contentView, s->parts[1]); else L(@"snap %@: no window", s->parts[1]);
    return StepDelay;
}

static NSView *BackdropView(NSWindow *w) {
    return w ? FindView(w.contentView, @"BackdropHostView") : nil;
}

static NSTimeInterval StepFrame(const ProbeStep *s) {
    NSView *b = BackdropView(s->window);
    if (b) PresentationFrame(b, s->parts[1]); else L(@"frame %@: no BackdropHostView", s->parts[1]);
    return StepDelay;
}

static NSArray<NSValue *> *MotionBefore;
static NSView *MotionView;

static void ReportMotion(void) {
    NSArray<NSValue *> *after = Positions(MotionView.layer);
    int moved = 0;
    for (NSUInteger i = 0; i < MIN(after.count, MotionBefore.count); i++) {
        NSPoint a = MotionBefore[i].pointValue, c = after[i].pointValue;
        if (fabs(a.x - c.x) > 0.5 || fabs(a.y - c.y) > 0.5) moved++;
    }
    L(@"motion end: %d of %lu layers moved; backdrop view size %@ hitTest(center)=%@", moved, (unsigned long)after.count, NSStringFromSize(MotionView.bounds.size),
      [MotionView hitTest:NSMakePoint(NSMidX(MotionView.frame), NSMidY(MotionView.frame))] ? @"NOT nil" : @"nil");
}

/// `motion begin` / `motion end`: how many of the backdrop's layers moved between the two.
static NSTimeInterval StepMotion(const ProbeStep *s) {
    NSView *b = BackdropView(s->window);
    if (!b) L(@"motion: no BackdropHostView");
    else if ([s->parts[1] isEqualToString:@"begin"]) { MotionView = b; MotionBefore = Positions(b.layer); L(@"motion begin %lu layers", (unsigned long)MotionBefore.count); }
    else if (MotionView) ReportMotion();
    return StepDelay;
}

static NSTimeInterval StepMove(const ProbeStep *s) {
    if (s->window) MoveTo(s->window, s->parts[1].doubleValue, s->parts[2].doubleValue);
    return StepDelay;
}

static NSTimeInterval StepClick(const ProbeStep *s) {
    CGFloat x = s->parts[1].doubleValue, y = s->parts[2].doubleValue;
    if (s->window) Click(s->window, x, y);
    return 0.2;
}

/// `hit x y`: the view AppKit's hit test finds at that point and its superview chain.
static NSTimeInterval StepHit(const ProbeStep *s) {
    NSWindow *w = s->window;
    if (!w) return StepDelay;
    NSPoint pt = WindowPoint(w, s->parts[1].doubleValue, s->parts[2].doubleValue);
    NSView *v = [w.contentView.superview hitTest:[w.contentView.superview convertPoint:pt fromView:nil]];
    NSMutableArray *chain = [NSMutableArray array];
    for (NSView *x = v; x && chain.count < 8; x = x.superview) [chain addObject:NSStringFromClass([x class])];
    L(@"hit %@,%@ -> %@", s->parts[1], s->parts[2], [chain componentsJoinedByString:@" < "]);
    return StepDelay;
}

/// Where the last `clicklabel` clicked, in content coordinates (top-left origin): `type` finds its text field there.
static CGPoint LastClick;

/// `clicklabel End-to-End QA`: clicks the first element with that accessibility label or title, wherever the layout put it.
/// `clickcontains BUG-124`: the same for the first element whose label or title contains the text (a row whose label is its texts put together).
static NSTimeInterval StepClickLabel(const ProbeStep *s) {
    NSString *name = Argument(s);
    NSWindow *w = s->window;
    if (!w) return 0.5;
    [NSApp accessibilitySetValue:@YES forAttribute:@"AXEnhancedUserInterface"];
    AXSearch search = { w, name, [s->parts.firstObject isEqualToString:@"clickcontains"], 0, CGPointZero };
    if (FindAX(w.contentView, &search, 0)) {
        L(@"clicklabel %@ at %.0f,%.0f", name, search.centre.x, search.centre.y);
        LastClick = search.centre;
        Click(w, search.centre.x, search.centre.y);
    } else L(@"clicklabel %@: not found", name);
    return 0.5;
}

/// `cmdkey 8` presses ⌘8 in the picked window (menu and .keyboardShortcut equivalents).
static NSTimeInterval StepCmdKey(const ProbeStep *s) {
    NSWindow *w = s->window;
    if (w && s->parts.count > 1) {
        NSString *c = s->parts[1];
        NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                                     timestamp:[NSProcessInfo processInfo].systemUptime windowNumber:w.windowNumber context:nil
                                    characters:c charactersIgnoringModifiers:c isARepeat:NO keyCode:0];
        // The main menu owns the key equivalents of `.keyboardShortcut` commands; an accessory-policy app does not route a key event to it by itself.
        if (![NSApp.mainMenu performKeyEquivalent:e]) [NSApp sendEvent:e];
    }
    return 0.3;
}

/// Mouse down at `from`, five drags towards `to`, mouse up (window content coordinates, top-left origin). The events are spread
/// over the run loop: a SwiftUI drag gesture only sees them when each is delivered in its own turn.
static void Drag(NSWindow *w, CGPoint from, CGPoint to) {
    MoveTo(w, from.x, from.y);
    SendMouse(w, NSEventTypeLeftMouseDown, WindowPoint(w, from.x, from.y), 1);
    for (int i = 1; i <= 5; i++) {
        After(0.06 * i, ^{
            SendMouse(w, NSEventTypeLeftMouseDragged, WindowPoint(w, from.x + (to.x - from.x) * i / 5, from.y + (to.y - from.y) * i / 5), 1);
        });
    }
    After(0.4, ^{ SendMouse(w, NSEventTypeLeftMouseUp, WindowPoint(w, to.x, to.y), 0); });
}

/// `drag x1 y1 x2 y2`.
static NSTimeInterval StepDrag(const ProbeStep *s) {
    NSArray<NSString *> *p = s->parts;
    if (s->window && p.count > 4) Drag(s->window, CGPointMake(p[1].doubleValue, p[2].doubleValue), CGPointMake(p[3].doubleValue, p[4].doubleValue));
    return 0.8;
}

static NSTimeInterval StepWindows(const ProbeStep *s) {
    for (NSWindow *x in NSApp.windows)
        L(@"window %@ title='%@' visible=%d alpha=%.1f sheet=%d frame=%@ attachedSheet=%@", NSStringFromClass([x class]), x.title, x.isVisible, x.alphaValue, x.isSheet,
          NSStringFromRect(x.frame), x.attachedSheet ? NSStringFromClass([x.attachedSheet class]) : @"-");
    L(@"modalWindow=%@ activationPolicy=%ld active=%d", NSApp.modalWindow ? NSStringFromClass([NSApp.modalWindow class]) : @"-", (long)NSApp.activationPolicy, NSApp.isActive);
    return StepDelay;
}

static NSTimeInterval StepOpenURL(const ProbeStep *s) {
    NSString *path = Argument(s);
    id d = NSApp.delegate;
    SEL sel = NSSelectorFromString(@"application:openURLs:");
    if ([d respondsToSelector:sel]) {
        L(@"openurl %@", path);
        [d application:NSApp openURLs:@[[NSURL fileURLWithPath:path]]];
    } else L(@"openurl: delegate %@ does not respond", NSStringFromClass([d class]));
    return StepDelay;
}

static NSTimeInterval StepAbortModal(const ProbeStep *s) {
    if (NSApp.modalWindow) { L(@"aborting modal %@", NSStringFromClass([NSApp.modalWindow class])); [NSApp abortModal]; }
    return StepDelay;
}

static NSTimeInterval StepQuit(const ProbeStep *s) {
    L(@"quit");
    _exit(0);
}

static const StepEntry *SharedStep(NSString *name) {
    static const StepEntry steps[] = {
        {"wait", StepWait, 1}, {"pick", StepPick, 1}, {"picktitle", StepPickTitle, 1}, {"key", StepKey, 0}, {"size", StepSize, 2},
        {"snap", StepSnap, 1}, {"frame", StepFrame, 1}, {"motion", StepMotion, 1}, {"move", StepMove, 2}, {"click", StepClick, 2},
        {"hit", StepHit, 2}, {"clicklabel", StepClickLabel, 1}, {"cmdkey", StepCmdKey, 1}, {"drag", StepDrag, 4},
        {"windows", StepWindows, 0}, {"openurl", StepOpenURL, 1}, {"abortmodal", StepAbortModal, 0}, {"quit", StepQuit, 0},
    };
    return EntryNamed(steps, sizeof(steps) / sizeof(*steps), name);
}
