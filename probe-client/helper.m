// windows <pid>:    lists the on-screen windows of a process.
// terminate <pid>:  asks a process to quit the way the Dock and logging out do (quit Apple event).
// statusitem <pid>: prints the centre of the menu bar item of a process.
// click <x> <y>:    clicks a point on the screen.
// icons <app>:      loads the icons that message boxes show and the one of an application.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static id copyAttribute(id element, CFStringRef name)
{
    CFTypeRef value = NULL;
    const AXError error = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, name, &value);
    if (error != kAXErrorSuccess) {
        fprintf(stderr, "%s: accessibility error %d\n", ((__bridge NSString *)name).UTF8String, error);
    }
    return CFBridgingRelease(value);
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
        if (strcmp(argv[1], "icons") == 0) {
            const OSType types[] = {kAlertNoteIcon, kAlertCautionIcon, kAlertStopIcon, kGenericFolderIcon};
            for (int i = 0; i < 4; ++i) {
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                NSImage *image = [NSWorkspace.sharedWorkspace iconForFileType:NSFileTypeForHFSTypeCode(types[i])];
                printf("icon %d: %lu bytes\n", i, (unsigned long)image.TIFFRepresentation.length);
            }
            NSImage *const icon = [NSWorkspace.sharedWorkspace iconForFile:@(argv[2])];
            printf("icon of the application: %lu bytes\n", (unsigned long)icon.TIFFRepresentation.length);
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
