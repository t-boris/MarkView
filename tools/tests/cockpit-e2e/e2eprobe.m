// Copy of tools/tests/app-probe/mvprobe.m with the steps the Cockpit end-to-end checks need (selectors, setting text,
// pressing buttons in sheets, waiting for a label or a file). Injected into a COPY of the Debug MarkView app (own bundle id, own
// HOME): every window is fully transparent and click-through for the window server, a script of steps runs on the main queue,
// and snapshots and measurements go to MV_PROBE_OUT. Nothing here is shown on the screen. What both probes share is in
// ../app-probe/probe-core.h and probe-steps.h.
#import "../app-probe/probe-steps.h"

static NSWindow *MainWindow(void) {
    return PickedWindow();
}

static void LogElement(id k, NSWindow *w, int depth) {
    NSString *role = [k respondsToSelector:@selector(accessibilityRole)] ? [k accessibilityRole] : @"?";
    NSString *label = [k respondsToSelector:@selector(accessibilityLabel)] ? [k accessibilityLabel] : nil;
    NSString *title = [k respondsToSelector:@selector(accessibilityTitle)] ? [k accessibilityTitle] : nil;
    NSRect f = [k respondsToSelector:@selector(accessibilityFrame)] ? [k accessibilityFrame] : NSZeroRect;
    NSRect wf = [w convertRectFromScreen:f];
    CGFloat h = w.contentView.bounds.size.height;
    if (label.length || title.length || [role isEqualToString:@"AXButton"])
        L(@"ax %*s%@ label=%@ title=%@ x=%.0f y=%.0f w=%.0f h=%.0f", depth, "", role, label, title, wf.origin.x, h - wf.origin.y - wf.size.height, wf.size.width, wf.size.height);
}

static void DumpAX(id el, NSWindow *w, int depth, int *count) {
    if (depth > 14 || *count > 400) return;
    NSArray *kids = nil;
    if ([el respondsToSelector:@selector(accessibilityChildren)]) kids = [el accessibilityChildren];
    for (id k in kids) {
        (*count)++;
        LogElement(k, w, depth);
        DumpAX(k, w, depth + 1, count);
    }
}

// ---- Selector based steps -----------------------------------------------------------------------------------------------
// Selectors: label:<exact label or title>, has:<substring of label, title or value>, role:<AXRole>[#n] (n-th of that role).

static NSString *Str(id v) {
    if ([v isKindOfClass:NSAttributedString.class]) return [v string];
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [v stringValue];
    return nil;
}

static void Collect(id el, int depth, NSMutableArray *out) {
    if (depth > 40 || out.count > 8000) return;
    NSArray *kids = [el respondsToSelector:@selector(accessibilityChildren)] ? [el accessibilityChildren] : nil;
    for (id k in kids) {
        [out addObject:k];
        Collect(k, depth + 1, out);
    }
}

static NSArray *WindowElements(NSWindow *w) {
    if (!w) return @[];
    [NSApp accessibilitySetValue:@YES forAttribute:@"AXEnhancedUserInterface"];
    NSMutableArray *out = [NSMutableArray array];
    Collect(w.contentView, 0, out);
    return out;
}

static NSString *RoleOf(id k) { return [k respondsToSelector:@selector(accessibilityRole)] ? Str([k accessibilityRole]) : nil; }
static NSString *LabelOf(id k) { return [k respondsToSelector:@selector(accessibilityLabel)] ? Str([k accessibilityLabel]) : nil; }
static NSString *TitleOf(id k) { return [k respondsToSelector:@selector(accessibilityTitle)] ? Str([k accessibilityTitle]) : nil; }
static NSString *ValueOf(id k) { return [k respondsToSelector:@selector(accessibilityValue)] ? Str([k accessibilityValue]) : nil; }

