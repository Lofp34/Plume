import UIKit

// Le clavier ne consulte le texte de l’app hôte qu’à la demande de correction
// d’une sélection. La frappe ordinaire est adressée directement au champ hôte.
final class KeyboardViewController: UIInputViewController, PlumeHost {
    private lazy var panel = KeyboardPanel(bridge: Bridge.shared, host: self)
    private var timer: Timer?
    private var height: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: guide.topAnchor),
            panel.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: guide.trailingAnchor)
        ])
        panel.resize = { [weak self] in self?.sizeKeyboard() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if height == nil {
            height = view.heightAnchor.constraint(equalToConstant: 236)
            height?.priority = UILayoutPriority(999)
            height?.isActive = true
        }
        panel.showGlobe = needsInputModeSwitchKey
        panel.refresh()
        sizeKeyboard()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: true) { [weak self] _ in self?.panel.refresh() }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        panel.showGlobe = needsInputModeSwitchKey
        sizeKeyboard()
    }

    private func sizeKeyboard() {
        let compact = traitCollection.verticalSizeClass == .compact || view.bounds.width > 620
        let size = panel.preferredHeight(compact: compact) + view.safeAreaInsets.bottom
        if height?.constant != size { height?.constant = size }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
        panel.dismiss()
    }

    var canWrite: Bool { hasFullAccess }
    func typeText(_ string: String) { textDocumentProxy.insertText(string) }
    func eraseCharacter() { textDocumentProxy.deleteBackward() }
    func moveCursor(_ delta: Int) { textDocumentProxy.adjustTextPosition(byCharacterOffset: delta) }
    func showKeyboards(_ button: UIButton, _ event: UIEvent) {
        handleInputModeList(from: button, with: event)
    }
    func currentSelection() -> HostSelection? {
        guard let selected = textDocumentProxy.selectedText, !selected.isEmpty, selected.utf16.count <= 100 else { return nil }
        return HostSelection(document: textDocumentProxy.documentIdentifier, text: selected)
    }
}
