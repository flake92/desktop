/*
 * SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

// Temporary experiment, not meant for review: clicks the red button of the question about settings of another version in the real client.

#include <QByteArray>
#include <QFile>
#include <QTemporaryDir>

#import <AppKit/AppKit.h>

#include <csignal>
#include <unistd.h>

static pid_t findClient()
{
    for (NSRunningApplication *running in NSWorkspace.sharedWorkspace.runningApplications) {
        if ([running.bundleIdentifier isEqualToString:@"com.nextcloud.desktopclient"]) {
            return running.processIdentifier;
        }
    }
    return 0;
}

static bool isAlive(pid_t pid)
{
    return kill(pid, 0) == 0;
}

// Returns false when the process has no normal window.
static bool findWindow(pid_t pid, CGRect *bounds)
{
    for (NSDictionary *info in (NSArray *)CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
        const int layer = [info[(id)kCGWindowLayer] intValue];
        if ([info[(id)kCGWindowOwnerPID] intValue] == pid && (layer == 0 || layer == 8)) {
            CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], bounds);
            if (bounds->size.height > 60) {
                return true;
            }
        }
    }
    return false;
}

static void click(CGPoint point)
{
    for (const CGEventType type : {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp}) {
        const CGEventRef event = CGEventCreateMouseEvent(nullptr, type, point, kCGMouseButtonLeft);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        usleep(150 * 1000);
    }
}

static void pressEscape()
{
    for (const bool down : {true, false}) {
        const CGEventRef event = CGEventCreateKeyboardEvent(nullptr, 53, down);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        usleep(100 * 1000);
    }
}

static void run(const QByteArray &command)
{
    system(command.constData());
}

static void check(const QByteArray &app, const QByteArray &form)
{
    const QTemporaryDir directory;
    const auto confDir = directory.path().toUtf8();
    QFile config{directory.filePath(QStringLiteral("nextcloud.cfg"))};
    if (!config.open(QIODevice::WriteOnly)) {
        return;
    }
    config.write("[General]\nclientVersion=99.0.0\nshowConfigBackupWarning=true\n");
    config.close();
    const QByteArray oldForm = form == "old" ? "--env PROBE_OLD_QUESTION=1 " : "";
    run("open -na '" + app + "' " + oldForm + "--args --confdir '" + confDir + "' --logdebug --logflush --logfile '" + confDir + "/log'");

    pid_t pid = 0;
    CGRect bounds = CGRectZero;
    for (int i = 0; i < 80; ++i) {
        usleep(450 * 1000);
        // The list of running applications changes only while the run loop runs.
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        pid = pid ? pid : findClient();
        if (pid && findWindow(pid, &bounds)) {
            break;
        }
    }
    if (!pid || CGRectIsEmpty(bounds)) {
        printf("RESULT [%s] the question about the version did not open, pid %d\n", form.constData(), pid);
        if (pid) {
            kill(pid, SIGKILL);
        }
        return;
    }
    sleep(2);
    findWindow(pid, &bounds);
    const QByteArray pictures = qgetenv("GITHUB_WORKSPACE") + "/pictures";
    run("mkdir -p '" + pictures + "'; screencapture -x '" + pictures + "/version-question-" + form + ".png'");
    click(CGPointMake(bounds.origin.x + 15, bounds.origin.y + 15));
    for (int i = 0; i < 20 && isAlive(pid); ++i) {
        usleep(250 * 1000);
    }
    printf("RESULT [%s] after a click on the red button of the question about the version the client %s\n",
           form.constData(),
           isAlive(pid) ? "is still open" : "has quit");
    if (isAlive(pid)) {
        pressEscape();
        for (int i = 0; i < 20 && isAlive(pid); ++i) {
            usleep(250 * 1000);
        }
        printf("RESULT [%s] after the Escape key it %s\n", form.constData(), isAlive(pid) ? "is still open" : "has quit");
    }
    run("grep -E 'Quitting|Quit requested|Version changed' '" + confDir + "/log' | cut -c1-200 | sed 's/^/    /'");
    fflush(stdout);
    if (isAlive(pid)) {
        kill(pid, SIGKILL);
    }
    sleep(1);
}

int main()
{
    @autoreleasepool {
        const auto app = qgetenv("APP");
        if (app.isEmpty()) {
            printf("the client is not known\n");
            return 0;
        }
        check(app, "old");
        check(app, "new");
    }
    return 0;
}