/// Whether the element is one the selector's kind and argument describe.
static BOOL Matches(id k, NSString *kind, NSString *arg) {
    NSString *l = LabelOf(k), *t = TitleOf(k), *v = ValueOf(k);
    if ([kind isEqualToString:@"label"]) return [l isEqualToString:arg] || [t isEqualToString:arg];
    if ([kind isEqualToString:@"has"]) return [l containsString:arg] || [t containsString:arg] || [v containsString:arg];
    return [kind isEqualToString:@"role"] && [RoleOf(k) isEqualToString:arg];
}

static id Select(NSArray *elements, NSString *selector) {
    NSRange colon = [selector rangeOfString:@":"];
    if (colon.location == NSNotFound) return nil;
    NSString *kind = [selector substringToIndex:colon.location], *arg = [selector substringFromIndex:colon.location + 1];
    int index = 0;
    if ([kind isEqualToString:@"role"]) {
        NSRange hash = [arg rangeOfString:@"#"];
        if (hash.location != NSNotFound) { index = [[arg substringFromIndex:hash.location + 1] intValue]; arg = [arg substringToIndex:hash.location]; }
    }
    int seen = 0;
    for (id k in elements) {
        if (Matches(k, kind, arg) && seen++ == index) return k;
    }
    return nil;
}

/// Windows to search for a selector: the picked one, its sheet, then every other window (alerts and panels).
static NSArray<NSWindow *> *SearchWindows(NSWindow *picked) {
    NSMutableArray *a = [NSMutableArray array];
    if (picked.attachedSheet) [a addObject:picked.attachedSheet];
    if (picked) [a addObject:picked];
    for (NSWindow *x in NSApp.windows) if (![a containsObject:x] && x.contentView) [a addObject:x];
    return a;
}

static id FindAnywhere(NSWindow *picked, NSString *selector, NSWindow **foundIn) {
    for (NSWindow *x in SearchWindows(picked)) {
        id k = Select(WindowElements(x), selector);
        if (k) { if (foundIn) *foundIn = x; return k; }
    }
    return nil;
}

static void PressElement(id k, NSWindow *w) {
    NSRect wf = [w convertRectFromScreen:[k accessibilityFrame]];
    CGFloat x = NSMidX(wf), y = w.contentView.bounds.size.height - NSMidY(wf);
    Click(w, x, y);
}

static void CollectViews(NSView *root, Class cls, NSMutableArray *out) {
    if ([root isKindOfClass:cls]) [out addObject:root];
    for (NSView *v in root.subviews) CollectViews(v, cls, out);
}

static NSTimeInterval StepAX(const ProbeStep *s) {
    NSWindow *w = s->window;
    if (w) {
        [NSApp accessibilitySetValue:@YES forAttribute:@"AXEnhancedUserInterface"];
        int n = 0;
        DumpAX(w.contentView, w, 0, &n);
        L(@"ax total %d", n);
    }
    return StepDelay;
}

/// One line of `dump`; nothing for an element that says nothing and takes no input.
static void AppendElement(NSMutableString *text, id k) {
    NSString *r = RoleOf(k), *l = LabelOf(k), *t = TitleOf(k), *v = ValueOf(k);
    BOOL input = [r isEqualToString:@"AXTextField"] || [r isEqualToString:@"AXTextArea"] || [r isEqualToString:@"AXPopUpButton"];
    if (!(l.length || t.length || v.length) && !input) return;
    NSString *ph = [k respondsToSelector:@selector(accessibilityPlaceholderValue)] ? Str([k accessibilityPlaceholderValue]) : nil;
    [text appendFormat:@"%@ | label=%@ | title=%@ | value=%@%@\n", r, l, t, v, ph.length ? [NSString stringWithFormat:@" | placeholder=%@", ph] : @""];
}

/// `dump <file>`: every accessibility element of the picked window and its sheet, one per line.
static NSTimeInterval StepDump(const ProbeStep *s) {
    NSString *path = Argument(s);
    NSMutableString *text = [NSMutableString string];
    for (NSWindow *x in SearchWindows(s->window)) {
        [text appendFormat:@"== window %@ '%@' sheet=%d\n", NSStringFromClass([x class]), x.title, x.isSheet];
        for (id k in WindowElements(x)) AppendElement(text, k);
    }
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    L(@"dump %@ (%lu chars)", path.lastPathComponent, (unsigned long)text.length);
    return StepDelay;
}

