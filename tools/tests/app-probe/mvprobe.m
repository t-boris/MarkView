// Probe injected into a COPY of the Debug MarkView app (own bundle id, own HOME). It keeps every window fully
// transparent and click-through for the window server, runs a script of steps on the main queue, and writes
// snapshots and measurements to MV_PROBE_OUT. Nothing here is shown on the screen.
#import <objc/message.h>
#import <fcntl.h>
#import <sys/param.h>
#import <unistd.h>
#import "probe-steps.h"

/// `sheet on`: the steps act on the sheet attached to the window they would act on (a SwiftUI `.sheet` is a window of its own).
static BOOL OnSheet = NO;
static NSWindow *MainWindow(void) {
    NSWindow *base = PickedWindow();
    return OnSheet && base.attachedSheet ? base.attachedSheet : base;
}

static void LogElement(id k, NSWindow *w, int depth) {
    NSString *role = [k respondsToSelector:@selector(accessibilityRole)] ? [k accessibilityRole] : @"?";
    id label = AXLabel(k);
    id title = AXTitle(k);
    NSRect f = [k respondsToSelector:@selector(accessibilityFrame)] ? [k accessibilityFrame] : NSZeroRect;
    NSRect wf = [w convertRectFromScreen:f];
    CGFloat h = w.contentView.bounds.size.height;
    BOOL enabled = [k respondsToSelector:@selector(isAccessibilityEnabled)] ? [k isAccessibilityEnabled] : YES;
    // A toolbar button that is the current one says so in its value ("current", "open").
    id value = PlainText([k respondsToSelector:@selector(accessibilityValue)] ? [k accessibilityValue] : nil);
    if ([label length] || [title length] || [role isEqualToString:@"AXButton"])
        L(@"ax %*s%@ label=%@ title=%@ x=%.0f y=%.0f w=%.0f h=%.0f enabled=%d value=%@", depth, "", role, label, title, wf.origin.x, h - wf.origin.y - wf.size.height, wf.size.width, wf.size.height, enabled, [value isKindOfClass:NSString.class] ? value : @"");
}

static void DumpAX(id el, NSWindow *w, int depth, int *count) {
    if (depth > 14 || *count > 1500) return;
    NSArray *kids = nil;
    if ([el respondsToSelector:@selector(accessibilityChildren)]) kids = [el accessibilityChildren];
    for (id k in kids) {
        (*count)++;
        LogElement(k, w, depth);
        DumpAX(k, w, depth + 1, count);
    }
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

/// The main menu as the real app built it: one line per item with its path, key equivalent and enabled state.
static void DumpMenu(NSMenu *menu, NSString *path, int *count) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) continue;
        NSString *name = [path stringByAppendingFormat:@"%@%@", path.length ? @" > " : @"", item.title];
        NSString *mods = [NSString stringWithFormat:@"%@%@%@%@",
                          (item.keyEquivalentModifierMask & NSEventModifierFlagControl) ? @"ctrl+" : @"",
                          (item.keyEquivalentModifierMask & NSEventModifierFlagOption) ? @"opt+" : @"",
                          (item.keyEquivalentModifierMask & NSEventModifierFlagShift) ? @"shift+" : @"",
                          (item.keyEquivalentModifierMask & NSEventModifierFlagCommand) ? @"cmd+" : @""];
        (*count)++;
        L(@"menu %@ key=%@%@ enabled=%d", name, item.keyEquivalent.length ? mods : @"", item.keyEquivalent, item.isEnabled);
        if (item.submenu) DumpMenu(item.submenu, name, count);
    }
}

static NSTimeInterval StepMenu(const ProbeStep *s) {
    int n = 0;
    DumpMenu(NSApp.mainMenu, @"", &n);
    L(@"menu total %d", n);
    return StepDelay;
}

/// The pop-up buttons of the window, in view order. A toolbar `Menu` is one: SwiftUI fills its NSMenu only when it opens.
static void CollectPopUps(NSView *v, NSMutableArray<NSPopUpButton *> *found) {
    if ([v isKindOfClass:NSPopUpButton.class]) [found addObject:(NSPopUpButton *)v];
    for (NSView *k in v.subviews) CollectPopUps(k, found);
}

