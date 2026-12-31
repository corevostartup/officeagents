import SwiftUI
import AppKit

/// Fechar ou minimizar a janela não encerra o escritório: o app
/// continua atuante em segundo plano, representado pelo ícone
/// sempre visível na barra superior do macOS. Só "Sair" encerra.
final class OfficeAgentsAppDelegate: NSObject, NSApplicationDelegate {
    /// Trava de descanso da tela enquanto o app está em primeiro
    /// plano, como ao assistir a um vídeo: a tela não apaga nem
    /// entra em descanso. Ao sair do primeiro plano a trava é
    /// liberada e o Mac volta ao comportamento normal do sistema.
    private var displaySleepActivity: NSObjectProtocol?

    func applicationDidBecomeActive(_ notification: Notification) {
        guard displaySleepActivity == nil else { return }
        displaySleepActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled],
            reason: "OfficeAgents em primeiro plano"
        )
    }

    func applicationDidResignActive(_ notification: Notification) {
        releaseDisplaySleepActivity()
    }

    func applicationWillTerminate(_ notification: Notification) {
        releaseDisplaySleepActivity()
    }

    private func releaseDisplaySleepActivity() {
        guard let displaySleepActivity else { return }
        ProcessInfo.processInfo.endActivity(displaySleepActivity)
        self.displaySleepActivity = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        if !flag {
            for window in sender.windows where !(window is NSPanel) {
                window.deminiaturize(nil)
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }
}

@main
struct OfficeAgentsApp: App {
    @NSApplicationDelegateAdaptor(OfficeAgentsAppDelegate.self)
    private var appDelegate
    @StateObject private var session = OfficeCompanySession()

    var body: some Scene {
        WindowGroup(id: "office-main") {
            OfficeView(store: session.store)
                .id(session.store.currentCompanyID)
                .frame(minWidth: 940, minHeight: 650)
        }
        .defaultSize(width: 1160, height: 790)
        .windowStyle(.hiddenTitleBar)

    }
}

