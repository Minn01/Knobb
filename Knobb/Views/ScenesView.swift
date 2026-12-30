import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Saved scenes as "pads". Click a pad to apply it; the active pad turns orange and unfolds into a
/// slider per app, editable in place. Click a pad's icon to choose another icon.
struct ScenesView: View {
    var store: AppVolumeStore
    var onBack: () -> Void

    /// The unfolded pad. Starts as the active scene. Only one at a time.
    @State private var expandedID: UUID?
    /// The pad showing the icon grid instead of its sliders.
    @State private var pickingIconID: UUID?
    @State private var renamingID: UUID?
    /// The pad asking "Delete …?" in its footer.
    @State private var deletingID: UUID?
    /// Set when "Save current as scene" found an identical scene, to say so instead of saving a copy.
    @State private var duplicateOf: KnobbScene?
    @State private var duplicateDismissTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton {
                finishRename()
                onBack()
            }

            Text("Scenes")
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 14)

            if store.scenes.isEmpty {
                Text("No scenes yet. Set up your apps, then save them as a scene.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(store.scenes) { scene in
                                ScenePad(store: store, scene: scene,
                                         expandedID: $expandedID, pickingIconID: $pickingIconID,
                                         renamingID: $renamingID, deletingID: $deletingID)
                                    .id(scene.id)
                            }
                        }
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: pickingIconID ?? expandedID) { _, id in
                        if let id { withAnimation { proxy.scrollTo(id) } }
                    }
                }
            }

            if let scene = duplicateOf {
                DuplicateSceneNotice(name: scene.name,
                                     onShow: { show(scene) },
                                     onDismiss: dismissDuplicateNotice)
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            Button(action: saveNewScene) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                    Text("Save current as scene")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.buttonRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.buttonRadius).strokeBorder(Theme.border))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { expandedID = store.activeSceneID }
    }

    /// Ends a rename in progress. Resigning the text field's focus makes it commit its text.
    private func finishRename() {
        guard renamingID != nil else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        renamingID = nil
    }

    /// Saves right away as "Scene N" (lowest unused number), unfolds it and starts renaming it.
    private func saveNewScene() {
        finishRename()
        // Saving the same settings twice would only make a confusing copy: point at the existing one.
        if let match = store.sceneMatchingCurrentSettings() {
            withAnimation(.easeInOut(duration: 0.2)) { duplicateOf = match }
            duplicateDismissTask?.cancel()
            duplicateDismissTask = Task {
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                dismissDuplicateNotice()
            }
            return
        }
        dismissDuplicateNotice()
        let used = Set(store.scenes.map(\.name))
        let number = (1...).first { !used.contains("Scene \($0)") } ?? 1
        let scene = store.saveScene(named: "Scene \(number)")
        withAnimation(.easeInOut(duration: 0.2)) {
            pickingIconID = nil
            deletingID = nil
            expandedID = scene.id
        }
        renamingID = scene.id
    }

    /// Unfolds the matching scene so it's easy to find.
    private func show(_ scene: KnobbScene) {
        withAnimation(.easeInOut(duration: 0.2)) {
            pickingIconID = nil
            deletingID = nil
            expandedID = scene.id
        }
        dismissDuplicateNotice()
    }

    private func dismissDuplicateNotice() {
        duplicateDismissTask?.cancel()
        duplicateDismissTask = nil
        guard duplicateOf != nil else { return }
        withAnimation(.easeInOut(duration: 0.2)) { duplicateOf = nil }
    }
}

/// Shown instead of saving when the current settings already match a scene.
private struct DuplicateSceneNotice: View {
    let name: String
    var onShow: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "square.on.square")
                .font(.system(size: 14))
                .foregroundStyle(Theme.accent)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("Already saved as \"\(name)\"")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text("Your volumes match this scene exactly. Change something first to save a new one.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show scene", action: onShow)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 3)
            }
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Pad

private struct ScenePad: View {
    var store: AppVolumeStore
    let scene: KnobbScene
    @Binding var expandedID: UUID?
    @Binding var pickingIconID: UUID?
    @Binding var renamingID: UUID?
    @Binding var deletingID: UUID?

    @State private var isHovered = false

    private var isActive: Bool { store.activeSceneID == scene.id }
    private var isPickingIcon: Bool { pickingIconID == scene.id }
    private var isExpanded: Bool { (pickingIconID ?? expandedID) == scene.id }
    private var isRenaming: Bool { renamingID == scene.id }
    /// White on the orange header of the active pad.
    private var foreground: Color { isActive ? .white : Theme.primaryText }

