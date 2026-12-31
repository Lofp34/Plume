import UIKit

struct HostSelection: Equatable {
    let document: UUID
    let text: String
}

@MainActor protocol PlumeHost: AnyObject {
    var canWrite: Bool { get }
    func typeText(_ string: String)
    func eraseCharacter()
    func moveCursor(_ delta: Int)
    func showKeyboards(_ button: UIButton, _ event: UIEvent)
    func currentSelection() -> HostSelection?
}

final class KeyboardPanel: UIView, UITableViewDataSource, UITableViewDelegate {
    private enum Page { case voice, editing, typing, lexicon, correction }
    private enum Origin {
        case preview(UUID?, String, NSRange, DraftBuffer)
        case selection(HostSelection)
        case rule(new: Bool)
    }

    private let bridge: Bridge?
    private weak var host: PlumeHost?
    var resize: (() -> Void)?
    var showGlobe = false {
        didSet {
            guard oldValue != showGlobe else { return }
            pad.showsGlobe = showGlobe
            setNeedsLayout()
        }
    }

    private var page = Page.voice
    private var returnPage = Page.voice
    private var origin: Origin?
    private var snap: Snapshot?
    private var insertedID: UUID?
    private var operations = DictationEdits()
    private var undoStack: [(DictationEdits, String, DraftBuffer)] = []
    private var draft = DraftBuffer()
    private var correctionPage = Page.voice
    private var lastCorrected = ""
    private var rendered = ""
    private var unresolved = false
    private var showAlternative = false
    private var notice = ""
    private var noticeUntil = Date.distantPast
    private var waitingUntil = Date.distantPast
    private var lastCanStop = false
    private var lexicon: [KeyboardRule] = []
    private var writingFrom = false
    private var activeField: CorrectionField { writingFrom ? heard : written }
    private var canWrite: Bool { host?.canWrite == true && bridge != nil }
    private var live: Bool { snap?.phase == .live }
    private var canStop: Bool { live && canWrite }
    private var alreadyInserted: Bool { snap != nil && insertedID == snap?.id }

    private let title = UILabel()
    private let preview = UITextView(usingTextLayoutManager: false)
    private let editor = DraftEditor(frame: .zero)
    private let pad = FrenchKeypad(frame: .zero)
    private let heard = CorrectionField()
    private let written = CorrectionField()
    private let arrow = UIImageView(image: UIImage(systemName: "arrow.right"))
    private let list = UITableView(frame: .zero, style: .plain)
    private let empty = UILabel()

