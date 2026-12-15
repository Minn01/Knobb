import AppKit
import SwiftUI
import Observation

@Observable
private final class HUDModel {
    var icon: NSImage?
    var symbol: String?
    var title = ""
    /// Nil hides the bar and the value (used for scenes).
    var level: Double?
    var maxLevel = 1.0
    var valueText = ""
}

/// Small floating indicator, like the system volume HUD. Native material, not the Knobb theme.
@MainActor
final class VolumeHUD {
    static let shared = VolumeHUD()

    private let model = HUDModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private var generation = 0

    private let size = NSSize(width: 280, height: 64)
    private let visibleDuration: Duration = .seconds(1)

    /// An app's level (or "Muted").
    func show(icon: NSImage?, title: String, level: Double, maxLevel: Double, valueText: String) {
        model.icon = icon
        model.symbol = nil
        model.title = title
        model.level = level
        model.maxLevel = maxLevel
        model.valueText = valueText
        present()
    }

    /// A plain message with an SF Symbol, e.g. "Scene: Call".
    func show(symbol: String, title: String) {
        model.icon = nil
        model.symbol = symbol
        model.title = title
        model.level = nil
        model.valueText = ""
        present()
    }

    private func present() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)

        // Pressing again resets the timer instead of stacking panels.
        generation += 1
        hideTask?.cancel()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            panel.animator().alphaValue = 1
        }

        let current = generation
        hideTask = Task { [weak self, visibleDuration] in
            try? await Task.sleep(for: visibleDuration)
            guard !Task.isCancelled else { return }
            self?.fadeOut(generation: current)
        }
    }

    private func fadeOut(generation current: Int) {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if self?.generation == current { panel.orderOut(nil) }
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.alphaValue = 0
        panel.contentView = NSHostingView(rootView: HUDView(model: model).frame(width: size.width, height: size.height))
        return panel
    }

    /// Bottom centre of the screen the mouse is on.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 90))
    }
}

private struct HUDView: View {
    var model: HUDModel

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let icon = model.icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else if let symbol = model.symbol {
                    Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 6) {
                Text(model.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let level = model.level {
                    ProgressView(value: min(max(level, 0), model.maxLevel), total: model.maxLevel)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                }
            }
            if model.level != nil {
                Text(model.valueText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
