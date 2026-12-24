#if os(macOS) && CODEX_DESKTOP
import SwiftUI
import AppKit

/// Keep ordinary macOS text editing, undo, multiline input and IME composition.
/// Image paste/drop adds a reference beside the prompt, never rich text in it.
struct CodexPromptEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var height: CGFloat
    let addImages: (([CodexImage.Source]) -> Void)?
    let submit: () -> Void
    var accessibilityLabel = "输入消息，可粘贴图片，按 Command 回车发送"

    final class Editor: NSTextView {
        var pasteboard: NSPasteboard = .general
        var addImages: (([CodexImage.Source]) -> Void)?
        var submit: (() -> Void)?
        var resized: ((CGFloat) -> Void)?

        override func paste(_ sender: Any?) {
            if !accept(pasteboard) { super.paste(sender) }
        }
        func accept(_ board: NSPasteboard) -> Bool {
            guard let addImages else { return false }
            let images = CodexImage.sources(from:board)
            guard !images.isEmpty else { return false }
            addImages(images)
            return true
        }
        override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            if addImages != nil, menuItem.action == #selector(paste(_:)), pasteboard.availableType(from:[.png,.tiff,.fileURL]) != nil {
                return true
            }
            return super.validateMenuItem(menuItem)
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            // Plain NSTextView can disable Edit > Paste for a screenshot-only
            // clipboard, so also recognize the key equivalent at the editor.
            if event.charactersIgnoringModifiers?.lowercased() == "v",
               event.modifierFlags.intersection([.command,.shift,.control,.option]) == .command,
               window?.firstResponder === self, accept(pasteboard) { return true }
            if [36,76].contains(event.keyCode), event.modifierFlags.contains(.command),
               !hasMarkedText(), window?.firstResponder === self {
                submit?()
                return true
            }
            return super.performKeyEquivalent(with:event)
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            if addImages != nil, sender.draggingPasteboard.availableType(from:[.fileURL,.png,.tiff]) != nil { return .copy }
            return super.draggingEntered(sender)
        }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            if accept(sender.draggingPasteboard) { return true }
            return super.performDragOperation(sender)
        }
        override func layout() {
            super.layout()
            measure()
        }
        func measure() {
            guard let manager = layoutManager, let container = textContainer else { return }
            manager.ensureLayout(for:container)
            let bottom = max(manager.usedRect(for:container).maxY, manager.extraLineFragmentRect.maxY)
            resized?(min(116,max(46,ceil(bottom)+6)))
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: CodexPromptEditor
        init(_ owner: CodexPromptEditor) { self.owner = owner }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? Editor else { return }
            owner.text = view.string
            view.measure()
        }
        func textDidBeginEditing(_ notification: Notification) { owner.focused = true }
        func textDidEndEditing(_ notification: Notification) { owner.focused = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let editor = Editor(frame:.zero)
        editor.isRichText = false
        editor.isEditable = true
        editor.isSelectable = true
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.smartInsertDeleteEnabled = false
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize:14)
        editor.textColor = .labelColor
        editor.textContainerInset = NSSize(width:0,height:2)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width:0,height:CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel(accessibilityLabel)
        editor.registerForDraggedTypes([.fileURL,.png,.tiff,.string])
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? Editor else { return }
        context.coordinator.owner = self
        editor.addImages = addImages
        editor.submit = submit
        editor.resized = { size in
            if height != size { DispatchQueue.main.async { height = size } }
        }
        if editor.string != text && !editor.hasMarkedText() {
            editor.string = text
            editor.setSelectedRange(NSRange(location:(text as NSString).length,length:0))
            editor.undoManager?.removeAllActions(withTarget:editor)
            editor.measure()
        }
        if focused && editor.window?.firstResponder !== editor {
            DispatchQueue.main.async { [weak editor] in
                guard focused, let editor else { return }
                editor.window?.makeFirstResponder(editor)
            }
        }
    }
}
#endif
