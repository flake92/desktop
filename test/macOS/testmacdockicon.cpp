/*
 * SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include "macOS/dockicon_mac.h"

#include <QDialog>
#include <QMessageBox>
#include <QWindow>
#include <QtTest>

#import <AppKit/AppKit.h>

using namespace Qt::StringLiterals;

static_assert(__has_feature(objc_arc), "MacDockIcon tests require ARC.");

class TestMacDockIcon : public QObject
{
    Q_OBJECT

    static bool hasDockIcon()
    {
        return NSApp.activationPolicy == NSApplicationActivationPolicyRegular;
    }

private Q_SLOTS:
    void initTestCase()
    {
        // The Info.plist of the client sets this policy.
        QVERIFY([NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]);
        OCC::Mac::showDockIconWhileWindowIsOpen(qApp);
    }

    void testDockIconStaysUntilLastWindowCloses()
    {
        QWidget settings;
        settings.show();
        QVERIFY(hasDockIcon());

        QWindow activities;
        activities.show();
        activities.close();
        QVERIFY(hasDockIcon());

        settings.close();
        QVERIFY(!hasDockIcon());
    }

    void testDialogShowsDockIcon()
    {
        QDialog dialog;
        dialog.open();
        QVERIFY(hasDockIcon());

        dialog.reject();
        QVERIFY(!hasDockIcon());
    }

    void testNativeMessageBoxShowsDockIcon()
    {
        QMessageBox question{QMessageBox::Question, u"Question"_s, u"Are you sure?"_s, QMessageBox::Yes | QMessageBox::No};
        // Without a parent, Qt only uses the native message box when it blocks the whole application.
        question.setWindowModality(Qt::ApplicationModal);
        question.show();
        QVERIFY(question.testAttribute(Qt::WA_DontShowOnScreen));
        QVERIFY(hasDockIcon());

        question.reject();
        QVERIFY(!hasDockIcon());
    }

    void testWindowsOfMenuBarIconDoNotShowDockIcon()
    {
        QWidget popup{nullptr, Qt::Popup};
        popup.show();
        QVERIFY(!hasDockIcon());

        QWidget callNotification{nullptr, Qt::Dialog | Qt::FramelessWindowHint};
        callNotification.show();
        QVERIFY(!hasDockIcon());
    }
};

QTEST_MAIN(TestMacDockIcon)
#include "testmacdockicon.moc"