    private static func button(_ id: String, _ name: String, _ icon: String? = nil, filled: Bool = false) -> UIButton {
        let b = UIButton(type: .system)
        var cfg: UIButton.Configuration = filled ? .filled() : .tinted()
        cfg.cornerStyle = .medium
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4)
        if let icon { cfg.image = UIImage(systemName: icon) }
        else { cfg.title = name }
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var a = input
            a.font = .systemFont(ofSize: 16, weight: .semibold)
            return a
        }
        b.configuration = cfg
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.titleLabel?.minimumScaleFactor = 0.77
        b.titleLabel?.numberOfLines = 1
        b.accessibilityLabel = name
        b.accessibilityIdentifier = id
        return b
    }

    private let direct = button("direct", "Écrire directement dans l’application", "keyboard")
    private let modify = button("modify", "Modifier")
    private let collapse = button("collapse", "Réduire le clavier", "chevron.down")
    private let fixWord = button("fixWord", "Corriger")
    private let wave = button("wave", "Retour à la dictée", "waveform")
    private let globe = button("globe", "Changer de clavier", "globe")
    private let back = button("delete", "Retour arrière", "delete.left")
    private let stop = button("stop", "Arrêter la dictée", "stop.fill")
    private let insert = button("insert", "Insérer", filled:true)
    private let book = button("book", "Mon lexique", "book")
    private let undo = button("undo", "Annuler la dernière correction", "arrow.uturn.backward")
    private let cancel = button("close", "Retour", "chevron.left")
    private let add = button("add", "Ajouter une correction", "plus")
    private let selection = button("selection", "Corriger la sélection")
    private let apply = button("correct", "Corriger")
    private let save = button("remember", "Corriger et retenir", filled:true)
    private let compare = button("compare", "Voir ma correction")
    private var controls: [UIView] = []

    init(bridge: Bridge?, host: PlumeHost) {
        self.bridge = bridge
        self.host = host
        super.init(frame: .zero)
        backgroundColor = .systemGroupedBackground
        title.font = .systemFont(ofSize: 14, weight:.semibold)
        title.numberOfLines = 2
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.82
        title.accessibilityIdentifier = "status"
        preview.isEditable = false
        preview.isSelectable = false
        preview.isScrollEnabled = true
        preview.layer.cornerRadius = 12
        preview.backgroundColor = .secondarySystemGroupedBackground
        preview.font = .systemFont(ofSize: 18)
        preview.textColor = .label
        preview.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        preview.accessibilityIdentifier = "preview"
        preview.accessibilityHint = "Touche pour écrire. Touche deux fois un mot pour le corriger et le retenir."
        let single = UITapGestureRecognizer(target: self, action:#selector(tapPreview(_:)))
        let double = UITapGestureRecognizer(target: self, action:#selector(tapPreview(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail:double)
        preview.addGestureRecognizer(single)
        preview.addGestureRecognizer(double)
        editor.accessibilityIdentifier = "draft"
        editor.changed = { [weak self] in self?.edited() }
        heard.accessibilityIdentifier = "heard"
        written.accessibilityIdentifier = "written"
        heard.onFocus = { [weak self] in self?.focus(from:true) }
        written.onFocus = { [weak self] in self?.focus(from:false) }
        arrow.contentMode = .scaleAspectFit
        arrow.tintColor = .secondaryLabel
        list.dataSource = self
        list.delegate = self
        list.layer.cornerRadius = 10
        list.rowHeight = UITableView.automaticDimension
        list.estimatedRowHeight = 48
        list.backgroundColor = .secondarySystemGroupedBackground
        empty.numberOfLines = 0
        empty.font = .systemFont(ofSize: 16)
        empty.textAlignment = .center
        empty.textColor = .secondaryLabel
        empty.text = "Aucune correction pour le moment.\nTouche + pour en ajouter une."
        stop.tintColor = .systemRed
        fixWord.accessibilityHint = "Corriger et éventuellement retenir le mot sous le curseur."
        globe.addTarget(self, action: #selector(switchKeyboard(_:event:)), for:.allTouchEvents)
        let actions: [(UIButton,Selector)] = [
            (direct,#selector(typeMode)),(wave,#selector(voiceMode)),(back,#selector(erase)),
            (modify,#selector(startEditing)),(collapse,#selector(voiceMode)),(fixWord,#selector(correctWord)),
            (stop,#selector(stopVoice)),(insert,#selector(insertVoice)),(undo,#selector(revert)),
            (book,#selector(showBook)),(cancel,#selector(close)),(add,#selector(newRule)),
            (selection,#selector(editSelection)),(apply,#selector(correct)),(save,#selector(remember)),
            (compare,#selector(toggleAlternative))
        ]
        for (button,action) in actions { button.addTarget(self,action:action,for:.touchUpInside) }
        controls = [title,preview,editor,pad,heard,written,arrow,list,globe] + actions.map { $0.0 }
        for item in controls { addSubview(item) }
        pad.onGlobe = { [weak self] b, e in self?.host?.showKeyboards(b,e) }
        pad.onText = { [weak self] s in self?.input(s) }
        pad.onDelete = { [weak self] in self?.deleteKey() }
        pad.onReturn = { [weak self] in self?.returnKey() }
        pad.onMove = { [weak self] n in self?.move(n) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func preferredHeight(compact: Bool) -> CGFloat {
        switch page {
        case .voice: return compact ? 172 : 230
        case .lexicon: return compact ? 198 : 262
        case .typing: return compact ? 190 : 267
        case .editing: return compact ? 246 : 351
        case .correction: return compact ? 265 : 363
        }
    }

    // Les barres restent accessibles si iOS change la largeur ou réduit la hauteur.
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let edge: CGFloat = w < 350 ? 6 : 9
        let gap: CGFloat = 6
        let row: CGFloat = h < 210 || ((page == .correction || page == .editing) && h < 300) ? 36 : 44
        let first: CGFloat = 4, second = first + row + gap
        let contentWidth = w - 2*edge
        var shown = Set<ObjectIdentifier>()
        func place(_ control: UIView,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat) {
            shown.insert(ObjectIdentifier(control))
            let rect = CGRect(x:x,y:y,width:max(0,width),height:max(0,height)).integral
            if control.frame != rect { control.frame = rect }
        }
        func line(_ items: [(UIView, CGFloat)], y:CGFloat) {
            let room = contentWidth - gap*CGFloat(items.count-1) - items.reduce(0) { $0 + $1.1 }
            var x = edge
            for (item, fixed) in items {
                let width = fixed == 0 ? room : fixed
                place(item,x,y,width,row)
                x += width+gap
            }
        }
        var top: [(UIView,CGFloat)] = []
        switch page {
        case .voice:
            top.append((unresolved ? compare : title,0))
            if !undoStack.isEmpty { top.append((undo,row)) }
            top.append((direct,row))
            top.append((book,row))
            let last = h - row - gap
            place(preview,edge,second,contentWidth,last-second-gap)
            var bottom: [(UIView,CGFloat)] = []
            if showGlobe { bottom.append((globe,row)) }
            bottom.append((modify, w < 350 ? 80 : 100))
            bottom.append((back,row))
            if canStop { bottom.append((stop,row)) }
            bottom.append((insert,0))
            line(bottom,y:last)
        case .editing:
            top = [(collapse,row)]
            if !notice.isEmpty { top.append((title,0)) }
            else {
                top.append((fixWord,0))
                top.append((book,row))
            }
            if canStop { top.append((stop,row)) }
            if !live || !canWrite { top.append((insert, w < 350 ? 86 : 106)) }
            let height = min(h < 300 ? 54 : 84, max(36, (h-second)*0.31))
            place(editor,edge,second,contentWidth,height)
            place(pad,0,second+height+2,w,h-second-height-2)
        case .typing:
            top = [(wave,row),(notice.isEmpty ? selection : title,0),(book,row)]
            if canStop { top.append((stop,row)) }
            place(pad,0,second-3,w,h-second+3)
        case .lexicon:
            top = [(cancel,row),(title,0),(add,row)]
            if canStop { top.append((stop,row)) }
            if showGlobe { top.append((globe,row)) }
            place(list,edge,second,contentWidth,h-second-edge)
        case .correction:
            top = [(cancel,row),(title,0)]
            if canStop { top.append((stop,row)) }
            let left = floor((contentWidth - 26)*0.405)
            place(heard,edge,second,left,row)
            place(arrow,edge+left+4,second,18,row)
            place(written,edge+left+26,second,contentWidth-left-26,row)
            let actions = second+row+gap
            if case .rule = origin { line([(save,0)],y:actions) }
            else { line([(apply,floor(contentWidth*0.36)),(save,0)],y:actions) }
            place(pad,0,actions+row+2,w,h-actions-row-2)
        }
        line(top,y:first)
        for control in controls {
            let hidden = !shown.contains(ObjectIdentifier(control))
            if control.isHidden != hidden { control.isHidden = hidden }
        }
    }

    private func display(_ next: Page) {
        page = next
        notice = ""
        if next == .editing { editor.load(draft.text,selection:draft.selection) }
        pad.editingWord = next == .correction
        if next != .correction {
            origin = nil
            heard.load("",hint:"")
            written.load("",hint:"")
        }
        if next == .lexicon {
            lexicon = bridge?.keyboardLexicon() ?? []
            list.backgroundView = lexicon.isEmpty ? empty : nil
            list.reloadData()
        }
        updateUI()
        resize?()
        setNeedsLayout()
    }

    func dismiss() {
        // Rien du champ hôte ne doit survivre à un changement d’application.
        notice = ""
        origin = nil
        heard.load("",hint:"")
        written.load("",hint:"")
        preview.text = nil
        editor.load("",selection:NSRange(location:0,length:0))
        if snap == nil { draft.reset(""); undoStack.removeAll() }
        lexicon.removeAll()
        list.reloadData()
        page = .voice
        pad.editingWord = false
    }

    func refresh() {
        let next = bridge?.read()
        let newTake = next?.id != snap?.id
        if newTake {
            // Une prise terminée peut expirer au milieu d’une retouche. Garder
            // le brouillon en cours dans le clavier, jamais le texte d’une autre app.
            let startedHere = snap == nil && next?.phase == .live
            let keepEdits = (next == nil || startedHere) && draft.isModified && !alreadyInserted
            if !keepEdits { draft.reset(next?.text ?? "") }
            else {
                let saved = draft
                draft.reset("")
                draft.edit(saved.text,selection:saved.selection)
            }
            operations = DictationEdits()
            notice = ""
            lastCorrected = ""
            undoStack.removeAll()
            showAlternative = false
            unresolved = false
            waitingUntil = .distantPast
            if next?.phase == .live && page == .typing { display(.voice) }
        }
        let changed = newTake || next?.text != snap?.text || next?.phase != snap?.phase || next?.notice != snap?.notice
        let interruption = next?.notice != snap?.notice ? next?.notice : nil
        snap = next
        if changed {
            render()
            setNeedsLayout()
            if let interruption, page != .voice { tell(interruption,seconds:5) }
        }
        if noticeUntil <= Date() && !notice.isEmpty { notice = ""; setNeedsLayout() }
        updateUI()
    }

    private func render() {
        let result = operations.render(snap?.text ?? "")
        rendered = result.text
        let uncertainWord = result.unresolved > 0 && !lastCorrected.isEmpty
        if !uncertainWord { lastCorrected = rendered }
        draft.update(lastCorrected)
        unresolved = uncertainWord || draft.conflict
        if !unresolved { showAlternative = false }
        if page == .editing { editor.load(draft.text,selection:draft.selection) }
    }
    private var shownText: String { showAlternative ? rendered : draft.text }

    private func edited() {
        if draft.text != editor.text {
            rememberUndo()
            notice = ""
            setNeedsLayout()
        }
        draft.edit(editor.text,selection:editor.selectedRange)
        updateUI()
    }

    private func rememberUndo() {
        undoStack.append((operations,lastCorrected,draft))
        if undoStack.count > 16 { undoStack.removeFirst() }
    }

    private func updateUI() {
        let waiting = waitingUntil > Date()
        stop.isEnabled = !waiting
        let canInsert = (snap == nil || snap?.phase == .ready) && !alreadyInserted && !shownText.isEmpty
        insert.isEnabled = canInsert
        let label = alreadyInserted ? "Inséré" : (page == .editing && live ? "Micro actif" : "Insérer")
        if insert.configuration?.title != label {
            insert.configuration?.title = label
            insert.accessibilityLabel = label
        }
        let header: String
        switch page {
        case .voice:
            back.isEnabled = live ? canWrite && !waiting : snap?.phase != .finishing && !showAlternative && !shownText.isEmpty
            back.accessibilityLabel = live ? "Effacer le dernier mot dicté" : alreadyInserted ? "Effacer dans l’autre app" : "Effacer le dernier caractère du brouillon"
            let info: String
            switch snap?.phase {
            case .live:
                info = waiting ? "Arrêt demandé…" : canWrite ? "En direct · Touche pour modifier" : "En direct · Arrête la prise dans Plume"
            case .finishing: info = snap?.notice ?? "Relecture en cours…"
            case .ready: info = alreadyInserted ? "Texte inséré" : snap?.notice ?? "Touche le texte pour le modifier"
            case nil: info = shownText.isEmpty ? "Plume \(PlumeVersion.number)" : "Brouillon"
            }
            header = info
            let action = alreadyInserted ? "Clavier" : (shownText.isEmpty ? "Écrire" : "Modifier")
            if modify.configuration?.title != action {
                modify.configuration?.title = action
                modify.accessibilityLabel = action
            }
            if unresolved {
                let text = showAlternative ? "Voir ma version" : "Voir la relecture"
                if compare.configuration?.title != text { compare.configuration?.title = text; compare.accessibilityLabel = text }
            }
            let content = !shownText.isEmpty ? shownText : live ? "Je t’écoute…" : "Touche ici pour écrire…"
            preview.textColor = shownText.isEmpty ? .secondaryLabel : .label
            if preview.text != content {
                preview.text = content
                if live { preview.scrollRangeToVisible(NSRange(location:content.utf16.count,length:0)) }
                else { preview.setContentOffset(.zero,animated:false) }
            }
        case .typing: header = "Clavier Plume"
        case .editing:
            header = "Modifier"
            fixWord.isEnabled = !draft.text.isEmpty
        case .lexicon: header = "Mon lexique"
        case .correction:
            if case .rule(let new) = origin { header = new ? "Nouvelle correction" : "Modifier la correction" }
            else { header = live ? "Corriger · Micro actif" : "Corriger un mot" }
        }
        title.text = notice.isEmpty ? header : notice
        title.textColor = notice.isEmpty ? .label : .systemBlue
        if lastCanStop != canStop || (page == .voice && (undo.isHidden != undoStack.isEmpty || compare.isHidden == unresolved)) {
            lastCanStop = canStop
            setNeedsLayout()
        }
    }

    private func tell(_ message: String, seconds: Double = 3) {
        notice = message
        noticeUntil = Date().addingTimeInterval(seconds)
        updateUI()
        setNeedsLayout()
        UIAccessibility.post(notification:.announcement,argument:message)
    }

    @objc private func switchKeyboard(_ sender: UIButton,event:UIEvent) { host?.showKeyboards(sender,event) }
    @objc private func typeMode() { display(.typing) }
    @objc private func voiceMode() { display(.voice) }
    @objc private func showBook() { returnPage = page; display(.lexicon) }
    @objc private func close() {
        if page == .lexicon { display(returnPage) }
        else if case .rule = origin { display(.lexicon) }
        else if case .selection = origin { display(.typing) }
        else { display(correctionPage) }
    }
    private func command(_ action: Instruction.Action) {
        guard let bridge, canWrite, let current = bridge.read(),
              current.id == snap?.id, current.phase == .live else { refresh(); return }
        do {
            try bridge.send(action,id:current.id)
            if action == .stop { waitingUntil = Date().addingTimeInterval(2) }
        } catch { tell("Commande indisponible. Reviens dans Plume.") }
        refresh()
    }
    @objc private func stopVoice() { command(.stop) }
    @objc private func erase() {
        if live { command(.removeWord) }
        else if alreadyInserted { host?.eraseCharacter() }
        else if snap?.phase != .finishing && !draft.text.isEmpty {
            rememberUndo()
            let shorter = String(draft.text.dropLast())
            draft.edit(shorter,selection:NSRange(location:shorter.utf16.count,length:0))
            updateUI()
        }
    }
    @objc private func toggleAlternative() {
        showAlternative.toggle()
        updateUI()
    }
    @objc private func revert() {
        guard let previous = undoStack.popLast() else { return }
        (operations,lastCorrected,draft) = previous
        showAlternative = false
        render()
        display(.voice)
        tell("Correction annulée dans le texte.")
    }

    @objc private func insertVoice() {
        let value = shownText
        let current = bridge?.read()
        guard current?.id == snap?.id, current?.text == snap?.text,
              current == nil || current?.phase == .ready, !alreadyInserted, !value.isEmpty,
              value == (page == .editing ? editor.text : preview.text) else { refresh(); return }
        host?.typeText(value)
        insertedID = current?.id
        if current == nil { draft.reset(""); undoStack.removeAll() }
        display(.typing)
    }

    @objc private func tapPreview(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in:preview)
        if tap.numberOfTapsRequired == 2 { tapWord(at:point) }
        else { tapDraft(at:point) }
    }
    func tapDraft(at point:CGPoint) {
        var offset = draft.text.utf16.count
        if !draft.text.isEmpty, let p = preview.closestPosition(to:point) {
            offset = preview.offset(from:preview.beginningOfDocument,to:p)
        }
        openEditor(at:offset)
    }
    @objc private func startEditing() { openEditor(at:draft.text.utf16.count) }
    private func openEditor(at offset:Int) {
        if alreadyInserted { display(.typing); return }
        if showAlternative {
            rememberUndo()
            showAlternative = false
            draft.edit(rendered,selection:NSRange(location:offset,length:0))
            unresolved = false
        }
        draft.edit(draft.text,selection:NSRange(location:offset,length:0))
        display(.editing)
    }
    @objc private func correctWord() {
        guard let range = editor.selectWord() else {
            tell("Touche le mot à corriger.")
            return
        }
        editWord(at:range.location)
    }

    func tapWord(at point:CGPoint) {
        let p = CGPoint(x:point.x-preview.textContainerInset.left, y:point.y-preview.textContainerInset.top)
        let lm = preview.layoutManager
        let glyph = lm.glyphIndex(for:p,in:preview.textContainer)
        guard glyph < lm.numberOfGlyphs,
              lm.boundingRect(forGlyphRange:NSRange(location:glyph,length:1),in:preview.textContainer)
                .insetBy(dx:-2,dy:-3).contains(p), !shownText.isEmpty else { tapDraft(at:point);return }
        editWord(at: lm.characterIndexForGlyph(at:glyph))
    }

    private func editWord(at offset:Int) {
        guard !showAlternative, let range = DictationEdits.wordRange(in:shownText,at:offset),
              let swiftRange = Range(range,in:shownText) else { openEditor(at:offset);return }
        if alreadyInserted { display(.typing); tell("Sélectionne le mot dans le commentaire."); return }
        let from = String(shownText[swiftRange])
        guard from.utf16.count <= 100 else { tell("Choisis un mot plus court."); return }
        correctionPage = page
        edit(.preview(snap?.id,shownText,range,draft),from:from,to:from)
    }

    @objc private func editSelection() {
        guard let selected = host?.currentSelection(), !clean(selected.text).isEmpty,
              selected.text.utf16.count <= 100 else {
            tell("Sélectionne d’abord un mot dans le commentaire.")
            return
        }
        let from = selected.text.trimmingCharacters(in:.whitespacesAndNewlines)
        edit(.selection(selected),from:from,to:from)
    }

    @objc private func newRule() { edit(.rule(new:true),from:"",to:"") }
    private func edit(_ target: Origin, from:String,to:String) {
        origin = target
        let rule: Bool
        let new: Bool
        if case .rule(let fresh) = target { rule = true; new = fresh }
        else { rule = false; new = false }
        heard.load(from,hint:"Entendu")
        heard.isUserInteractionEnabled = new
        written.load(to,hint:"Écrire")
        let label = rule ? "Enregistrer" : "Corriger et retenir"
        save.configuration?.title = label
        save.accessibilityLabel = label
        save.configuration?.image = !canWrite ? UIImage(systemName:"lock") : nil
        save.configuration?.imagePadding = 4
        display(.correction)
        focus(from:new)
    }
    private func focus(from:Bool) {
        writingFrom = from
        heard.focus(from,selectAll:from)
        written.focus(!from,selectAll:!from)
    }
    private func input(_ s:String) {
        if page == .typing { host?.typeText(s) }
        else if page == .editing { editor.input(s) }
        else if page == .correction && !activeField.input(s) { tell("100 caractères maximum par expression.") }
    }
    private func deleteKey() {
        if page == .typing { host?.eraseCharacter() }
        else if page == .editing { editor.erase() }
        else if page == .correction { activeField.erase() }
    }
    private func move(_ delta:Int) {
        if page == .typing { host?.moveCursor(delta) }
        else if page == .editing { editor.move(delta) }
        else if page == .correction { activeField.move(delta) }
    }
    private func returnKey() {
        if page == .typing { host?.typeText("\n"); return }
        if page == .editing { editor.input("\n"); return }
        guard page == .correction else { return }
        if writingFrom { focus(from:false) }
        else if case .rule = origin { remember() }
        else { correct() }
    }
    private func clean(_ s:String) -> String {
        s.precomposedStringWithCanonicalMapping.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
    }
    @objc private func correct() { commit(learn:false) }
    @objc private func remember() { commit(learn:true) }

    private func commit(learn:Bool) {
        guard page == .correction, let target = origin else { return }
        let from = clean(heard.value), to = clean(written.value)
        guard !from.isEmpty, !to.isEmpty else { tell("Renseigne les deux expressions."); return }
        guard from != to else { tell("Tape la nouvelle orthographe à droite."); return }
        var revised = operations
        var manual: DraftBuffer?
        var corrected = ""
        switch target {
        case .preview(let id,let text,let range,var original):
            guard bridge?.read()?.id == id, snap?.id == id, let span = Range(range,in:text) else {
                tell("La prise a changé. Reviens à la dictée."); return
            }
            corrected = text.replacingCharacters(in:span,with:to)
            if original.isModified || id == nil || !revised.replace(in:text,range:range,with:to) {
                original.edit(corrected,selection:NSRange(location:range.location + to.utf16.count,length:0))
                manual = original
            }
        case .selection(let selected):
            guard selected == host?.currentSelection() else {
                tell("La sélection a changé. Sélectionne à nouveau le mot."); return
            }
            let s = selected.text
            let start = s.prefix(while: { $0.isWhitespace })
            let end = s.reversed().prefix(while: { $0.isWhitespace }).reversed()
            corrected = String(start) + to + String(end)
        case .rule: break
        }
        if learn {
            guard canWrite, let bridge else {
                tell("Pour retenir un mot, autorise l’accès complet de Plume dans Réglages.",seconds:6)
                return
            }
            do { try bridge.learn(KeyboardRule(from:from,to:to)) }
            catch { tell("Enregistrement impossible. Réessaie ou corrige une fois.",seconds:5); return }
        }
        switch target {
        case .preview:
            rememberUndo()
            if let manual { draft = manual }
            else { operations = revised; lastCorrected = corrected }
            render()
            display(correctionPage)
            refresh()
        case .selection:
            host?.typeText(corrected)
            display(.typing)
        case .rule: display(.lexicon)
        }
        if learn { tell("Correction enregistrée dans le lexique.") }
    }

    func tableView(_ tableView:UITableView, numberOfRowsInSection section:Int) -> Int { lexicon.count }
    func tableView(_ tableView:UITableView, cellForRowAt indexPath:IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"entry") ?? UITableViewCell(style:.default,reuseIdentifier:"entry")
        let rule = lexicon[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = rule.from+" → "+rule.to
        content.textProperties.font = .preferredFont(forTextStyle:.body)
        content.textProperties.numberOfLines = 0
        if !rule.enabled { content.secondaryText = "Désactivée dans Plume" }
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.backgroundColor = .secondarySystemGroupedBackground
        return cell
    }

    func tableView(_ tableView:UITableView, didSelectRowAt indexPath:IndexPath) {
        guard lexicon.indices.contains(indexPath.row) else { return }
        let rule = lexicon[indexPath.row]
        edit(.rule(new:false),from:rule.from,to:rule.to)
    }
}
