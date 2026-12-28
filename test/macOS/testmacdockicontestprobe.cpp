/*
 * SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

// Temporary experiment, not meant for review: opens the question about a mass deletion in its old and new form while Finder is active.

#include "configfile.h"
#include "folderman.h"
#include "syncenginetestutils.h"
#include "testhelper.h"

#include <QApplication>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QWidget>
#include <QtTest>

#define FileInfo CarbonFileInfo // the test utilities have a class with this name, too
#import <AppKit/AppKit.h>
#undef FileInfo

using namespace OCC;

static void run(const QByteArray &command)
{
    system(command.constData());
}

static void show(const char *form)
{
    qputenv("PROBE_OLD_QUESTION", QByteArray{form} == "old" ? "1" : "");
    system("open -a Finder /Applications");
    QTest::qWait(2500);

    FolderMan::resetInstance();
    FakeFolder fakeFolder{FileInfo{}};
    const auto folder = FolderMan::instance()->addFolder(&fakeFolder.accountState(), folderDefinition(fakeFolder.localPath()));
    Q_EMIT folder->syncEngine().aboutToRemoveAllFiles(SyncFileItem::Down, [](bool) { });
    QTest::qWait(1500);

    const auto question = QApplication::activeModalWidget();
    if (!question) {
        printf("RESULT [%s] the question did not open\n", form);
        return;
    }
    NSWindow *const window = ((__bridge NSView *)reinterpret_cast<void *>(question->winId())).window;
    NSButton *const red = [window standardWindowButton:NSWindowCloseButton];
    NSButton *const yellow = [window standardWindowButton:NSWindowMiniaturizeButton];
    printf("RESULT [%s] level=%ld red: hidden=%d enabled=%d, yellow: hidden=%d enabled=%d, application active=%d\n", form, (long)window.level, red.hidden,
           red.enabled, yellow.hidden, yellow.enabled, NSApp.active);
    int position = 0;
    const CGWindowListOption options = kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements;
    for (NSDictionary *info in (NSArray *)CFBridgingRelease(CGWindowListCopyWindowInfo(options, kCGNullWindowID))) {
        const int layer = [info[(id)kCGWindowLayer] intValue];
        if (layer >= 0 && layer < 20 && position < 4) {
            printf("  front to back %d: %s layer=%d\n", ++position, [info[(id)kCGWindowOwnerName] description].UTF8String, layer);
        }
    }
    const QByteArray pictures = qgetenv("GITHUB_WORKSPACE") + "/pictures";
    run("mkdir -p '" + pictures + "'; screencapture -x '" + pictures + "/question-" + form + ".png'");
    if (!red.hidden && red.enabled) {
        [red performClick:nil];
        QTest::qWait(1000);
        printf("RESULT [%s] after a click on the red button the question is %s\n", form, question->isVisible() ? "still open" : "closed");
    }
    fflush(stdout);
    FolderMan::instance()->unloadAndDeleteAllFolders();
    QTest::qWait(500);
}

int main(int argc, char **argv)
{
    // Like the client: no Dock icon and not the active application.
    qputenv("QT_MAC_DISABLE_FOREGROUND_APPLICATION_TRANSFORM", "1");
    QApplication application{argc, argv};
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    QStandardPaths::setTestModeEnabled(true);
    QTemporaryDir configDir;
    ConfigFile::setConfDir(configDir.path());
    show("old");
    show("new");
    return 0;
}