/// Tells the menu's delegate that the menu is about to open, so that SwiftUI fills it.
static void AnnounceOpening(NSPopUpButton *button) {
    id delegate = button.menu.delegate;
    SEL willShow = NSSelectorFromString(@"popUpButtonCell:willShowMenu:");
    if ([delegate respondsToSelector:willShow]) ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, willShow, button.cell, button.menu);
    if ([delegate respondsToSelector:@selector(menuWillOpen:)]) [delegate menuWillOpen:button.menu];
}

/// Runs the action of the first item of `menu` titled `title`, looking into its submenus too (a submenu is filled by its own
/// delegate when it is about to open); NO when the menu does not offer it.
static BOOL ChooseInMenu(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) {
            id delegate = item.submenu.delegate;
            if ([delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [delegate menuNeedsUpdate:item.submenu];
            if ([delegate respondsToSelector:@selector(menuWillOpen:)]) [delegate menuWillOpen:item.submenu];
            if (ChooseInMenu(item.submenu, title)) return YES;
            continue;
        }
        if (![item.title isEqualToString:title]) continue;
        if (!item.isEnabled) { L(@"menuchoose %@: disabled", title); return YES; }
        [menu performActionForItemAtIndex:[menu indexOfItem:item]];
        L(@"menuchoose %@: chosen", title);
        return YES;
    }
    return NO;
}

/// Runs the action of the first item titled `title`; NO when no button's menu offers it.
static BOOL ChooseOffered(NSArray<NSPopUpButton *> *popUps, NSString *title) {
    for (NSPopUpButton *button in popUps) {
        if (ChooseInMenu(button.menu, title)) return YES;
    }
    return NO;
}

/// Chooses `title` in the first toolbar menu that offers it, without opening the menu: the menu's delegate is told it is about to open, as it is
/// just before the menu is shown, SwiftUI fills the menu a moment later, and the item's action runs as a click on it would run it. Nothing
/// appears on the screen and no tracking loop starts.
static void ChooseInToolbarMenu(NSWindow *w, NSString *title) {
    NSMutableArray<NSPopUpButton *> *popUps = [NSMutableArray array];
    CollectPopUps(w.contentView, popUps);
    for (NSPopUpButton *button in popUps) AnnounceOpening(button);
    After(0.4, ^{
        if (!ChooseOffered(popUps, title)) L(@"menuchoose %@: no toolbar menu offers it (%lu pop-up buttons)", title, (unsigned long)popUps.count);
    });
}

/// `menuchoose Review`: chooses that item in the toolbar menu of the picked window that offers it (a SwiftUI `Menu` button).
static NSTimeInterval StepMenuChoose(const ProbeStep *s) {
    NSString *title = Argument(s);
    if (s->window) ChooseInToolbarMenu(s->window, title); else L(@"menuchoose %@: no window", title);
    return 1.2;
}

/// `sheet on` / `sheet off`: the steps that follow act on the picked window's attached sheet (snap, ax, clicklabel to dismiss it) or on the window again.
static NSTimeInterval StepSheet(const ProbeStep *s) {
    OnSheet = [s->parts[1] isEqualToString:@"on"];
    L(@"sheet %@: %@", s->parts[1], s->window.attachedSheet ? NSStringFromClass([s->window.attachedSheet class]) : @"no sheet attached");
    return StepDelay;
}

/// The view the window's hit test finds at a point given in content coordinates (top-left origin).
static NSView *ViewAt(NSWindow *w, CGFloat x, CGFloat yTop) {
    NSView *cv = w.contentView;
    return [cv.superview hitTest:[cv.superview convertPoint:WindowPoint(w, x, yTop) fromView:nil]];
}

static NSView *Enclosing(NSView *v, Class cls) {
    while (v && ![v isKindOfClass:cls]) v = v.superview;
    return v;
}

