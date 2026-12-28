// Asks a Qt application to quit while a dialog is open and reports whether it does.
// It is set up like the Nextcloud desktop client: an agent application (no Dock icon) that
// loads NSApplication before Qt and handles QEvent::Quit in QGuiApplication::event().
//
// usage: quitprobe <dialog> <trigger> <fix>
//   fix: "none", or a combination of
//     observer: allow quitting for every window, each time the main run loop starts or is about to wait
//     getter:   the same by replacing the getter of NSWindow
//     popup:    the popup works while a dialog is open
//     force:    quit even if a window refuses to close
#include <QtWidgets>

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <thread>

namespace {

std::atomic<int> uiTicks{0};
std::atomic<int> ticksAtRequest{0};
std::atomic<bool> quitEventSeen{false};
std::atomic<bool> aboutToQuitSeen{false};
std::atomic<bool> dialogFinished{false};
std::atomic<bool> popupClicked{false};
std::atomic<bool> loopReturned{false};
std::atomic<bool> dialogOpen{false};
std::atomic<long long> requestedAt{0};
std::atomic<bool> reported{false};
QString dialogKind, trigger, fix;
NSString *stateAtRequest = @"";

long long nowMs()
{
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

void onMain(void (^block)())
{
    // Common modes include the modal panel mode, so this runs while a modal dialog is open.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, block);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void allowTerminationWhenModal()
{
    for (NSWindow *window in NSApp.windows) {
        window.preventsApplicationTerminationWhenModal = NO;
    }
}

NSMenuItem *quitMenuItem()
{
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        [top.submenu update];
        for (NSMenuItem *item in top.submenu.itemArray) {
            if (item.action == @selector(terminate:)) {
                return item;
            }
        }
    }
    return nil;
}

std::atomic<int> terminateCalls{0};

class ProbeApplication : public QApplication
{
public:
    using QApplication::QApplication;

    bool event(QEvent *event) override
    {
        if (event->type() == QEvent::Quit) {
            quitEventSeen = true;
            if (fix.contains("force")) {
                setAttribute(Qt::AA_DontUseNativeDialogs);
                const auto windows = QGuiApplication::topLevelWindows();
                for (auto *window : windows) {
                    window->close();
                }
                return QCoreApplication::event(event);
            }
        }
        return QGuiApplication::event(event);
    }
};

void addMassDeletionButtons(QMessageBox *box)
{
    box->setText("A large number of files have been deleted.");
    box->addButton("Proceed with Deletion", QMessageBox::DestructiveRole);
    box->addButton("Restore Files", QMessageBox::AcceptRole);
}

void openDialog(QWidget *parentWindow)
{
    if (dialogKind == "none" || dialogKind.startsWith("startup-")) {
        return;
    }
    if (dialogKind == "qdialog-exec") { // like SslErrorDialog
        QDialog dialog;
        auto *layout = new QVBoxLayout(&dialog);
        layout->addWidget(new QLabel("Cannot connect securely"));
        dialog.exec();
        dialogFinished = true;
    } else if (dialogKind == "msgbox-exec") { // like QMessageBox::warning(nullptr, ...)
        QMessageBox::warning(nullptr, "Warning", "Something went wrong");
        dialogFinished = true;
    } else if (dialogKind == "msgbox-noescape-exec") {
        QMessageBox box;
        addMassDeletionButtons(&box);
        box.exec();
        dialogFinished = true;
    } else if (dialogKind == "msgbox-noescape-qt-exec") { // drawn by Qt, like a question with rich text
        QMessageBox box;
        addMassDeletionButtons(&box);
        box.setOption(QMessageBox::Option::DontUseNativeDialog);
        box.exec();
        dialogFinished = true;
    } else if (dialogKind == "msgbox-open") {
        auto *box = new QMessageBox(QMessageBox::Information, "Info", "Information", QMessageBox::Ok);
        QObject::connect(box, &QDialog::finished, [] { dialogFinished = true; });
        box->open();
    } else if (dialogKind == "msgbox-noescape-open") { // like Folder::slotAboutToRemoveAllFiles()
        auto *box = new QMessageBox;
        addMassDeletionButtons(box);
        QObject::connect(box, &QDialog::finished, [] { dialogFinished = true; });
        box->open();
    } else if (dialogKind == "sheet") {
        parentWindow->show();
        auto *box = new QMessageBox(QMessageBox::Question, "Question", "Are you sure?", QMessageBox::Ok | QMessageBox::Cancel, parentWindow);
        QObject::connect(box, &QDialog::finished, [] { dialogFinished = true; });
        box->open();
    } else if (dialogKind == "openpanel" || dialogKind == "openpanel-sheet") {
        NSOpenPanel *const panel = [NSOpenPanel openPanel];
        panel.canChooseDirectories = YES;
        const auto finished = ^(NSModalResponse) { dialogFinished = true; };
        if (dialogKind == "openpanel-sheet") {
            parentWindow->show();
            [panel beginSheetModalForWindow:((__bridge NSView *)reinterpret_cast<void *>(parentWindow->winId())).window completionHandler:finished];
        } else {
            [panel beginWithCompletionHandler:finished];
        }
    } else if (dialogKind == "nsalert") { // like an alert of the Sparkle updater, unknown to Qt
        NSAlert *const alert = [NSAlert new];
        alert.messageText = @"An alert Qt does not know about";
        [alert runModal];
        dialogFinished = true;
    } else {
        std::fprintf(stderr, "unknown dialog\n");
        _exit(64);
    }
}

} // namespace

@interface ProbeNSApplication : NSApplication
@end

@implementation ProbeNSApplication
- (void)terminate:(id)sender
{
    ++terminateCalls;
    if (fix.contains("subclass")) {
        for (NSWindow *window in self.windows) {
            window.preventsApplicationTerminationWhenModal = NO;
        }
    }
    [super terminate:sender];
}
@end

@interface ProbePopup : NSPanel
@end

@implementation ProbePopup
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)quitClicked:(id)sender
{
    popupClicked = true;
    QCoreApplication::quit();
}
@end

