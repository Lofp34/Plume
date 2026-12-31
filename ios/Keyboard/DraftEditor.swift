import UIKit

/// La destination conserve le focus. Le clavier modifie son brouillon local
/// et ne transmet rien au champ de destination pendant la retouche.
final class DraftEditor: UIView {
    // Le curseur doit bouger dès le premier toucher, avant toute frappe.
    // Attendre l’échec d’un recognizer à deux touches retarderait la sélection.
    private final class TextTap: UITapGestureRecognizer {
        private(set) var count = 0
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            count = touches.first?.tapCount ?? 1
            super.touchesEnded(touches, with:event)
        }
    }
    private let page = UITextView(usingTextLayoutManager: false)
    private let caret = UIView()
    private(set) var text = ""
    private(set) var selectedRange = NSRange(location: 0, length: 0)
    var changed: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        page.isEditable = false
        page.isSelectable = false
        page.contentInsetAdjustmentBehavior = .never
        page.backgroundColor = .secondarySystemGroupedBackground
        page.textColor = .label
        page.font = .systemFont(ofSize: 18)
        page.textContainerInset = UIEdgeInsets(top: 9, left: 8, bottom: 9, right: 8)
        page.layer.cornerRadius = 12
        page.layer.cornerCurve = .continuous
        addSubview(page)
        caret.isUserInteractionEnabled = false
        caret.backgroundColor = .systemBlue
        caret.layer.cornerRadius = 1
        page.addSubview(caret)

        page.addGestureRecognizer(TextTap(target: self, action: #selector(tapped(_:))))
        isAccessibilityElement = true
        accessibilityLabel = "Brouillon du clavier"
        accessibilityHint = "Balaye vers le haut ou le bas pour déplacer le curseur. Touche deux fois pour sélectionner un mot."
        accessibilityTraits = .adjustable
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityIncrement() { move(1) }
    override func accessibilityDecrement() { move(-1) }
    override func accessibilityActivate() -> Bool { selectWord() != nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard page.frame != bounds else { return }
        page.frame = bounds
        revealCaret()
    }

    private func revealCaret() {
        guard page.bounds.width > 0, page.bounds.height > 0 else { return }
        page.layoutIfNeeded()
        page.layoutManager.ensureLayout(for: page.textContainer)
        guard let position = page.position(from: page.beginningOfDocument, offset: NSMaxRange(selectedRange)) else { return }
        var rect = page.caretRect(for: position)
        if rect.height <= 0 || rect.isNull {
            let inset = page.textContainerInset
            rect = CGRect(x: inset.left + page.textContainer.lineFragmentPadding, y: inset.top,
                          width: 2, height: page.font?.lineHeight ?? 22)
        }
        rect.size.width = 2
        caret.frame = rect
        caret.isHidden = selectedRange.length > 0
        page.bringSubviewToFront(caret)
        page.scrollRectToVisible(rect.insetBy(dx: 0, dy: -5), animated: false)
    }

    // Les positions UIKit sont en UTF-16. Ne jamais couper un graphème, y
    // compris quand la dictée reformule un mot au cours de la saisie.
    private func bounded(_ selection: NSRange) -> NSRange {
        let string = text as NSString
        let start = min(max(selection.location, 0), string.length)
        let length = min(max(selection.length, 0), string.length - start)
        if length > 0 {
            return string.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length))
        }
        let point = start == 0 ? 0 : NSMaxRange(string.rangeOfComposedCharacterSequence(at: start - 1))
        return NSRange(location: point, length: 0)
    }

    func load(_ text: String, selection: NSRange) {
        self.text = text
        let storage = page.textStorage
        if !storage.string.utf16.elementsEqual(text.utf16) { page.text = text }
        if selectedRange.length > 0 {
            storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: storage.length))
        }
        selectedRange = bounded(selection)
        if selectedRange.length > 0 {
            storage.addAttribute(.backgroundColor, value: UIColor.systemBlue.withAlphaComponent(0.24), range: selectedRange)
            accessibilityValue = "Sélection, " + (text as NSString).substring(with: selectedRange)
        } else {
            accessibilityValue = text.isEmpty ? "Vide" : text
        }
        revealCaret()
    }

    private func select(_ range: NSRange) {
        guard range != selectedRange else { return }
        load(text, selection: range)
        changed?()
    }

    private func offset(at point: CGPoint) -> Int {
        layoutIfNeeded()
        let local = page.convert(point, from: self)
        guard let position = page.closestPosition(to: local) else { return text.utf16.count }
        return page.offset(from: page.beginningOfDocument, to: position)
    }

    func placeCaret(at point: CGPoint) {
        select(NSRange(location: offset(at: point), length: 0))
    }

    @objc private func tapped(_ tap: TextTap) {
        let point = offset(at: tap.location(in: self))
        if tap.count == 2, let range = word(at: point) {
            select(range)
        } else {
            select(NSRange(location: point, length: 0))
        }
    }

    private func word(at position: Int) -> NSRange? {
        DictationEdits.wordRange(in: text, at: position) ?? DictationEdits.wordRange(in: text, at: position - 1)
    }

    @discardableResult
    func selectWord() -> NSRange? {
        if selectedRange.length > 0 { return selectedRange }
        guard let range = word(at: selectedRange.location) else { return nil }
        select(range)
        return range
    }

    private func replace(_ range: NSRange, with value: String) {
        let updated = (text as NSString).replacingCharacters(in: range, with: value)
        load(updated, selection: NSRange(location: range.location + value.utf16.count, length: 0))
        changed?()
    }

    func input(_ s: String) { replace(selectedRange, with: s) }

    func erase() {
        if selectedRange.length > 0 {
            replace(selectedRange, with: "")
        } else if selectedRange.location > 0 {
            let previous = (text as NSString).rangeOfComposedCharacterSequence(at: selectedRange.location - 1)
            replace(previous, with: "")
        }
    }

    func move(_ delta: Int) {
        guard delta != 0 else { return }
        let base = delta < 0 ? selectedRange.location : NSMaxRange(selectedRange)
        let steps = selectedRange.length > 0 ? delta - delta.signum() : delta
        let start = String.Index(utf16Offset: base, in: text)
        let limit = steps < 0 ? text.startIndex : text.endIndex
        let index = text.index(start, offsetBy: steps, limitedBy: limit) ?? limit
        select(NSRange(location: index.utf16Offset(in: text), length: 0))
    }
}
