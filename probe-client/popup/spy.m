// Injected into the client to record how AppKit handles mouse clicks. SPY_FIX selects a change to try:
//   firstmouse: the rows of the popup accept a click although the popup is not the key window
//   unmodal:    the popup does not work while a dialog is open (the client without the change)
//   nonnative:  Qt draws the message boxes itself
//   panel:      the popup is a non-activating panel
//   panelonly:  the popup is a non-activating panel, and showing it does not activate the application
//   activate:   the popup activates the application with the call that replaces the deprecated one
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdio.h>

static FILE *spyFile;
static NSString *spyFix;

static NSString *describe(NSWindow *window)
{
    return window ? [NSString stringWithFormat:@"%@#%ld%@", window.className, (long)window.windowNumber, window.isKeyWindow ? @"(key)" : @""] : @"none";
}

static void spyLog(NSString *what)
{
    static NSTimeInterval begin = 0;
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (begin == 0) begin = now;
    fprintf(spyFile, "%7.3f %s | active=%d keyWindow=%s modalWindow=%s\n", now - begin, what.UTF8String, NSApp.active,
            describe(NSApp.keyWindow).UTF8String, describe(NSApp.modalWindow).UTF8String);
    fflush(spyFile);
}

static BOOL isClick(NSEvent *event) { return event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseUp; }
static const char *clickName(NSEvent *event) { return event.type == NSEventTypeLeftMouseDown ? "mouse down" : "mouse up"; }

static void swap(Class cls, SEL original, SEL replacement)
{
    method_exchangeImplementations(class_getInstanceMethod(cls, original), class_getInstanceMethod(cls, replacement));
}

static void installRowSpy(void)
{
    static BOOL installed = NO;
    const Class row = objc_getClass("NCActionRow");
    if (installed || !row) return;
    installed = YES;
    const Method up = class_getInstanceMethod(row, @selector(mouseUp:));
    void (*const originalUp)(id, SEL, NSEvent *) = (void (*)(id, SEL, NSEvent *))method_getImplementation(up);
    method_setImplementation(up, imp_implementationWithBlock(^(id self, NSEvent *event) {
        spyLog(@"    row gets mouse up");
        originalUp(self, @selector(mouseUp:), event);
        spyLog(@"    row has handled mouse up");
    }));
    class_addMethod(row, @selector(mouseDown:), imp_implementationWithBlock(^(id self, NSEvent *event) {
        spyLog(@"    row gets mouse down");
        struct objc_super parent = {self, [NSView class]};
        ((void (*)(struct objc_super *, SEL, NSEvent *))objc_msgSendSuper)(&parent, @selector(mouseDown:), event);
    }), "v@:@");
    const BOOL accept = [spyFix isEqualToString:@"firstmouse"];
    class_addMethod(row, @selector(acceptsFirstMouse:), imp_implementationWithBlock(^BOOL(id self, NSEvent *event) {
        spyLog([NSString stringWithFormat:@"    row is asked whether it accepts the first click: %d", accept]);
        return accept;
    }), "B@:@");
    if ([spyFix isEqualToString:@"unmodal"]) {
        class_addMethod(objc_getClass("NCTrayPopup"), @selector(worksWhenModal), imp_implementationWithBlock(^BOOL(id self) { return NO; }), "B@:");
    }
    spyLog(@"row spy installed");
}

static BOOL isFix(NSString *name) { return [spyFix isEqualToString:name]; }

typedef id (*InitWindow)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);

static void makePopupNonActivating(void)
{
    const SEL selector = @selector(initWithContentRect:styleMask:backing:defer:);
    const Method method = class_getInstanceMethod(NSPanel.class, selector);
    const InitWindow original = (InitWindow)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^id(id self, NSRect rect, NSWindowStyleMask mask, NSBackingStoreType backing, BOOL defer) {
        const Class popup = objc_getClass("NCTrayPopup");
        if (popup && [self isKindOfClass:popup]) {
            mask |= NSWindowStyleMaskNonactivatingPanel;
            spyLog(@"popup is created as a non-activating panel");
        }
        return original(self, selector, rect, mask, backing, defer);
    }));
}

@implementation NSApplication (Spy)
- (void)spy_activateIgnoringOtherApps:(BOOL)ignore
{
    spyLog(@"application asks to become active");
    if (isFix(@"panelonly")) return;
    if (isFix(@"activate")) {
        if (@available(macOS 14.0, *)) {
            [self activate];
            return;
        }
    }
    [self spy_activateIgnoringOtherApps:ignore];
}
- (void)spy_sendEvent:(NSEvent *)event
{
    if (isClick(event)) {
        installRowSpy();
        spyLog([NSString stringWithFormat:@"application gets %s for %@ worksWhenModal=%d", clickName(event), describe(event.window), event.window.worksWhenModal]);
    }
    [self spy_sendEvent:event];
}
@end

@implementation NSWindow (Spy)
- (void)spy_sendEvent:(NSEvent *)event
{
    if (isClick(event)) spyLog([NSString stringWithFormat:@"  window %@ gets %s", describe(self), clickName(event)]);
    [self spy_sendEvent:event];
}
- (void)spy_becomeKeyWindow
{
    [self spy_becomeKeyWindow];
    spyLog([NSString stringWithFormat:@"became key: %@", describe(self)]);
}
- (void)spy_resignKeyWindow
{
    [self spy_resignKeyWindow];
    spyLog([NSString stringWithFormat:@"resigned key: %@", describe(self)]);
}
@end

__attribute__((constructor)) static void installSpy(void)
{
    @autoreleasepool {
        const char *path = getenv("SPY_LOG");
        spyFile = path ? fopen(path, "w") : NULL;
        if (!spyFile) return;
        spyFix = @(getenv("SPY_FIX") ?: "none");
        fprintf(spyFile, "spy loaded, fix: %s\n", spyFix.UTF8String);
        fflush(spyFile);
        swap(NSApplication.class, @selector(sendEvent:), @selector(spy_sendEvent:));
        swap(NSApplication.class, @selector(activateIgnoringOtherApps:), @selector(spy_activateIgnoringOtherApps:));
        if (isFix(@"panel") || isFix(@"panelonly")) makePopupNonActivating();
        swap(NSWindow.class, @selector(sendEvent:), @selector(spy_sendEvent:));
        swap(NSWindow.class, @selector(becomeKeyWindow), @selector(spy_becomeKeyWindow));
        swap(NSWindow.class, @selector(resignKeyWindow), @selector(spy_resignKeyWindow));
        for (NSNotificationName name in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { spyLog(note.name); }];
        }
        if ([spyFix isEqualToString:@"nonnative"]) {
            void (*const setAttribute)(int, bool) = (void (*)(int, bool))dlsym(RTLD_DEFAULT, "_ZN16QCoreApplication12setAttributeEN2Qt20ApplicationAttributeEb");
            fprintf(spyFile, "setAttribute found: %d\n", setAttribute != NULL);
            if (setAttribute) setAttribute(23, true); // Qt::AA_DontUseNativeDialogs
            fflush(spyFile);
        }
    }
}