    /// Apps sorted by name, so rows don't jump around while a slider moves.
    private var appIDs: [String] {
        scene.entries.keys.sorted {
            store.appName(for: $0).localizedCaseInsensitiveCompare(store.appName(for: $1)) == .orderedAscending
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                VStack(spacing: 0) {
                    if isPickingIcon { iconGrid } else { appList }
                    if !isPickingIcon {
                        WebsiteList(store: store, scene: scene)
                        footer
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(isHovered && !isActive ? Theme.primaryText.opacity(0.03) : .clear)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        // A key: 1 pt edge with a deeper bottom edge, which shrinks when the pad is "pressed" (active).
        .padding([.top, .horizontal], 1)
        .padding(.bottom, isActive ? 2 : 4)
        .background(RoundedRectangle(cornerRadius: 14).fill(isActive ? Theme.accent : Theme.line))
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.2), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: isActive)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 0) {
            IconButton(symbol: scene.symbol, color: foreground, isSelected: isPickingIcon) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    deletingID = nil
                    pickingIconID = isPickingIcon ? nil : scene.id
                }
            }
            .help("Change icon")
            .accessibilityLabel("Change \(scene.name) icon")

            Group {
                if isRenaming {
                    InlineNameField(text: scene.name, font: .systemFont(ofSize: 15, weight: .medium),
                                    textColor: NSColor(foreground),
                                    onCommit: commitRename, onCancel: { renamingID = nil })
                        .frame(height: 22)
                        .padding(.leading, 7)
                        .padding(.trailing, 18)
                } else {
                    HStack(spacing: 8) {
                        Text(scene.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(foreground)
                            .lineLimit(1)
                            // Double-click the name to rename it in place.
                            .onTapGesture(count: 2, perform: startRename)
                            .help("Double-click to rename")
                        Spacer(minLength: 0)
                        if !isExpanded { levelBars }
                    }
                    .padding(.leading, 7)
                    .padding(.trailing, 18)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: tapHeader)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(scene.name) scene")
                    .accessibilityValue(isActive ? "Active" : "")
                    .accessibilityHint(isActive ? "Folds or unfolds the scene" : "Applies the scene")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, tapHeader)
                    .accessibilityAction(named: "Rename", startRename)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.leading, 12)
        .frame(height: 56)
        .background(isActive ? Theme.accent : .clear)
        .contextMenu { headerMenu }
    }

    @ViewBuilder private var headerMenu: some View {
        if !isActive { Button("Apply") { apply() } }
        if !isExpanded {
            Button("Edit without applying") {
                withAnimation(.easeInOut(duration: 0.2)) { pickingIconID = nil; expandedID = scene.id }
            }
        }
        Button("Update with current settings") { store.updateScene(scene.id) }
        Button("Rename") { startRename() }
        Divider()
        Button("Delete…", role: .destructive) { askDelete() }
    }

    /// The three loudest apps as small vertical bars, like the mockup.
    private var levelBars: some View {
        let top = scene.entries
            .sorted { ($0.value.muted ? 0 : $0.value.level) > ($1.value.muted ? 0 : $1.value.level) }
            .prefix(3)
        return HStack(spacing: 16) {
            ForEach(Array(top), id: \.key) { id, entry in
                VStack(spacing: 4) {
                    LevelBar(fraction: entry.muted ? 0 : min(entry.level, 1), isActive: isActive)
                    SmallAppIcon(icon: store.displayItem(for: id).icon, size: 13)
                }
                .frame(width: 14)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Unfolded

    private var appList: some View {
        let ids = appIDs
        return Group {
            if ids.isEmpty {
                Text("No apps in this scene yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(ids, id: \.self) { id in
                            if let entry = scene.entries[id] {
                                PadAppRow(store: store, app: store.displayItem(for: id), entry: entry,
                                          onChange: { store.setSceneEntry($0, for: id, in: scene.id) })
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .scrollIndicators(.never)
                // Up to four rows show; more scroll.
                .frame(height: min(CGFloat(ids.count) * 38 + 4, 156))
            }
        }
        .padding(.horizontal, 18)
    }

    private var footer: some View {
        Group {
            if deletingID == scene.id {
                HStack(spacing: 10) {
                    Text("Delete \"\(scene.name)\"?")
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Cancel") { deletingID = nil }
                        .keyboardShortcut(.cancelAction)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.deleteScene(scene.id)
                            deletingID = nil
                        }
                    } label: {
                        Text("Delete")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10)
                            .frame(height: 22)
                            .background(Theme.accent, in: Capsule())
                    }
                    .accessibilityLabel("Delete \(scene.name)")
                }
            } else {
                HStack(spacing: 14) {
                    AddAppMenu(store: store, sceneID: scene.id, sceneName: scene.name)
                    Spacer(minLength: 0)
                    Button("Delete", action: askDelete)
                }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(Theme.secondaryText)
        .padding(.top, 6)
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private var iconGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
            ForEach(KnobbScene.symbols, id: \.self) { symbol in
                IconCell(symbol: symbol, isSelected: symbol == scene.symbol) {
                    store.setSceneIcon(symbol, for: scene.id)
                    withAnimation(.easeInOut(duration: 0.2)) { pickingIconID = nil }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: Actions

    /// Inactive: apply and unfold. Active: fold or unfold.
    private func tapHeader() {
        if renamingID != nil { NSApp.keyWindow?.makeFirstResponder(nil) }
        if isActive {
            withAnimation(.easeInOut(duration: 0.2)) {
                pickingIconID = nil
                expandedID = isExpanded ? nil : scene.id
            }
        } else {
            apply()
        }
    }

    private func apply() {
        store.applyScene(scene.id)
        withAnimation(.easeInOut(duration: 0.2)) {
            pickingIconID = nil
            deletingID = nil
            expandedID = scene.id
        }
    }

    private func startRename() {
        deletingID = nil
        renamingID = scene.id
    }

    private func commitRename(_ text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != scene.name { store.renameScene(scene.id, to: name) }
        if renamingID == scene.id { renamingID = nil }
    }

    private func askDelete() {
        withAnimation(.easeInOut(duration: 0.2)) {
            pickingIconID = nil
            expandedID = scene.id
            deletingID = scene.id
        }
    }
}

// MARK: - Pieces

/// 32 pt icon square on the left of a pad. Outlined on hover, like the mockup.
private struct IconButton: View {
    let symbol: String
    let color: Color
    let isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(color.opacity(isHovered || isSelected ? 1 : 0), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// One choice in the icon grid.
private struct IconCell: View {
    let symbol: String
    let isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(isSelected ? Theme.accent : Theme.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(isHovered ? Theme.line : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(symbol.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An 8 × 26 pt vertical level bar.
private struct LevelBar: View {
    let fraction: Double
    let isActive: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            Capsule().fill(isActive ? Theme.onAccent.opacity(0.22) : Theme.iconTile)
            Capsule()
                .fill(isActive ? Theme.onAccent : Theme.secondaryText)
                .frame(height: 26 * fraction)
        }
        .frame(width: 8, height: 26)
        .clipShape(Capsule())
    }
}

/// An app icon at a small size, or a plain tile if there's none.
private struct SmallAppIcon: View {
    let icon: Image?
    let size: CGFloat

    var body: some View {
        Group {
            if let icon { icon.resizable().scaledToFit() }
            else { RoundedRectangle(cornerRadius: size / 4).fill(Theme.iconTile) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One app inside an unfolded pad: icon, name, slider, level. Right-click for mute, output and remove.
private struct PadAppRow: View {
    var store: AppVolumeStore
    let app: AppAudioItem
    let entry: SceneEntry
    var onChange: (SceneEntry?) -> Void

    private var levelText: String {
        entry.muted || entry.level == 0 ? "Muted" : "\(Int((entry.level * 100).rounded()))%"
    }

    var body: some View {
        HStack(spacing: 10) {
            SmallAppIcon(icon: app.icon, size: 17)
            Text(app.name)
                .font(.system(size: 12))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .frame(width: 58, alignment: .leading)
                .help(app.name)
            VolumeSlider(value: Binding(get: { entry.level },
                                        set: { level in
                                            var new = entry
                                            new.level = level
                                            if level > 0 { new.muted = false }
                                            onChange(new)
                                        }),
                         maxValue: store.allowBoost ? 2 : 1,
                         label: "\(app.name) volume in this scene")
                .opacity(entry.muted ? 0.4 : 1)
            Text(levelText)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .frame(width: 40, alignment: .trailing)
        }
        .frame(height: 38)
        .contentShape(Rectangle())
        .contextMenu {
            Button(entry.muted ? "Unmute" : "Mute") {
                var new = entry
                new.muted.toggle()
                onChange(new)
            }
            Menu("Output") { outputMenu }
            Divider()
            Button("Remove from scene", role: .destructive) { onChange(nil) }
        }
    }

    /// Default, every connected device, and the saved device if it's unplugged.
    @ViewBuilder private var outputMenu: some View {
        let devices = store.outputMonitor.devices
        Button { setOutput(nil) } label: {
            if entry.output == nil { Label("Default (follows system)", systemImage: "checkmark") }
            else { Text("Default (follows system)") }
        }
        Divider()
        ForEach(devices) { device in
            Button {
                store.noteDevice(device)
                setOutput(device.uid)
            } label: {
                if entry.output == device.uid { Label(device.name, systemImage: "checkmark") }
                else { Text(device.name) }
            }
        }
        if let current = entry.output, !devices.contains(where: { $0.uid == current }) {
            Button {} label: {
                Label("\(store.outputInfo(for: current).name) (not connected)", systemImage: "checkmark")
            }
            .disabled(true)
        }
    }

    private func setOutput(_ uid: String?) {
        var new = entry
        new.output = uid
        onChange(new)
    }
}

/// "Turns on for": websites that switch the scene on while they're in front in Safari.
private struct WebsiteList: View {
    var store: AppVolumeStore
    let scene: KnobbScene

    @State private var isAdding = false
    @State private var problem: String?

    private var sites: [String] { scene.websites ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(sites.isEmpty ? "Turn on for a website in Safari" : "Turns on in Safari for")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)

            WrapLayout(spacing: 6) {
                ForEach(sites, id: \.self) { site in
                    HStack(spacing: 5) {
                        Text(site).lineLimit(1).truncationMode(.middle)
                        Button { store.removeWebsite(site, from: scene.id) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Theme.secondaryText)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Remove \(site)")
                    }
                    .foregroundStyle(Theme.primaryText)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Theme.line, in: Capsule())
                }
                if isAdding {
                    InlineNameField(text: "", font: .systemFont(ofSize: 12), placeholder: "netflix.com",
                                    onCommit: add, onCancel: { isAdding = false })
                        .frame(width: 120, height: 16)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .overlay(Capsule().strokeBorder(Theme.accent))
                        .accessibilityLabel("Website address")
                } else {
                    Button { problem = nil; isAdding = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                            Text("Add website")
                        }
                        .foregroundStyle(Theme.secondaryText)
                        .frame(height: 24)
                        .contentShape(Rectangle())
                    }
                }
            }
            .font(.system(size: 12))
            .buttonStyle(.plain)

            if let problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accent)
            }
            if !sites.isEmpty, store.siteMonitor.access == .denied {
                HStack(spacing: 8) {
                    Text("Allow Knobb to control Safari under Automation.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    PillButton(title: "Open", label: "Open Automation settings",
                               action: { SafariSiteMonitor.openAccessSettings() })
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func add(_ text: String) {
        isAdding = false
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        problem = store.addWebsite(text, to: scene.id) ? nil : "That doesn't look like a website address."
    }
}

/// Lays views out left to right and wraps to a new line when they don't fit.
private struct WrapLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = frames(in: width, subviews: subviews)
        return CGSize(width: width.isFinite ? width : frames.map(\.maxX).max() ?? 0,
                      height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(in: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(in width: CGFloat, subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            defer { x += size.width + spacing; lineHeight = max(lineHeight, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

/// "+ Add app": apps Knobb knows about (playing, pinned, saved, or in another scene), or any installed
/// app picked from Applications. New apps start at 100%.
private struct AddAppMenu: View {
    var store: AppVolumeStore
    let sceneID: UUID
    let sceneName: String

    var body: some View {
        let candidates = store.sceneCandidates(excluding: sceneID)
        Menu {
            ForEach(candidates) { app in
                Button(app.name) { add(app.id) }
            }
            if !candidates.isEmpty { Divider() }
            Button("Other app…", action: chooseInstalledApp)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                Text("Add app")
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func add(_ appID: String) {
        store.setSceneEntry(SceneEntry(level: 1, muted: false, output: nil), for: appID, in: sceneID)
    }

    /// Scenes store bundle IDs, so an app without one (a bare script or tool) can't be added.
    private func chooseInstalledApp() {
        let panel = NSOpenPanel()
        panel.title = "Add an app to \(sceneName)"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        // Knobb lives in the menu bar, so bring it forward or the panel opens behind other windows.
        NSApp.activate()
        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls {
                if let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier {
                    add(id)
                }
            }
        }
    }
}

/// A single-line text field that takes focus with all its text selected.
/// Return or losing focus commits; Esc cancels. Also commits if it is removed while editing.
struct InlineNameField: NSViewRepresentable {
    let text: String
    var font: NSFont = .systemFont(ofSize: 14, weight: .semibold)
    var alignment: NSTextAlignment = .left
    var textColor = NSColor(Theme.primaryText)
    var placeholder: String? = nil
    var onCommit: (String) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCommit: onCommit, onCancel: onCancel) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.alignment = alignment
        field.textColor = textColor
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Once the field is in a window: focus it and select everything.
        DispatchQueue.main.async { field.selectText(nil) }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.commitIfNeeded(field.stringValue)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onCommit: (String) -> Void
        var onCancel: () -> Void
        private var finished = false

        init(onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func commitIfNeeded(_ text: String) {
            guard !finished else { return }
            finished = true
            onCommit(text)
        }

        /// Return and clicking elsewhere both end editing.
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            commitIfNeeded(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), !finished else { return false }
            finished = true
            onCancel()
            return true
        }
    }
}

#Preview {
    ScenesView(store: AppVolumeStore()) {}
        .frame(width: 360, height: 560)
        .background(Theme.background)
}
