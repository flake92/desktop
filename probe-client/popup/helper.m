// windows <pid>:    lists the on-screen windows of a process.
// terminate <pid>:  asks a process to quit the way the Dock and logging out do (quit Apple event).
// statusitem <pid>: prints the centre of the menu bar item of a process.
// click <x> <y>:    clicks a point on the screen.
// key <code> [command]: presses a key, also together with the Command key; 53 is Escape, 12 is Q.
// app <pid>:        tells whether a process has a Dock icon and which application owns the menu bar.
// order 0:          lists the windows of all applications from front to back.
// buttons <pid>:    lists the title bar buttons of the windows of a process.
// button <pid> <title> <AXCloseButton|AXMinimizeButton>: prints the centre of a title bar button.
// dockitem <pid of the Dock> <title>: prints the centre of an icon in the Dock.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static id copyAttribute(id element, CFStringRef name)
{
    CFTypeRef value = NULL;
    const AXError error = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, name, &value);
    if (error != kAXErrorSuccess && error != kAXErrorNoValue && error != kAXErrorAttributeUnsupported) {
        fprintf(stderr, "%s: accessibility error %d\n", ((__bridge NSString *)name).UTF8String, error);
    }
    return CFBridgingRelease(value);
}

static BOOL centerOf(id element, CGPoint *center)
{
    const id position = copyAttribute(element, kAXPositionAttribute);
    const id size = copyAttribute(element, kAXSizeAttribute);
    CGPoint origin;
    CGSize extent;
    if (!position || !size || !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &origin)
        || !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &extent)) {
        return NO;
    }
    *center = CGPointMake(origin.x + extent.width / 2, origin.y + extent.height / 2);
    return YES;
}

