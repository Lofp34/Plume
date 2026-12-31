import UIKit

// Interne au clavier. Ne devient jamais premier répondant dans l'app de destination.
final class CorrectionField: UITextView {
    private(set) var value = ""
    private(set) var cursor = 0
    private(set) var replaceAll = false
    var onFocus: (() -> Void)?
    private var hint = ""
    private var active = false

    override var canBecomeFirstResponder: Bool { false }
    init() {
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .secondarySystemGroupedBackground
        isEditable = false
        isSelectable = false
        textContainerInset = UIEdgeInsets(top: 10, left: 5, bottom: 8, right: 5)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(place(_:))))
    }
    required init?(coder: NSCoder) { fatalError() }

    func load(_ string: String, hint: String) {
        value = string
        cursor = value.count
        replaceAll = false
        self.hint = hint
        accessibilityLabel = hint
        redraw()
    }

    func focus(_ selected: Bool, selectAll: Bool = false) {
        active = selected
        replaceAll = selected && selectAll && !value.isEmpty
        redraw()
    }

    override func accessibilityActivate() -> Bool {
        guard isUserInteractionEnabled else { return false }
        onFocus?()
        focus(true, selectAll:true)
        return true
    }

    @objc private func place(_ tap: UITapGestureRecognizer) {
        let p = tap.location(in: self)
        if !active { onFocus?(); focus(true,selectAll:true); return }
        guard let pos = closestPosition(to: p) else { return }
        let offset = self.offset(from: beginningOfDocument, to: pos)
        let corrected = offset - (replaceAll || offset <= value.prefix(cursor).utf16.count ? 0 : 1)
        cursor = min(value.count, String(decoding: value.utf16.prefix(max(0,corrected)), as: UTF16.self).count)
        replaceAll = false
        redraw()
    }

    func input(_ string: String) -> Bool {
        let prefix = replaceAll ? "" : String(value.prefix(cursor))
        let suffix = replaceAll ? "" : String(value.dropFirst(cursor))
        let next = prefix + string + suffix
        guard next.utf16.count <= 100 else { return false }
        value = next
        cursor = (prefix + string).count
        replaceAll = false
        redraw()
        return true
    }
    func erase() {
        if replaceAll { value = ""; cursor = 0 }
        else if cursor > 0 {
            value.remove(at:value.index(value.startIndex,offsetBy:cursor-1))
            cursor -= 1
        }
        replaceAll = false
        redraw()
    }
    func move(_ count: Int) {
        cursor = min(max(0,cursor+count),value.count)
        replaceAll = false
        redraw()
    }
    private func redraw() {
        let caret = value.prefix(cursor).utf16.count
        let output = NSMutableAttributedString(string: value.isEmpty ? hint : value, attributes: [
            .foregroundColor: value.isEmpty ? UIColor.secondaryLabel : UIColor.label,
            .font: UIFont.systemFont(ofSize: 17)
        ])
        if active {
            if replaceAll {
                output.addAttribute(.backgroundColor, value: UIColor.systemBlue.withAlphaComponent(0.20),
                                    range: NSRange(location: 0, length: output.length))
            } else {
                output.insert(NSAttributedString(string: "\u{2009}", attributes: [
                    .font:UIFont.systemFont(ofSize:17), .backgroundColor: UIColor.systemBlue
                ]), at: caret)
            }
        }
        layer.borderWidth = active ? 1.7 : 0
        layer.borderColor = UIColor.systemBlue.cgColor
        attributedText = output
        accessibilityValue = value + (replaceAll ? ", sélectionné" : "")
        if active { scrollRangeToVisible(NSRange(location: min(caret,output.length), length:0)) }
    }
}