namespace {

void clickQuitInPopup()
{
    static ProbePopup *popup = nil;
    popup = [[ProbePopup alloc] initWithContentRect:NSMakeRect(200, 200, 200, 60)
                                          styleMask:NSWindowStyleMaskBorderless
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    popup.level = NSPopUpMenuWindowLevel;
    popup.worksWhenModal = fix.contains("popup") ? YES : NO;
    popup.releasedWhenClosed = NO;
    popup.hidesOnDeactivate = NO;
    NSButton *button = [NSButton buttonWithTitle:@"Quit" target:popup action:@selector(quitClicked:)];
    button.frame = NSMakeRect(20, 10, 160, 40);
    [popup.contentView addSubview:button];
    [popup orderFrontRegardless];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [NSApp activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    [popup makeKeyAndOrderFront:nil];
    const auto post = [](NSEventType type, NSTimeInterval delay) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(delay * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
            onMain(^{
                [NSApp postEvent:[NSEvent mouseEventWithType:type
                                                    location:NSMakePoint(100, 30)
                                               modifierFlags:0
                                                   timestamp:NSProcessInfo.processInfo.systemUptime
                                                windowNumber:popup.windowNumber
                                                     context:nil
                                                 eventNumber:0
                                                  clickCount:1
                                                    pressure:1.0]
                         atStart:NO];
            });
        });
    };
    post(NSEventTypeLeftMouseDown, 0.4);
    post(NSEventTypeLeftMouseUp, 0.6);
}

bool isDialogOpen()
{
    if (NSApp.modalWindow) {
        return true;
    }
    for (NSWindow *window in NSApp.windows) {
        if (window.attachedSheet || ([window isKindOfClass:NSPanel.class] && window.visible)) {
            return true;
        }
    }
    for (const auto *widget : QApplication::topLevelWidgets()) {
        if (qobject_cast<const QDialog *>(widget) && widget->isVisible()) {
            return true;
        }
    }
    return false;
}

// Like the question about importing a legacy account, which the client asks before QCoreApplication::exec().
void askAtStartup()
{
    QMessageBox box;
    addMassDeletionButtons(&box);
    if (dialogKind == "startup-qt") {
        box.setOption(QMessageBox::Option::DontUseNativeDialog);
    }
    box.exec();
    dialogFinished = true;
    if (quitEventSeen) {
        QTimer::singleShot(0, qApp, &QApplication::quit);
    }
}

void report(const char *result)
{
    if (reported.exchange(true)) {
        return;
    }
    std::printf("RESULT %-24s %-9s %-22s %-8s %5lldms quitEvent=%d aboutToQuit=%d dialogClosed=%d popupClicked=%d terminateCalls=%d dialogOpen=%d uiTicksSinceRequest=%d | %s\n",
                qPrintable(dialogKind), qPrintable(trigger), qPrintable(fix), result, nowMs() - requestedAt, quitEventSeen.load(), aboutToQuitSeen.load(),
                dialogFinished.load(), popupClicked.load(), terminateCalls.load(), dialogOpen.load(), uiTicks - ticksAtRequest, stateAtRequest.UTF8String);
    std::fflush(stdout);
}

void requestQuit()
{
    onMain(^{
        NSMenuItem *const quitItem = quitMenuItem();
        NSWindow *const modal = NSApp.modalWindow;
        NSWindow *sheet = nil;
        for (NSWindow *window in NSApp.windows) {
            sheet = window.attachedSheet ?: sheet;
        }
        stateAtRequest = [NSString stringWithFormat:@"modalWindow=%@ prevents=%d sheet=%@ sheetPrevents=%d quitMenuEnabled=%d appClass=%@",
                          modal ? NSStringFromClass(modal.class) : @"none", modal.preventsApplicationTerminationWhenModal,
                          sheet ? NSStringFromClass(sheet.class) : @"none", sheet.preventsApplicationTerminationWhenModal,
                          quitItem.enabled, NSStringFromClass([NSApp class])];
        ticksAtRequest = uiTicks.load();
        requestedAt = nowMs();
        if (fix.contains("flag")) {
            allowTerminationWhenModal();
        }
        if (trigger == "inapp") {
            QCoreApplication::quit();
        } else if (trigger == "event") {
            QEvent quitEvent(QEvent::Quit);
            QCoreApplication::sendEvent(qApp, &quitEvent);
        } else if (trigger == "menu") {
            [quitItem.menu performActionForItemAtIndex:[quitItem.menu indexOfItem:quitItem]];
        } else if (trigger == "popup") {
            clickQuitInPopup();
        } else if (trigger == "external") {
            // The same request the Dock, Activity Monitor and log out send, from another process.
            NSTask *task = [NSTask new];
            task.executableURL = NSBundle.mainBundle.executableURL;
            task.arguments = @[@"--terminate", [NSString stringWithFormat:@"%d", getpid()]];
            [task launchAndReturnError:nil];
        }
    });
}

int terminateOtherProcess(pid_t pid)
{
    NSRunningApplication *application = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!application || ![application terminate]) {
        std::fprintf(stderr, "could not send the quit request\n");
        return 1;
    }
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
    return 0;
}

} // namespace

