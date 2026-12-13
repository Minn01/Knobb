import SwiftUI

@main struct KnobbApp: App {
    @State private var store = AppVolumeStore.live()

    var body: some Scene {
        // The branded main window. A single window, so "Open Knobb…" never makes a second one.
        Window("Knobb", id: "main") {
            ContentView(store: store)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        // Plain native volume controls in the menu bar.
        MenuBarExtra("Knobb", systemImage: "dial.medium", isInserted: Bindable(store).showInMenuBar) {
            MenuBarView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