/// `scroll x y dy`: scrolls the scroll view under the point (content coordinates, top-left origin) by dy points, down when
/// positive, so an element below the window's height can be looked at and clicked.
static NSTimeInterval StepScroll(const ProbeStep *s) {
    NSArray<NSString *> *p = s->parts;
    if (!s->window) return 0.4;
    NSScrollView *sv = (NSScrollView *)Enclosing(ViewAt(s->window, p[1].doubleValue, p[2].doubleValue), [NSScrollView class]);
    if (!sv) { L(@"scroll: no scroll view at %@,%@", p[1], p[2]); return 0.4; }
    NSClipView *clip = sv.contentView;
    NSRect b = clip.bounds;
    b.origin.y += clip.isFlipped ? p[3].doubleValue : -p[3].doubleValue;
    [clip scrollToPoint:[clip constrainBoundsRect:b].origin];
    [sv reflectScrolledClipView:clip];
    L(@"scroll: %@ at %.0f", NSStringFromClass([sv class]), clip.bounds.origin.y);
    return 0.4;
}

/// The window's text view that has the focus. A click in a window that is not key does not give a text view the focus; the view
/// under the last click takes it.
static id FocusedResponder(NSWindow *w) {
    id responder = w.firstResponder;
    if (w && ![responder isKindOfClass:[NSTextView class]]) {
        NSView *v = Enclosing(ViewAt(w, LastClick.x, LastClick.y), [NSTextView class]);
        if (v && [w makeFirstResponder:v]) responder = v;
    }
    return responder;
}

/// `type Some words`: inserts the text into the picked window's text field that has the focus (click it first with `clicklabel`),
/// as typing would; the probe's app never has the keyboard, so no key event would reach it.
static NSTimeInterval StepType(const ProbeStep *s) {
    NSString *text = [s->line substringFromIndex:s->parts.firstObject.length + 1];
    id responder = FocusedResponder(s->window);
    if ([responder isKindOfClass:[NSTextView class]]) {
        [(NSTextView *)responder insertText:text replacementRange:((NSTextView *)responder).selectedRange];
        L(@"type: %lu characters into %@", (unsigned long)text.length, NSStringFromClass([responder class]));
    } else L(@"type: no text field has the focus (%@)", responder ? NSStringFromClass([responder class]) : @"nil");
    return 0.3;
}

static NSTimeInterval StepClose(const ProbeStep *s) {
    NSWindow *w = s->window;
    if (w) { L(@"close '%@'", w.title); [w performClose:nil]; } else L(@"close: no window");
    // The probe's app gets no events of its own, so the last one (which names this window) would stay NSApp.currentEvent and
    // keep the closed window alive: one empty event replaces it.
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0
                                     windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
    return StepDelay;
}

/// `fds <part>`: the open file descriptors whose path holds the text.
static NSTimeInterval StepFileDescriptors(const ProbeStep *s) {
    NSString *part = Argument(s);
    int count = 0, limit = getdtablesize();
    char path[MAXPATHLEN];
    for (int fd = 0; fd < limit; fd++)
        if (fcntl(fd, F_GETPATH, path) == 0 && strstr(path, part.UTF8String)) { count++; L(@"  fd %d %s", fd, path); }
    L(@"fds '%@': %d open", part, count);
    return StepDelay;
}

/// A step with fewer arguments than it reads stops this probe.
static const BOOL ChecksArguments = YES;

static const StepEntry *FindStep(NSString *name) {
    static const StepEntry steps[] = {
        {"ax", StepAX, 0}, {"menu", StepMenu, 0}, {"menuchoose", StepMenuChoose, 1}, {"sheet", StepSheet, 1},
        {"clickcontains", StepClickLabel, 1}, {"scroll", StepScroll, 3}, {"type", StepType, 1}, {"close", StepClose, 0},
        {"fds", StepFileDescriptors, 1},
    };
    return EntryNamed(steps, sizeof(steps) / sizeof(*steps), name) ?: SharedStep(name);
}