/// `press <selector>`: a real click on the first element the selector finds (the picked window, its sheet, any window).
static NSTimeInterval StepPress(const ProbeStep *s) {
    NSString *sel = Argument(s);
    NSWindow *in = nil;
    id k = FindAnywhere(s->window, sel, &in);
    if (k) {
        // The accessibility press works for a control that is scrolled out of view; a click needs it on the screen.
        BOOL pressed = [k respondsToSelector:@selector(accessibilityPerformPress)] && [k accessibilityPerformPress];
        L(@"press %@ ok via %@ (value before: %@)", sel, pressed ? @"AXPress" : @"click", ValueOf(k));
        if (!pressed) PressElement(k, in);
    } else L(@"press %@: NOT FOUND", sel);
    return 0.6;
}

static NSTimeInterval StepValue(const ProbeStep *s) {
    NSString *sel = Argument(s);
    id k = FindAnywhere(s->window, sel, NULL);
    L(@"value %@ = %@", sel, k ? (ValueOf(k) ?: @"(nil)") : @"NOT FOUND");
    return StepDelay;
}

/// `settext <selector> | <text>`: sets the value of a text field or text editor through accessibility, then reads it back.
static NSTimeInterval StepSetText(const ProbeStep *s) {
    NSString *rest = [s->line substringFromIndex:8];
    NSRange bar = [rest rangeOfString:@" | "];
    NSString *sel = bar.location == NSNotFound ? rest : [rest substringToIndex:bar.location];
    NSString *text = bar.location == NSNotFound ? @"" : [rest substringFromIndex:bar.location + 3];
    id k = FindAnywhere(s->window, sel, NULL);
    if (!k) L(@"settext %@: NOT FOUND", sel);
    else {
        if ([k respondsToSelector:@selector(setAccessibilityValue:)]) [k setAccessibilityValue:text];
        else L(@"settext %@: element does not accept a value", sel);
        L(@"settext %@ -> read back '%@'", sel, ValueOf(k));
    }
    return 0.5;
}

static void InsertIntoFirstResponder(NSWindow *w, id element, NSString *selector, NSString *text) {
    id r = w.firstResponder;
    L(@"typefocus %@: first responder %@", selector, NSStringFromClass([r class]));
    if ([r respondsToSelector:@selector(insertText:replacementRange:)])
        [r insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
    else if ([r respondsToSelector:@selector(insertText:)]) [r insertText:text];
    L(@"typefocus %@ -> read back '%@'", selector, ValueOf(element));
}

/// `typefocus <selector> | <text>`: click the element to focus it, then insert the text into the first responder.
static NSTimeInterval StepTypeFocus(const ProbeStep *s) {
    NSString *rest = [s->line substringFromIndex:10];
    NSRange bar = [rest rangeOfString:@" | "];
    NSString *sel = [rest substringToIndex:bar.location], *text = [rest substringFromIndex:bar.location + 3];
    NSWindow *in = nil;
    id k = FindAnywhere(s->window, sel, &in);
    if (!k) L(@"typefocus %@: NOT FOUND", sel);
    else {
        [in makeKeyWindow];
        PressElement(k, in);
        After(0.4, ^{ InsertIntoFirstResponder(in, k, sel, text); });
    }
    return 1.0;
}

static NSDate *WaitDeadline;

/// Runs the current step again in half a second.
static NSTimeInterval AskAgain(void) {
    Step--;
    return 0.5;
}

/// `waitfor <seconds> <selector>`: continues when the selector finds an element (waitgone: when it finds none), or after the time.
static NSTimeInterval StepWaitFor(const ProbeStep *s) {
    NSString *cmd = s->parts.firstObject;
    BOOL gone = [cmd isEqualToString:@"waitgone"];
    NSRange sp = [[s->line substringFromIndex:cmd.length + 1] rangeOfString:@" "];
    NSString *rest = [s->line substringFromIndex:cmd.length + 1];
    NSTimeInterval secs = [[rest substringToIndex:sp.location] doubleValue];
    NSString *sel = [rest substringFromIndex:sp.location + 1];
    if (!WaitDeadline) WaitDeadline = [NSDate dateWithTimeIntervalSinceNow:secs];
    BOOL found = FindAnywhere(s->window, sel, NULL) != nil;
    if (found != gone) L(@"%@ %@: satisfied (%.0fs left)", cmd, sel, [WaitDeadline timeIntervalSinceNow]);
    else if ([WaitDeadline timeIntervalSinceNow] < 0) L(@"%@ %@: TIMEOUT", cmd, sel);
    else return AskAgain();
    WaitDeadline = nil;
    return StepDelay;
}

/// `waitfile <seconds> <path>`
static NSTimeInterval StepWaitFile(const ProbeStep *s) {
    NSString *rest = [s->line substringFromIndex:9];
    NSRange sp = [rest rangeOfString:@" "];
    NSTimeInterval secs = [[rest substringToIndex:sp.location] doubleValue];
    NSString *path = [rest substringFromIndex:sp.location + 1];
    if (!WaitDeadline) WaitDeadline = [NSDate dateWithTimeIntervalSinceNow:secs];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) L(@"waitfile %@: present", path.lastPathComponent);
    else if ([WaitDeadline timeIntervalSinceNow] < 0) L(@"waitfile %@: TIMEOUT", path.lastPathComponent);
    else return AskAgain();
    WaitDeadline = nil;
    return StepDelay;
}

