import SwiftUI
import AppKit

/// Lists saved scenes. Click one to apply it. Double-click a name (or right-click, Rename) to rename it in place.
struct ScenesView: View {
    var store: AppVolumeStore
    var onBack: () -> Void

    /// The scene whose name is being edited. Only one at a time.
    @State private var editingID: UUID?
    @State private var sceneToDelete: KnobbScene?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton {
                commitEdit()
                onBack()
            }

            Text("Scenes")
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 14)

            Text("Save how loud and where every app plays")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 2)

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
                        VStack(spacing: 0) {
                            Divider().overlay(Theme.divider)
                            ForEach(store.scenes) { scene in
                                SceneRow(store: store, scene: scene,
                                         isEditing: editingID == scene.id,
                                         onApply: { apply(scene) },
                                         onBeginEdit: { beginEdit(scene.id) },
                                         onCommit: { commit($0, for: scene) },
                                         onCancel: { editingID = nil })
                                    .id(scene.id)
                                    .contextMenu {
                                        Button("Rename") { beginEdit(scene.id) }
                                        Button("Update with current settings") { store.updateScene(scene.id) }
                                        Divider()
                                        Button("Delete…", role: .destructive) { sceneToDelete = scene }
                                    }
                                Divider().overlay(Theme.divider)
                            }
                        }
                        .padding(.top, 12)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: editingID) {
                        if let editingID { withAnimation { proxy.scrollTo(editingID) } }
                    }
                }
            }

            Button(action: saveNewScene) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                    Text("Save current as scene").fontWeight(.semibold)
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.buttonRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.buttonRadius).strokeBorder(Theme.border))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Clicking empty space commits an edit in progress.
        .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: commitEdit))
        .confirmationDialog("Delete \"\(sceneToDelete?.name ?? "")\"?",
                            isPresented: Binding(get: { sceneToDelete != nil },
                                                 set: { if !$0 { sceneToDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let scene = sceneToDelete { store.deleteScene(scene.id) }
            }
        }
    }

    // MARK: Actions

    /// Ends any inline edit. Resigning the text field's focus makes it commit its text.
    private func commitEdit() {
        guard editingID != nil else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        editingID = nil
    }

    private func beginEdit(_ id: UUID) {
        commitEdit()
        editingID = id
    }

    private func apply(_ scene: KnobbScene) {
        commitEdit()
        store.applyScene(scene.id)
    }

    private func commit(_ text: String, for scene: KnobbScene) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != scene.name { store.renameScene(scene.id, to: name) }
        if editingID == scene.id { editingID = nil }
    }

    /// Saves right away as "Scene N" (lowest unused number) and starts editing its name.
    private func saveNewScene() {
        commitEdit()
        let used = Set(store.scenes.map(\.name))
        let number = (1...).first { !used.contains("Scene \($0)") } ?? 1
        let scene = store.saveScene(named: "Scene \(number)")
        editingID = scene.id
    }
}

private struct SceneRow: View {
    var store: AppVolumeStore
    let scene: KnobbScene
    let isEditing: Bool
    var onApply: () -> Void
    var onBeginEdit: () -> Void
    var onCommit: (String) -> Void
    var onCancel: () -> Void

    private var isActive: Bool { store.activeSceneID == scene.id }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if isEditing {
                    InlineNameField(text: scene.name, onCommit: onCommit, onCancel: onCancel)
                        .frame(height: 20)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 1) }
                } else {
                    Text(scene.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                        // Double-click renames; the single click still applies the scene.
                        .onTapGesture(count: 2, perform: onBeginEdit)
                        .onTapGesture(perform: onApply)
                }
                Text(store.summary(of: scene))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isActive {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel("Active")
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture(perform: onApply)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Rename", onBeginEdit)
    }
}

/// A single-line text field that takes focus with all its text selected.
/// Return or losing focus commits; Esc cancels. Also commits if it is removed while editing.
struct InlineNameField: NSViewRepresentable {
    let text: String
    var font: NSFont = .systemFont(ofSize: 14, weight: .semibold)
    var alignment: NSTextAlignment = .left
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
        field.textColor = NSColor(Theme.primaryText)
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
