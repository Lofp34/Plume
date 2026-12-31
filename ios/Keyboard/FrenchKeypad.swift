import UIKit

final class FrenchKeypad: UIView {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onMove: ((Int) -> Void)?
    var onGlobe: ((UIButton, UIEvent) -> Void)?
    var showsGlobe = false {
        didSet {
            guard showsGlobe != oldValue else { return }
            globe.isHidden = !showsGlobe
            setNeedsLayout()
        }
    }
    var editingWord = false {
        didSet { if editingWord != oldValue { updateReturnKey() } }
    }

    private enum Page {
        case letters, accents, numbers, symbols

        var alphabetic: Bool { self == .letters || self == .accents }

        var rows: [String] {
            switch self {
            case .letters: return ["azertyuiop", "qsdfghjklm", "wxcvbn'"]
            case .accents: return ["éèêëàâäçîï", "ôöœùûüÿæñá", "íóúãõå’"]
            case .numbers: return ["1234567890", "-/:;()€&@\"", ".,?!'#+"]
            case .symbols: return ["[]{}#%^*+=", "_\\|~<>$£¥•", "«»…°’`&"]
            }
        }
    }

    // The whole cell is tappable, including the space between keycaps.
    private final class Key: UIButton {
        private let cap = UIView()
        private var fill: UIColor = .secondarySystemGroupedBackground

        override init(frame: CGRect) {
            super.init(frame: frame)
            cap.isUserInteractionEnabled = false
            cap.layer.cornerRadius = 6
            cap.layer.shadowOffset = CGSize(width: 0, height: 1)
            cap.layer.shadowOpacity = 0.26
            cap.layer.shadowRadius = 0
            insertSubview(cap, at: 0)
            titleLabel?.adjustsFontSizeToFitWidth = true
            titleLabel?.minimumScaleFactor = 0.65
            accessibilityTraits.insert(.keyboardKey)
            accessibilityLanguage = "fr-FR"
        }

        required init?(coder: NSCoder) { fatalError("init(coder:)") }

        override func layoutSubviews() {
            super.layoutSubviews()
            // UIKit crée parfois l’icône derrière la face de la touche.
            if subviews.first !== cap { sendSubviewToBack(cap) }
            guard bounds.width > 6, bounds.height > 8 else { cap.frame = .zero; return }
            cap.frame = bounds.insetBy(dx: bounds.width < 37 ? 2 : 3, dy: bounds.height < 44 ? 2 : 4)
        }

        override var isHighlighted: Bool {
            didSet { cap.backgroundColor = isHighlighted ? .systemGray3 : fill }
        }

        func show(_ text: String? = nil, icon: String? = nil, label: String? = nil,
                  special: Bool = false, blue: Bool = false) {
            fill = blue ? .systemBlue : special ? .systemGray4 : .secondarySystemGroupedBackground
            cap.backgroundColor = isHighlighted ? .systemGray3 : fill
            tintColor = blue ? .white : .label
            setTitleColor(tintColor, for: .normal)
            let size: CGFloat = (text?.count ?? 0) >= 3 ? 13 : 15
            titleLabel?.font = special || blue ? .systemFont(ofSize: size, weight: .medium) : .systemFont(ofSize: 22)
            setTitle(text, for: .normal)
            setImage(icon.flatMap { UIImage(systemName: $0) }, for: .normal)
            accessibilityLabel = label ?? text
        }
    }