static void ChoosePopUpItem(NSPopUpButton *b, int n, int item) {
    L(@"popup %d items: %@", n, [b.itemTitles componentsJoinedByString:@" | "]);
    if (item < b.numberOfItems) {
        [b selectItemAtIndex:item];
        [NSApp sendAction:b.action to:b.target from:b];
        L(@"popup %d -> %@", n, b.titleOfSelectedItem);
    } else L(@"popup %d: no item %d", n, item);
}

/// `popup <n> <item>`: picks item `item` (0-based) of the n-th pop-up button of the picked window (a SwiftUI Picker), as a click would.
static NSTimeInterval StepPopUp(const ProbeStep *s) {
    NSMutableArray *popups = [NSMutableArray array];
    if (s->window) CollectViews(s->window.contentView, [NSPopUpButton class], popups);
    int n = s->parts[1].intValue, item = s->parts[2].intValue;
    if (n < (int)popups.count) ChoosePopUpItem(popups[n], n, item);
    else L(@"popup %d: NOT FOUND (%lu pop-ups)", n, (unsigned long)popups.count);
    return 0.6;
}

/// A normal quit, so the app stops its own children (the Cockpit's Temporal server and Postgres); `_exit` only if it hangs.
static NSTimeInterval StepTerminate(const ProbeStep *s) {
    L(@"terminate");
    // Not from this main-queue block: quitting runs a nested loop, and the app's own quit work (Tasks on the main actor) cannot
    // run while a main-queue block is still being drained. A run-loop timer calls it instead; a global queue is the safety net.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ L(@"terminate timed out"); _exit(0); });
    [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0.2];
    return NoNextStep;
}

static NSTimeInterval StepLog(const ProbeStep *s) {
    L(@"-- %@", [s->line substringFromIndex:4]);
    return StepDelay;
}

static const BOOL ChecksArguments = NO;

static const StepEntry *FindStep(NSString *name) {
    static const StepEntry steps[] = {
        {"ax", StepAX, 0}, {"dump", StepDump, 1}, {"press", StepPress, 1}, {"value", StepValue, 1}, {"settext", StepSetText, 1},
        {"typefocus", StepTypeFocus, 1}, {"waitfor", StepWaitFor, 2}, {"waitgone", StepWaitFor, 2}, {"waitfile", StepWaitFile, 2},
        {"popup", StepPopUp, 2}, {"terminate", StepTerminate, 0}, {"log", StepLog, 1},
    };
    return EntryNamed(steps, sizeof(steps) / sizeof(*steps), name) ?: SharedStep(name);
}