int main(int argc, char **argv)
{
    if (argc == 3 && QByteArray(argv[1]) == "--terminate") {
        @autoreleasepool {
            return terminateOtherProcess(atoi(argv[2]));
        }
    }
    dialogKind = argv[1];
    trigger = argv[2];
    fix = argv[3];

    @autoreleasepool {
        [ProbeNSApplication sharedApplication];
        NSApplicationLoad();
        if (fix.contains("getter")) {
            const auto method = class_getInstanceMethod(NSWindow.class, @selector(preventsApplicationTerminationWhenModal));
            method_setImplementation(method, imp_implementationWithBlock(^BOOL(NSWindow *) { return NO; }));
        }
        if (fix.contains("observer")) {
            const auto observer = CFRunLoopObserverCreateWithHandler(
                kCFAllocatorDefault, kCFRunLoopEntry | kCFRunLoopBeforeWaiting, true, 0, ^(CFRunLoopObserverRef, CFRunLoopActivity) { allowTerminationWhenModal(); });
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
        }
        ProbeApplication app(argc, argv);
        app.setQuitOnLastWindowClosed(false);
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        QObject::connect(&app, &QCoreApplication::aboutToQuit, [] { aboutToQuitSeen = true; });

        QWidget window;
        window.resize(400, 300);

        // Stands for the interface: it keeps running while the application is responsive.
        const auto ticker = CFRunLoopTimerCreateWithHandler(nullptr, CFAbsoluteTimeGetCurrent(), 0.05, 0, 0, ^(CFRunLoopTimerRef) { ++uiTicks; });
        CFRunLoopAddTimer(CFRunLoopGetMain(), ticker, kCFRunLoopCommonModes);

        std::thread([] {
            // Slow machines need long to open the dialog, so wait for it instead of a fixed time.
            const auto startedAt = nowMs();
            dialogOpen = dialogKind == "none";
            while (nowMs() - startedAt < 60000 && (!dialogOpen || uiTicks < 50)) {
                std::this_thread::sleep_for(std::chrono::milliseconds(200));
                onMain(^{ if (isDialogOpen()) dialogOpen = true; });
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(1000));
            requestQuit();
            // "Blocked" means that the interface kept running for 5 seconds (100 ticks) after the request.
            while (!loopReturned && (requestedAt == 0 || (uiTicks - ticksAtRequest < 100 && nowMs() - requestedAt < 60000))) {
                std::this_thread::sleep_for(std::chrono::milliseconds(100));
            }
            if (!loopReturned) {
                report("BLOCKED");
                _exit(3);
            }
        }).detach();

        // AppKit ends the process itself when it allows quitting while no event loop of Qt is running.
        std::atexit([] {
            report("EXITED");
            _exit(0);
        });
        if (dialogKind.startsWith("startup-")) {
            askAtStartup();
        }

        QTimer::singleShot(500, &app, [&window] { openDialog(&window); });
        app.exec();
        loopReturned = true;
        report("QUIT");
        _exit(0);
    }
}
