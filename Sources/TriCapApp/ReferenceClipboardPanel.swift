import AppKit
import SwiftUI
import TriCapKit

/// The full text editor for references shared with the dot shelf.
@MainActor
final class ReferenceClipboardPanel: NSPanel {
    static let defaultSize = CGSize(width: 640, height: 374)
    private static let frameName = "TriCap Reference Clipboard"
    var onVisibilityChange: (() -> Void)?

    init(clipboard: ReferenceClipboard, onCopy: @escaping (ReferenceClipboard.Selection) -> Bool,
         onVisibilityChange: (() -> Void)? = nil) {
        self.onVisibilityChange = onVisibilityChange
        super.init(
            contentRect: CGRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = "Reference Clipboard"
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = CGSize(width: 510, height: 290)
        contentViewController = NSHostingController(rootView: ReferenceClipboardView(
            clipboard: clipboard,
            onCopy: { [weak self] selection in
                if onCopy(selection) { self?.orderOut(nil) }
            }
        ))
        setContentSize(Self.defaultSize)
        if !setFrameUsingName(Self.frameName) {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                setFrameTopLeftPoint(CGPoint(x: visible.maxX - frame.width - 20, y: visible.maxY - 32))
            }
        }
        setFrameAutosaveName(Self.frameName)
    }

    override func orderOut(_ sender: Any?) {
        let wasVisible = isVisible
        super.orderOut(sender)
        if wasVisible { onVisibilityChange?() }
    }

    override func close() {
        let wasVisible = isVisible
        super.close()
        if wasVisible { onVisibilityChange?() }
    }

    /// The accessory app has no Edit menu to route these keys to the panel's editor.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let editor = firstResponder as? NSTextView else { return super.performKeyEquivalent(with: event) }
        switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "a"): editor.selectAll(self)
        case (.command, "c"): editor.copy(self)
        case (.command, "x"): editor.cut(self)
        case (.command, "v"): editor.paste(self)
        case (.command, "z"): editor.undoManager?.undo()
        case ([.command, .shift], "z"): editor.undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

struct ReferenceClipboardView: View {
    let clipboard: ReferenceClipboard
    let onCopy: (ReferenceClipboard.Selection) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if clipboard.items.isEmpty {
                ContentUnavailableView(
                    "No References",
                    systemImage: "clipboard",
                    description: Text("Double-press ⌘ in a window to collect its reference.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    references
                    if let item = clipboard.items.first(where: { $0.id == clipboard.editingID }) {
                        editor(for: item)
                    }
                }
            }
            Divider()
            footer
        }
    }

    private var references: some View {
        ScrollViewReader { scroll in
            List(selection: Binding(get: { clipboard.editingID }, set: clipboard.edit)) {
                ForEach(clipboard.items) { item in
                    HStack(spacing: 8) {
                        Toggle("Select \(item.title)", isOn: Binding(
                            get: { clipboard.selectedIDs.contains(item.id) },
                            set: { selected in
                                if selected != clipboard.selectedIDs.contains(item.id) { clipboard.toggleSelection(item.id) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        Text(item.title).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .tag(item.id)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: clipboard.editingID, initial: true) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
        .frame(minWidth: 175, idealWidth: 214, maxWidth: 290)
    }

    private func editor(for item: ReferenceClipboard.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Reference Text").font(.headline)
                Spacer()
                Button("Remove Reference", systemImage: "trash", role: .destructive) {
                    clipboard.remove(item.id)
                }
                .labelStyle(.iconOnly)
                .help("Remove this reference")
            }
            TextEditor(text: Binding(
                get: { clipboard.items.first(where: { $0.id == item.id })?.text ?? "" },
                set: { clipboard.setText($0, for: item.id) }
            ))
            .id(item.id)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(4)
            .background(.background, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            .accessibilityLabel("Reference text")
        }
        .padding(12)
        .frame(minWidth: 310)
    }

    private var footer: some View {
        let selection = clipboard.selection
        let copyAll = clipboard.selectedIDs.isEmpty
        return HStack(spacing: 12) {
            Button("Clear All", role: .destructive) { clipboard.clear() }
                .disabled(clipboard.items.isEmpty)
            Spacer()
            Text(copyAll ? "\(selection?.count ?? 0) references" : "\(selection?.count ?? 0) selected")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button(copyAll ? "Copy All" : "Copy Selected") {
                if let current = clipboard.selection { onCopy(current) }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(selection == nil)
        }
        .padding(12)
    }
}
