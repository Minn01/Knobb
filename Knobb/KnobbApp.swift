import SwiftUI
import AppKit

/// Keeps Knobb running in the background when its window is closed. The app only quits from
/// Quit Knobb (Dock, menu bar item, main screen) or Cmd+Q.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main struct KnobbApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppVolumeStore.live()

    var body: some Scene {
        // The branded main window. A single window, so "Open Knobb…" never makes a second one.
        Window("Knobb", id: "main") {
            ContentView(store: store)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands { KnobbCommands(store: store) }

        // Plain native volume controls in the menu bar.
        MenuBarExtra("Knobb", systemImage: "dial.medium", isInserted: Bindable(store).showInMenuBar) {
            MenuBarView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Cmd+, opens Settings in the main window. (Cmd+W is the standard Close command for the window.)
struct KnobbCommands: Commands {
    var store: AppVolumeStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                store.requestedScreen = .settings
                openWindow(id: "main")
                NSApplication.shared.activate()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}
