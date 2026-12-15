import SwiftUI

/// The screens inside the main window.
enum AppScreen { case welcome, menu, appVolume, scenes, settings, help }

/// Switches between the screens inside the main window (360 x 560).
struct ContentView: View {
    var store: AppVolumeStore
    @State private var screen: AppScreen

    init(store: AppVolumeStore) {
        self.store = store
        _screen = State(initialValue: store.hasSeenWelcome ? .menu : .welcome)
    }

    var body: some View {
        ZStack {
            switch screen {
            case .welcome:
                WelcomeView(store: store) {
                    store.hasSeenWelcome = true
                    screen = .appVolume
                }
                .transition(.opacity)
            case .menu:
                MenuView(activeSceneName: store.activeScene?.name,
                         onShowAppVolume: { screen = .appVolume },
                         onShowScenes: { screen = .scenes },
                         onShowSettings: { screen = .settings },
                         onShowHelp: { screen = .help })
                    .transition(.move(edge: .leading))
            case .appVolume:
                AppVolumeView(store: store) { screen = .menu }
                    .transition(.move(edge: .trailing))
            case .scenes:
                ScenesView(store: store) { screen = .menu }
                    .transition(.move(edge: .trailing))
            case .settings:
                SettingsView(store: store) { screen = .menu }
                    .transition(.move(edge: .trailing))
            case .help:
                HelpView(onBack: { screen = .menu }, onShowWelcome: { screen = .welcome })
                    .transition(.move(edge: .trailing))
            }
        }
        // The content keeps to the safe area, so the hidden title bar region (traffic lights)
        // stays clear and is counted in the window size. Only the background runs under it.
        .frame(width: 360, height: 560)
        .background(Theme.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.25), value: screen)
        .preferredColorScheme(store.appearance.colorScheme)
        .onAppear(perform: showRequestedScreen)
        .onChange(of: store.requestedScreen) { showRequestedScreen() }
    }

    /// The menu bar item can ask for a specific screen, e.g. Settings.
    private func showRequestedScreen() {
        guard let requested = store.requestedScreen else { return }
        screen = requested
        store.requestedScreen = nil
    }
}

#Preview {
    ContentView(store: AppVolumeStore())
}
