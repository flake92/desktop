/*
 * SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include "systray.h"

#include <QSignalSpy>
#include <QtTest>

#import <AppKit/AppKit.h>

using namespace OCC;

class TestMacTrayPopup : public QObject
{
    Q_OBJECT

    static NSView *viewWithText(NSView *view, NSString *text)
    {
        if ([view isKindOfClass:NSTextField.class] && [static_cast<NSTextField *>(view).stringValue isEqualToString:text]) {
            return view;
        }
        for (NSView *const subview in view.subviews) {
            if (const auto match = viewWithText(subview, text)) {
                return match;
            }
        }
        return nil;
    }

    static NSView *visibleViewWithText(NSString *text)
    {
        for (NSWindow *const window in NSApp.windows) {
            if (const auto match = window.visible ? viewWithText(window.contentView, text) : nil) {
                return match;
            }
        }
        return nil;
    }

    static void click(NSView *view)
    {
        const auto window = view.window;
        const auto location = [view convertPoint:NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds)) toView:nil];
        for (const auto type : {NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp}) {
            [NSApp sendEvent:[NSEvent mouseEventWithType:type
                                                location:location
                                           modifierFlags:0
                                               timestamp:NSProcessInfo.processInfo.systemUptime
                                            windowNumber:window.windowNumber
                                                 context:nil
                                             eventNumber:0
                                              clickCount:1
                                                pressure:1]];
        }
    }

private Q_SLOTS:
    void init()
    {
        [NSApp deactivate];
        QTRY_VERIFY(!NSApp.active);
        QVERIFY(showMacOSTrayPopup({}));
    }

    void cleanup()
    {
        hideMacOSTrayPopup();
    }

    void testFirstClickWorksWhileAnotherApplicationIsActive()
    {
        const auto settings = visibleViewWithText(@"Settings");
        QVERIFY(settings);
        QSignalSpy settingsRequested{Systray::instance(), &Systray::openSettings};

        click(settings);

        QCOMPARE(settingsRequested.count(), 1);
    }

    void testPopupDoesNotActivateTheClient()
    {
        QVERIFY(visibleViewWithText(@"Settings").window.keyWindow);
        QTest::qWait(500);
        QVERIFY(!NSRunningApplication.currentApplication.active);
    }

    void testEscapeKeyClosesThePopup()
    {
        const auto popup = visibleViewWithText(@"Settings").window;
        QVERIFY(popup);
        NSString *const escape = @"\x1b";

        [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                                location:NSZeroPoint
                                           modifierFlags:0
                                               timestamp:NSProcessInfo.processInfo.systemUptime
                                            windowNumber:popup.windowNumber
                                                 context:nil
                                              characters:escape
                             charactersIgnoringModifiers:escape
                                               isARepeat:NO
                                                 keyCode:53]];

        QVERIFY(!popup.visible);
    }
};

QTEST_MAIN(TestMacTrayPopup)
#include "testmactraypopup.moc"
