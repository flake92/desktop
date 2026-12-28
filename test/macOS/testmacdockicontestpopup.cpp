/*
 * SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

// Temporary experiment, not meant for review: clicks on the tray popup and its submenu while Finder is active, with the old and the new panel style.

#include "account.h"
#include "accountmanager.h"
#include "configfile.h"
#include "systray.h"

#include "foldermantestutils.h"
#include "testhelper.h"

#include <QApplication>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QtTest>

#import <AppKit/AppKit.h>

using namespace OCC;

static NSView *viewWithText(NSView *view, NSString *text)
{
    if ([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqualToString:text]) {
        return view;
    }
    for (NSView *subview in view.subviews) {
        if (NSView *const match = viewWithText(subview, text)) {
            return match;
        }
    }
    return nil;
}

static NSView *visibleViewWithText(NSString *text)
{
    for (NSWindow *window in NSApp.windows) {
        if (NSView *const match = window.visible ? viewWithText(window.contentView, text) : nil) {
            return match;
        }
    }
    return nil;
}

static NSPoint centerInWindow(NSView *view) { return [view convertPoint:NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds)) toView:nil]; }

static void postMouse(CGEventType type, NSView *view)
{
    const NSPoint onScreen = [view.window convertPointToScreen:centerInWindow(view)];
    const CGPoint point = CGPointMake(onScreen.x, NSMaxY(NSScreen.screens.firstObject.frame) - onScreen.y);
    const CGEventRef event = CGEventCreateMouseEvent(NULL, type, point, kCGMouseButtonLeft);
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, type == kCGEventMouseMoved ? 0 : 1);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    QTest::qWait(150);
}

static void realClick(NSView *view)
{
    for (const auto type : {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp}) {
        postMouse(type, view);
    }
    QTest::qWait(700);
}

static void syntheticClick(NSView *view)
{
    for (const auto type : {NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp}) {
        [NSApp sendEvent:[NSEvent mouseEventWithType:type location:centerInWindow(view) modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                        windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    }
}

static const char *form = getenv("PROBE_OLD_PANEL") ? "old" : "new";
static NSWindow *popup;

static void openPopup(int waitMs)
{
    [popup orderOut:nil];
    system("open -a Finder /Applications");
    for (int i = 0; i < 40 && (i < 8 || NSApp.active); ++i) {
        QTest::qWait(250);
    }
    const bool activeBefore = NSApp.active;
    showMacOSTrayPopup({});
    popup = visibleViewWithText(@"Settings").window;
    const bool keyAtOnce = popup.keyWindow;
    QTest::qWait(waitMs);
    printf("  [%s] client active: before=%d, %d ms after opening=%d; popup key: at once=%d, later=%d; frontmost=%s\n", form, activeBefore, waitMs, NSApp.active, keyAtOnce,
           popup.keyWindow, NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String);
}

static void run()
{
    printf("  [%s] allowed to post events: %d\n", form, CGPreflightPostEventAccess());
    QSignalSpy settings{Systray::instance(), &Systray::openSettings};

    openPopup(1);
    if (NSView *const view = visibleViewWithText(@"Settings")) {
        settings.clear();
        syntheticClick(view);
        printf("RESULT [%s] a synthetic click right after opening is handled: %d\n", form, int(settings.count()));
    }

    openPopup(1000);
    for (int click = 1; click <= 2; ++click) {
        settings.clear();
        NSView *const view = visibleViewWithText(@"Settings");
        if (!view) {
            printf("RESULT [%s] real click %d: the popup is closed\n", form, click);
            break;
        }
        realClick(view);
        printf("RESULT [%s] real click %d on \"Settings\" is handled: %d, client active=%d\n", form, click, int(settings.count()), NSApp.active);
        if (settings.count()) {
            break;
        }
    }

    openPopup(1000);
    NSView *const account = visibleViewWithText(@"alice") ? visibleViewWithText(@"alice") : visibleViewWithText(@"alice@one.example.com");
    if (!account) {
        printf("RESULT [%s] the popup has no account row\n", form);
        return;
    }
    postMouse(kCGEventMouseMoved, account);
    QTest::qWait(1000);
    NSView *entry = visibleViewWithText(@"Reveal in Finder");
    printf("RESULT [%s] submenu opened by the pointer: %d\n", form, entry != nil);
    for (int click = 1; entry && click <= 2; ++click) {
        realClick(entry);
        printf("RESULT [%s] real click %d in the submenu is handled: %d, client active=%d\n", form, click, !popup.visible, NSApp.active);
        entry = popup.visible ? visibleViewWithText(@"Reveal in Finder") : nil;
    }
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        const auto self = QByteArray{argv[0]};
        const QByteArray command = "PROBE_OLD_PANEL=1 '" + self + "' run; '" + self + "' run";
        system(command.constData());
        return 0;
    }
    // Like the client: no Dock icon and not the active application.
    qputenv("QT_MAC_DISABLE_FOREGROUND_APPLICATION_TRANSFORM", "1");
    QApplication application{argc, argv};
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    QStandardPaths::setTestModeEnabled(true);
    QTemporaryDir configDir;
    ConfigFile::setConfDir(configDir.path());
    FolderManTestHelper folderManHelper;
    Systray::instance()->create();
    auto account = Account::create();
    account->setUrl(QUrl(QStringLiteral("https://one.example.com")));
    account->setDavUser(QStringLiteral("alice"));
    account->setCredentials(new HttpCredentialsTest(QStringLiteral("alice"), QStringLiteral("secret")));
    AccountManager::instance()->addAccount(account);
    QTest::qWait(500);
    run();
    fflush(stdout);
    _exit(0);
}