    private var page: Page = .letters
    private var uppercase = false
    private let characters = [10, 10, 7].map { count in (0..<count).map { _ in Key(frame: .zero) } }
    private let shift = Key(), backspace = Key(), changePage = Key(), globe = Key()
    private let accents = Key(), hyphen = Key(), space = Key(), dot = Key(), enter = Key()
    private var rows: [[Key]] = []
    private var repeatTimer: Timer?
    private var repeated = false
    private var moveOffset = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        rows = [characters[0], characters[1], [shift] + characters[2] + [backspace],
                [changePage, globe, accents, hyphen, space, dot, enter]]
        for key in rows.joined() { addSubview(key) }
        for key in characters.joined() {
            key.addTarget(self, action: #selector(typeCharacter(_:)), for: .touchUpInside)
        }
        shift.addTarget(self, action: #selector(toggleShift), for: .touchUpInside)
        changePage.addTarget(self, action: #selector(toggleNumbers), for: .touchUpInside)
        accents.addTarget(self, action: #selector(toggleAccents), for: .touchUpInside)
        globe.show(icon: "globe", label: "Changer de clavier", special: true)
        globe.isHidden = !showsGlobe
        globe.addTarget(self, action: #selector(changeKeyboard(_:event:)), for: .allTouchEvents)
        backspace.show(icon: "delete.left", label: "Effacer le caractère précédent", special: true)
        backspace.addTarget(self, action: #selector(startDelete), for: [.touchDown, .touchDragEnter])
        backspace.addTarget(self, action: #selector(finishDelete), for: .touchUpInside)
        backspace.addTarget(self, action: #selector(stopDelete), for: [.touchCancel, .touchDragExit, .touchUpOutside])
        hyphen.show("-", label: "Trait d’union")
        dot.show(".", label: "Point")
        for key in [hyphen, dot] {
            key.addTarget(self, action: #selector(typeCharacter(_:)), for: .touchUpInside)
        }
        space.show("espace", label: "Espace")
        space.titleLabel?.font = .systemFont(ofSize: 15)
        space.accessibilityHint = "Glisser horizontalement pour déplacer le curseur."
        space.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Reculer d’un caractère") { [weak self] _ in self?.onMove?(-1); return true },
            UIAccessibilityCustomAction(name: "Avancer d’un caractère") { [weak self] _ in self?.onMove?(1); return true }
        ]
        space.addTarget(self, action: #selector(insertSpace), for: .touchUpInside)
        space.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragSpace(_:))))
        enter.addTarget(self, action: #selector(pressReturn), for: .touchUpInside)
        updateReturnKey()
        updatePage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let unit = bounds.width / 10
        let height = bounds.height / 4
        for (index, row) in rows.enumerated() {
            let widths: [CGFloat]
            switch index {
            case 2: widths = [1.5, 1, 1, 1, 1, 1, 1, 1, 1.5]
            case 3: widths = showsGlobe ? [1.3, 1.1, 1, 1, 3, 1, 1.6] : [1.3, 0, 1, 1, 4.1, 1, 1.6]
            default: widths = Array(repeating: 1, count: 10)
            }
            var x: CGFloat = 0
            for (key, width) in zip(row, widths) {
                let next = x + width * unit
                key.frame = CGRect(x: x.rounded(), y: CGFloat(index) * height,
                                   width: next.rounded() - x.rounded(), height: height)
                x = next
            }
        }
    }

    private func updateReturnKey() {
        if editingWord { enter.show("OK", label: "Valider le mot", blue: true) }
        else { enter.show(icon: "return", label: "Retour à la ligne", blue: true) }
    }

    private func updatePage() {
        for (keys, row) in zip(characters, page.rows) {
            for (key, character) in zip(keys, row) {
                let text = uppercase ? character.uppercased() : String(character)
                key.show(text, label: text == "'" || text == "’" ? "Apostrophe" : nil)
            }
        }
        if page.alphabetic {
            shift.show(icon: uppercase ? "shift.fill" : "shift", label: "Majuscule", special: true, blue: uppercase)
            shift.accessibilityValue = uppercase ? "Activée" : "Désactivée"
        } else {
            shift.show(page == .numbers ? "#+=" : "123", label: page == .numbers ? "Symboles" : "Chiffres", special: true)
            shift.accessibilityValue = nil
        }
        changePage.show(page.alphabetic ? "123" : "ABC", label: page.alphabetic ? "Chiffres" : "Lettres", special: true)
        accents.show(page == .accents ? "ABC" : "éà", label: page == .accents ? "Lettres" : "Lettres accentuées",
                     special: true, blue: page == .accents)
    }

    @objc private func typeCharacter(_ key: UIButton) {
        guard let text = key.currentTitle else { return }
        if page == .accents || uppercase {
            page = .letters
            uppercase = false
            updatePage()
        }
        onText?(text)
    }

    @objc private func toggleShift() {
        if page.alphabetic { uppercase.toggle() }
        else { page = page == .numbers ? .symbols : .numbers }
        updatePage()
    }

    @objc private func toggleNumbers() {
        page = page.alphabetic ? .numbers : .letters
        uppercase = false
        updatePage()
    }

    @objc private func toggleAccents() {
        page = page == .accents ? .letters : .accents
        updatePage()
    }

    @objc private func changeKeyboard(_ button: UIButton, event: UIEvent) { onGlobe?(button, event) }
    @objc private func pressReturn() { onReturn?() }
    @objc private func insertSpace() { onText?(" ") }

    @objc private func dragSpace(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { moveOffset = 0 }
        guard gesture.state == .began || gesture.state == .changed else { return }
        let offset = Int(gesture.translation(in: self).x / 10)
        if offset != moveOffset { onMove?(offset - moveOffset) }
        moveOffset = offset
    }

    @objc private func startDelete() {
        stopDelete()
        let timer = Timer(timeInterval: 0.085, target: self, selector: #selector(repeatDelete(_:)), userInfo: nil, repeats: true)
        timer.fireDate = Date().addingTimeInterval(0.4)
        repeatTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func repeatDelete(_ timer: Timer) {
        guard window != nil, !isHidden, backspace.isTracking, backspace.isTouchInside else { stopDelete(); return }
        repeated = true
        onDelete?()
    }

    @objc private func finishDelete() {
        let singleTap = !repeated
        stopDelete()
        if singleTap { onDelete?() }
    }

    @objc private func stopDelete() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeated = false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopDelete() }
    }
}
