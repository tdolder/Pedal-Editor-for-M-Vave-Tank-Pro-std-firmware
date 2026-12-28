import CoreText
import SwiftUI

/// A line of text to type in, without a frame of its own.
///
/// On the Mac this is not the TextField of SwiftUI: that one sometimes measures its height wrong while the window scales, and then draws the text too high or cuts it off.
struct Field {
    enum Face {
        case text, mono, plate
        var name: String { switch self { case .text: return "Geist"; case .mono: return "Geist Mono"; case .plate: return "LondrinaSolid-Regular" } }
    }
    @Binding var text: String
    var prompt = ""
    let label: String
    var hint = ""
    var face = Face.text
    let size: CGFloat
    /// Without a height it is as high as one line.
    var height: CGFloat?
    var color = Palette.ink, promptColor = Palette.soft
    /// The field lies on a light plate.
    var isOnLight = false, isNumber = false, isCentered = false
    /// Typing starts or stops here.
    var onFocus: (Bool) -> Void = { _ in }
    /// Return was pressed.
    var onReturn: () -> Void = {}
}

#if os(macOS)
import AppKit

extension Field: NSViewRepresentable {
    /// Stops typing, wherever that is.
    @MainActor static func leave() { NSApp.keyWindow?.makeFirstResponder(nil) }

    private var font: NSFont {
        let f = NSFont(name: face.name, size: size) ?? .systemFont(ofSize: size)
        guard face == .mono else { return f }
        // Medium, as Fonts.mono: "wght" 500 of the variable font
        return NSFont(descriptor: f.fontDescriptor.addingAttributes([.variation: [0x7767_6874: 500]]), size: size) ?? f
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> LineField {
        let v = LineField()
        v.isBordered = false; v.isBezeled = false; v.drawsBackground = false; v.focusRingType = .none
        // Not usesSingleLineMode: that places the line itself, on top of what LineCell does, and then it is not in the middle.
        v.cell?.isScrollable = true; v.cell?.wraps = false; v.lineBreakMode = .byClipping
        v.setContentHuggingPriority(.defaultLow, for: .horizontal); v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.delegate = context.coordinator
        v.onFocus = { [weak c = context.coordinator] in c?.parent.onFocus(true) }
        return v
    }
    func updateNSView(_ v: LineField, context: Context) {
        context.coordinator.parent = self
        let font = font, ink = NSColor(color)
        if v.font != font { v.font = font; (v.currentEditor() as? NSTextView)?.font = font; v.place(); v.needsDisplay = true }
        if v.textColor != ink { v.textColor = ink }
        v.alignment = isCentered ? .center : .natural
        v.appearance = NSAppearance(named: isOnLight ? .aqua : .darkAqua)
        // Not isEnabled, which would also make the text grey.
        let on = context.environment.isEnabled
        if v.isEditable != on { if !on, v.currentEditor() != nil { DispatchQueue.main.async { v.window?.makeFirstResponder(nil) } }; v.isEditable = on; v.isSelectable = on }
        let style = NSMutableParagraphStyle(); style.alignment = v.alignment; style.lineBreakMode = .byTruncatingTail
        v.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: font, .foregroundColor: NSColor(promptColor), .paragraphStyle: style])
        v.toolTip = hint.isEmpty ? nil : hint; v.setAccessibilityLabel(label)
        context.coordinator.show(in: v)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LineField, context: Context) -> CGSize? {
        let f = font, w = proposal.width ?? 100
        return CGSize(width: w.isFinite ? w : 1000, height: height ?? ceil(f.ascender - f.descender + f.leading))
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: Field
        init(_ parent: Field) { self.parent = parent }

        func show(in v: NSTextField) {
            // Not halfway an accent
            if (v.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
            if v.stringValue != parent.text { v.stringValue = parent.text }
        }
        func controlTextDidChange(_ note: Notification) {
            guard let v = note.object as? NSTextField, (v.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            // One line, also after pasting more
            parent.text = v.stringValue.components(separatedBy: .newlines).joined(separator: " ")
            // What was typed may have been refused.
            DispatchQueue.main.async { [weak self, weak v] in if let self, let v { self.show(in: v) } }
        }
        func controlTextDidEndEditing(_ note: Notification) { parent.onFocus(false) }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.onReturn(); if control.currentEditor() != nil { textView.selectAll(nil) }
            return true
        }
    }

    final class LineField: NSTextField {
        var onFocus: () -> Void = {}
        override class var cellClass: AnyClass? { get { LineCell.self } set {} }
        override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onFocus() }; return ok }
        /// A new size while typing also counts for the text that is being typed.
        override func setFrameSize(_ s: NSSize) { let new = s != frame.size; super.setFrameSize(s); if new { place() }; needsDisplay = true }
        /// Puts the text that is being typed in the middle again. Not halfway an accent.
        func place() {
            guard let e = currentEditor() as? NSTextView, !e.hasMarkedText() else { return }
            let at = e.selectedRange()
            cell?.select(withFrame: bounds, in: self, editor: e, delegate: self, start: at.location, length: at.length)
        }
    }

    /// Always puts the line in the middle of the height that it gets.
    final class LineCell: NSTextFieldCell {
        private func line(_ r: NSRect) -> NSRect {
            let h = min(r.height, ceil(super.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000)).height))
            // The cell keeps 2 points free on both sides.
            return NSRect(x: r.minX - 2, y: r.minY + ((r.height - h) / 2).rounded(), width: r.width + 4, height: h)
        }
        override func drawingRect(forBounds r: NSRect) -> NSRect { line(r) }
        // While typing, the text lies in the same place.
        override func edit(withFrame r: NSRect, in v: NSView, editor e: NSText, delegate d: Any?, event: NSEvent?) { super.edit(withFrame: line(r), in: v, editor: e, delegate: d, event: event) }
        override func select(withFrame r: NSRect, in v: NSView, editor e: NSText, delegate d: Any?, start: Int, length: Int) { super.select(withFrame: line(r), in: v, editor: e, delegate: d, start: start, length: length) }
        override func setUpFieldEditorAttributes(_ e: NSText) -> NSText {
            let e = super.setUpFieldEditorAttributes(e)
            if let ink = textColor { (e as? NSTextView)?.insertionPointColor = ink }
            return e
        }
    }
}
#else
import UIKit
extension Field: View {
    /// Stops typing and closes the keyboard.
    @MainActor static func leave() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
    var body: some View { Line(field: self) }

    private struct Line: View {
        let field: Field
        @FocusState private var focused: Bool
        var body: some View {
            let f = field
            TextField("", text: f.$text, prompt: Text(f.prompt).foregroundColor(f.promptColor)).textFieldStyle(.plain).focused($focused)
                .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(f.isNumber ? .numbersAndPunctuation : .default).submitLabel(.done)
                .font(f.face == .text ? Fonts.text(f.size) : f.face == .mono ? Fonts.mono(f.size) : Fonts.plate(f.size)).foregroundColor(f.color)
                .multilineTextAlignment(f.isCentered ? .center : .leading).frame(height: f.height).environment(\.colorScheme, f.isOnLight ? .light : .dark)
                .onChange(of: focused) { f.onFocus($0) }.onSubmit { f.onReturn() }.accessibilityLabel(f.label)
        }
    }
}
#endif