static NSString *nameOf(NSRunningApplication *application)
{
    return application ? application.localizedName ?: application.bundleIdentifier : @"none";
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc < 3) {
            return 64;
        }
        if (strcmp(argv[1], "click") == 0) {
            const CGPoint point = CGPointMake(atof(argv[2]), atof(argv[3]));
            printf("click at %.0f,%.0f, allowed to post events: %d\n", point.x, point.y, CGPreflightPostEventAccess());
            const CGEventType types[] = {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp};
            for (int i = 0; i < 3; ++i) {
                CGEventRef event = CGEventCreateMouseEvent(NULL, types[i], point, kCGMouseButtonLeft);
                CGEventSetIntegerValueField(event, kCGMouseEventClickState, i == 0 ? 0 : 1);
                CGEventPost(kCGHIDEventTap, event);
                CFRelease(event);
                usleep(150000);
            }
            return 0;
        }
        if (strcmp(argv[1], "key") == 0) {
            for (int down = 1; down >= 0; --down) {
                CGEventRef event = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)atoi(argv[2]), down);
                CGEventSetFlags(event, argc > 3 ? kCGEventFlagMaskCommand : 0);
                CGEventPost(kCGHIDEventTap, event);
                CFRelease(event);
                usleep(100000);
            }
            return 0;
        }
        const pid_t pid = atoi(argv[2]);
        if (strcmp(argv[1], "statusitem") == 0) {
            fprintf(stderr, "accessibility trusted: %d\n", AXIsProcessTrusted());
            const id application = CFBridgingRelease(AXUIElementCreateApplication(pid));
            const id menuBar = copyAttribute(application, CFSTR("AXExtrasMenuBar"));
            const id item = menuBar ? [copyAttribute(menuBar, kAXChildrenAttribute) firstObject] : nil;
            const id position = item ? copyAttribute(item, kAXPositionAttribute) : nil;
            const id size = item ? copyAttribute(item, kAXSizeAttribute) : nil;
            CGPoint origin;
            CGSize extent;
            if (!position || !size || !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &origin)
                || !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &extent)) {
                return 1;
            }
            printf("%.0f %.0f\n", origin.x + extent.width / 2, origin.y + extent.height / 2);
            return 0;
        }
        if (strcmp(argv[1], "app") == 0) {
            NSRunningApplication *const application = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            NSString *const policy = application.activationPolicy == NSApplicationActivationPolicyRegular ? @"yes"
                : application.activationPolicy == NSApplicationActivationPolicyAccessory                  ? @"no"
                                                                                                          : @"prohibited";
            printf("dockIcon=%s active=%d frontmost=%s menuBarOwner=%s\n", policy.UTF8String, application.active,
                   nameOf(NSWorkspace.sharedWorkspace.frontmostApplication).UTF8String, nameOf(NSWorkspace.sharedWorkspace.menuBarOwningApplication).UTF8String);
            return 0;
        }
        if (strcmp(argv[1], "dockitem") == 0) {
            const id dock = CFBridgingRelease(AXUIElementCreateApplication(pid));
            for (id list in (NSArray *)copyAttribute(dock, kAXChildrenAttribute)) {
                for (id item in (NSArray *)copyAttribute(list, kAXChildrenAttribute)) {
                    CGPoint center;
                    if ([[copyAttribute(item, kAXTitleAttribute) description] isEqualToString:@(argv[3])] && centerOf(item, &center)) {
                        printf("%.0f %.0f\n", center.x, center.y);
                        return 0;
                    }
                }
            }
            return 1;
        }
        if (strcmp(argv[1], "buttons") == 0 || strcmp(argv[1], "button") == 0) {
            const id application = CFBridgingRelease(AXUIElementCreateApplication(pid));
            NSArray *const windows = copyAttribute(application, kAXWindowsAttribute);
            for (id window in windows) {
                NSString *const title = copyAttribute(window, kAXTitleAttribute) ?: @"";
                if (strcmp(argv[1], "button") == 0) {
                    CGPoint center;
                    const id button = [title containsString:@(argv[3])] ? copyAttribute(window, (__bridge CFStringRef)@(argv[4])) : nil;
                    if (button && centerOf(button, &center)) {
                        printf("%.0f %.0f\n", center.x, center.y);
                        return 0;
                    }
                    continue;
                }
                printf("window \"%s\" (%s):", title.UTF8String, [copyAttribute(window, kAXSubroleAttribute) description].UTF8String);
                for (NSString *name in @[@"AXCloseButton", @"AXMinimizeButton", @"AXZoomButton", @"AXFullScreenButton"]) {
                    const id button = copyAttribute(window, (__bridge CFStringRef)name);
                    printf(" %s=%s", [name substringFromIndex:2].UTF8String, !button ? "none" : [copyAttribute(button, kAXEnabledAttribute) boolValue] ? "on" : "off");
                }
                printf("\n");
            }
            return strcmp(argv[1], "button") == 0;
        }
        if (strcmp(argv[1], "order") == 0) {
            const CGWindowListOption options = kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements;
            for (NSDictionary *window in (NSArray *)CFBridgingRelease(CGWindowListCopyWindowInfo(options, kCGNullWindowID))) {
                NSDictionary *const bounds = window[(id)kCGWindowBounds];
                const int layer = [window[(id)kCGWindowLayer] intValue];
                if (layer >= 0 && layer < 20) {
                    printf("%s layer=%d x=%d y=%d width=%d height=%d title=\"%s\"\n", [window[(id)kCGWindowOwnerName] description].UTF8String, layer,
                           [bounds[@"X"] intValue], [bounds[@"Y"] intValue], [bounds[@"Width"] intValue], [bounds[@"Height"] intValue],
                           [window[(id)kCGWindowName] description].UTF8String ?: "");
                }
            }
            return 0;
        }
        if (strcmp(argv[1], "windows") == 0) {
            NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
            for (NSDictionary *window in windows) {
                if ([window[(id)kCGWindowOwnerPID] intValue] != pid) {
                    continue;
                }
                NSDictionary *bounds = window[(id)kCGWindowBounds];
                printf("window layer=%d x=%d y=%d width=%d height=%d title=\"%s\"\n", [window[(id)kCGWindowLayer] intValue],
                       [bounds[@"X"] intValue], [bounds[@"Y"] intValue], [bounds[@"Width"] intValue], [bounds[@"Height"] intValue],
                       [window[(id)kCGWindowName] description].UTF8String ?: "");
            }
            return 0;
        }
        NSRunningApplication *application = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        printf("quit request sent: %s\n", [application terminate] ? "yes" : "no");
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
        return 0;
    }
}
