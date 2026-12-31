import SwiftUI
import Foundation
import AVFoundation
#if os(iOS)
import UIKit
#endif

struct Draft: Codable, Identifiable {
    var id = UUID()
    var base = ""
    var text = ""
    var raw = ""
    var mode: Mode = .reply
    var date = Date()
}

final class Studio: ObservableObject {
    enum Phase { case idle, preparing, live, finishing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var draft = Draft()
    @Published private(set) var drafts: [Draft] = []
    @Published private(set) var elapsed = 0
    @Published private(set) var preview = ""
    @Published var banner = ""
    @Published var auto = true
    @Published private(set) var lexicon: [Rule] = Rule.standard
    @Published private(set) var linked = false
    @Published private(set) var syncing = false
    @Published private(set) var syncMessage = ""
    private var book = LexiconBook([])
    private var syncTask: Task<Void, Never>?
    private var syncPending = false
    private let rules = Rules()
    private let microphone = Microphone()
    private let processor = Pipeline()
    private let defaults: UserDefaults
    private let bridge: Bridge?
    private var activeID = UUID()
    private var version = 0
    private var prefix = ""
    private var previousTap = ""
    private var interruptReason = ""
    private var timer: Timer?
    private var expiration: Timer?
    private var observer: NSObjectProtocol?
    private var inputRetries = 0
    private var clockStart = Date()
    private var didShare = false
    private var lastSent = Date.distantPast
    #if os(iOS)
    private var task: UIBackgroundTaskIdentifier = .invalid
    #endif

    init(defaults: UserDefaults = .standard, bridge: Bridge? = .shared) {
        self.defaults = defaults
        self.bridge = bridge
        if let data = defaults.data(forKey: "corrections"), let items = try? JSONDecoder().decode([Rule].self,from:data) {
            lexicon = items
        }
        if let data = defaults.data(forKey: "lexique-v5"), let saved = try? JSONDecoder().decode(LexiconBook.self,from:data) {
            book = saved
            linked = saved.associated
            lexicon = saved.rules(keeping:lexicon)
        } else {
            book = LexiconBook(lexicon)
        }
        rules.update(lexicon)
        if let data = defaults.data(forKey: "brouillons"), let items = try? JSONDecoder().decode([Draft].self,from:data) {
            drafts = items
            if let id = defaults.string(forKey:"selection"), let existing = drafts.first(where: {$0.id.uuidString == id}) {
                draft = existing
            }
        }
        auto = defaults.object(forKey:"miseEnForme") as? Bool ?? true
        if bridge?.read() == nil { bridge?.clear() }
        if !importKeyboardChanges() { _ = publishKeyboardRules() }
    }

    var busy: Bool { phase != .idle }
    var text: String { join(draft.text,preview) }
    var duration: String { String(format:"%02d:%02d",elapsed / 60,elapsed % 60) }
    var canShare: Bool { bridge != nil }
    private func join(_ a: String, _ b: String, separator: String = "\n\n") -> String {
        [a,b].filter { !$0.isEmpty }.joined(separator:separator)
    }
    private func formatted(_ t: String) -> String { auto ? rules.format(t,mode:draft.mode) : t }
    func saveLexicon(_ items: [Rule]) {
        guard !busy, linked || !syncing else { return }
        syncTask?.cancel()
        syncing = false
        // Une saisie ou suppression explicite dans l’app prime sur une correction
        // du clavier encore en attente. Un simple changement de préférence reste compatible.
        let old = Dictionary(lexicon.map { ($0.key,$0.to) },uniquingKeysWith:{ first,_ in first })
        let new = Dictionary(items.map { ($0.key,$0.to) },uniquingKeysWith:{ first,_ in first })
        let manual = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
        book.edited(items)
        persistLexicon(keeping:items)
        importKeyboardChanges(preserving:manual)
        refreshLexicon()
    }
    private var keyboardRules: [KeyboardRule] {
        lexicon.map { KeyboardRule(from:$0.from,to:$0.to,enabled:$0.enabled,agent:$0.agent) }
    }
    private func publishKeyboardRules() -> Bool {
        guard let bridge else { return false }
        do {
            try bridge.publishKeyboardLexicon(keyboardRules)
            return true
        } catch {
            return false
        }
    }
    @discardableResult
    private func importKeyboardChanges(preserving manual: Set<String> = []) -> Bool {
        guard !busy, let bridge else { return false }
        let changes = bridge.pendingKeyboardChanges()
        guard !changes.isEmpty else { return false }
        let ids = Dictionary(lexicon.map { ($0.key,$0.id) },uniquingKeysWith:{ first,_ in first })
        let updated = changes.applying(to:keyboardRules,preserving:manual).map {
            Rule(id:ids[Rule.key($0.from)] ?? UUID(),from:$0.from,to:$0.to,enabled:$0.enabled,agent:$0.agent)
        }
        // Pendant la requête, la dictée peut profiter des nouvelles règles. Le lot
        // reste intact pour être appliqué au résultat fusionné dès son retour.
        guard !syncing else { rules.update(updated); return false }
        let changed = updated != lexicon
        if changed {
            book.edited(updated)
            persistLexicon(keeping:updated, publish:false)
        }
        // Ne retirer que ce lot, après enregistrement de l’app et remplacement de la copie.
        if publishKeyboardRules() { try? changes.acknowledge() }
        return changed
    }
    private func persistLexicon(keeping existing: [Rule], publish: Bool = true) {
        lexicon = book.rules(keeping:existing)
        linked = book.associated
        rules.update(lexicon)
        defaults.set(try? JSONEncoder().encode(book),forKey:"lexique-v5")
        defaults.set(try? JSONEncoder().encode(lexicon),forKey:"corrections")
        if publish { _ = publishKeyboardRules() }
    }
    #if PLUME_CHECKS
    var simulatedSync: ((LexiconBook) throws -> LexiconBook)?
    #endif
    @MainActor private func synchronize(_ initial: LexiconBook, entered: String?) async throws -> (LexiconBook,LexiconKey?) {
        #if PLUME_CHECKS
        if let simulatedSync { return (try simulatedSync(initial), nil) }
        #endif
        let key = try entered.map { try LexiconKey($0) } ?? LexiconKeychain.read()
        return (try await LexiconAPI(key:key).synchronize(initial), entered == nil ? nil : key)
    }
    func refreshLexicon(_ entered: String? = nil) {
        // Cette méthode est aussi appelée au retour au premier plan, même hors ligne.
        importKeyboardChanges()
        guard LexiconAPI.endpoint != nil, !syncing, linked || entered != nil else { return }
        guard !busy else { syncPending = linked; return }
        syncPending = false
        syncing = true
        syncMessage = "Synchronisation en cours…"
        let initial = book
        syncTask = Task { @MainActor [weak self] in
            do {
                guard let (result,key) = try await self?.synchronize(initial,entered:entered) else { return }
                // Une dictée démarrée entre-temps doit conserver ses règles jusqu’à la relecture.
                while self?.busy == true { try await Task.sleep(nanoseconds: 500_000_000) }
                try Task.checkCancellation()
                guard let self else { return }
                if let key { try LexiconKeychain.save(key) }
                self.book = result
                self.persistLexicon(keeping:self.lexicon)
                self.syncMessage = "Synchronisé à " + Date().formatted(date:.omitted,time:.shortened)
            } catch {
                guard !Task.isCancelled else { return }
                self?.syncMessage = ((error as? SyncIssue) ?? .server).localizedDescription
            }
            guard let self else { return }
            self.syncing = false
            if self.importKeyboardChanges(), self.linked { self.refreshLexicon() }
        }
    }
    func disconnectLexicon() {
        syncTask?.cancel()
        syncing = false
        syncPending = false
        do {
            try LexiconKeychain.remove()
            book.associated = false
            persistLexicon(keeping:lexicon)
            importKeyboardChanges()
            syncMessage = "Appareil déconnecté. Tes corrections sont conservées ici."
        } catch {
            syncMessage = SyncIssue.keychain.localizedDescription
        }
    }
    private func persist() {
        draft.date = Date()
        drafts.removeAll { $0.id == draft.id }
        if !draft.text.isEmpty || !draft.raw.isEmpty { drafts.insert(draft,at:0) }
        defaults.set(try? JSONEncoder().encode(drafts),forKey:"brouillons")
        defaults.set(draft.id.uuidString,forKey:"selection")
    }
    func open(_ item: Draft? = nil) {
        guard !busy else { return }
        draft = item ?? Draft(mode:draft.mode)
        defaults.set(draft.id.uuidString,forKey:"selection")
        banner = ""
        bridge?.clear()
    }
    func removeDraft(_ item: Draft) {
        guard !busy else { return }
        drafts.removeAll { $0.id == item.id }
        if draft.id == item.id { open() }
        defaults.set(try? JSONEncoder().encode(drafts),forKey:"brouillons")
    }
    func edit(_ text: String) {
        guard !busy else { return }
        draft.text = text
        draft.base = text
        persist()
    }
    func format(mode: Mode? = nil, automatic: Bool? = nil) {
        guard !busy else { return }
        if let mode { draft.mode = mode }
        if let automatic { auto = automatic; defaults.set(auto,forKey:"miseEnForme") }
        if draft.raw.isEmpty { draft.raw = draft.base }
        draft.text = formatted(draft.base)
        persist()
    }

    func start() {
        guard !busy else { return }
        if importKeyboardChanges(), linked { refreshLexicon() }
        format()
        phase = .preparing
        banner = ""
        interruptReason = ""
        preview = ""; prefix = ""; elapsed = 0; version = 0; previousTap = ""
        let id = UUID()
        activeID = id
        expiration?.invalidate()
        bridge?.clear()
        #if os(iOS)
        if AVAudioApplication.shared.recordPermission == .granted {
            capture(id)
            return
        }
        AVAudioApplication.requestRecordPermission { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.activeID == id, self.phase == .preparing else { return }
                if !allowed {
                    self.fail("Autorise le microphone dans Réglages › Confidentialité et sécurité › Microphone.")
                    return
                }
                self.capture(id)
            }
        }
        #else
        fail("Le microphone est réservé à l’application iOS.")
        #endif
    }

    // Cette file est aussi celle de receive() et finish(). Le micro démarre
    // immédiatement, les premiers échantillons attendent TinyASR dans l’ordre.
    private func prepareRecognition(_ id: UUID, folder: URL) {
        processor.queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.processor.begin(folder:folder)
            } catch {
                DispatchQueue.main.async {
                    guard self.activeID == id, self.busy else { return }
                    self.fail("Impossible de charger la transcription dans Plume.")
                }
            }
        }
    }

    #if os(iOS)
    private func observeInterruptions(_ id: UUID) {
        let interrupted = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeID == id else { return }
                self.stop("Micro interrompu. Relance la dictée dans Plume.")
            }
        }
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            observer = NotificationCenter.default.addObserver(
                forName:AVAudioSession.didBecomeInactiveNotification, object:nil, queue:nil
            ) { _ in interrupted() }
            return
        }
        #endif
        observer = NotificationCenter.default.addObserver(
            forName:AVAudioSession.interruptionNotification, object:nil, queue:nil
        ) { notification in
            if let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue { interrupted() }
        }
    }

    private func capture(_ id: UUID) {
        guard id == activeID, phase == .preparing else { return }
        guard let folder = Bundle.main.resourceURL else { fail("Le modèle français est absent."); return }
        do {
            guard UIApplication.shared.applicationState == .active else {
                fail("Reviens dans Plume pour démarrer la dictée."); return
            }
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord,mode:.default,options:[.mixWithOthers,.allowBluetoothHFP,.defaultToSpeaker])
            try audio.setActive(true)
            observeInterruptions(id)
            prepareRecognition(id,folder:folder)
            try connectInput(id)
            activate()
        } catch {
            fail((error as? Microphone.Failure)?.rawValue ?? "Micro indisponible. Relance la dictée dans Plume.")
        }
    }
    #endif

    private func connectInput(_ id: UUID) throws {
        #if PLUME_CHECKS
        if let simulatedInput { try simulatedInput(); return }
        #endif
        try microphone.start(samples: { [weak self] samples in
            self?.receive(samples,id:id)
        }, failed:{ [weak self] issue in
            guard let self, self.activeID == id, self.phase == .live else { return }
            if issue == .configuration { self.reconnectInput(id) }
            else { self.stop(issue.rawValue) }
        })
    }

    // Une reconfiguration du moteur ne met pas fin à la session audio.
    // Reconstruire uniquement le micro, sans jamais réactiver la session iOS.
    private func reconnectInput(_ id: UUID) {
        guard activeID == id, phase == .live else { return }
        let delays: [TimeInterval] = [0.15, 0.35, 0.7]
        guard inputRetries < delays.count else { stop(Microphone.Failure.configuration.rawValue); return }
        let delay = delays[inputRetries]
        inputRetries += 1
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self, self.activeID == id, self.phase == .live else { return }
            self.tick() // Un arrêt au clavier ou la limite de durée priment.
            guard self.phase == .live else { return }
            do { try self.connectInput(id) }
            catch { self.reconnectInput(id) }
        }
    }

    private func activate() {
        inputRetries = 0
        phase = .live
        clockStart = Date()
        publish(.live,"")
        timer = Timer.scheduledTimer(withTimeInterval:0.20,repeats:true) { [weak self] _ in self?.tick() }
    }

    private func receive(_ samples: [Float], id: UUID) {
        self.processor.queue.async {
            guard let frame = self.processor.append(samples) else { return }
            DispatchQueue.main.async {
                guard self.activeID == id, self.phase == .live else { return }
                self.elapsed = Int(frame.seconds)
                if let hypothesis = frame.text, self.version == frame.version {
                    self.preview = self.join(self.prefix,self.rules.correct(hypothesis),separator:" ")
                    self.publish(.live,self.preview)
                }
                if frame.limit { self.stop("Fin des cinq minutes. Tu peux reprendre la dictée.") }
            }
        }
    }

    #if PLUME_CHECKS
    var simulatedInput: (() throws -> Void)?
    func simulateConfigurationChange() {
        precondition(simulatedInput != nil)
        reconnectInput(activeID)
    }
    func simulateTimeLimit() {
        clockStart = Date().addingTimeInterval(-301)
        tick()
    }

    func simulate(_ blocks: [Float], assets: URL) throws {
        precondition(!busy)
        activeID = UUID()
        version = 0
        banner = ""
        interruptReason = ""
        elapsed = 0
        prefix = ""
        preview = ""
        prepareRecognition(activeID,folder:assets)
        activate()
        for i in stride(from:0,to:blocks.count,by:1600) {
            receive(Array(blocks[i..<min(i+1600,blocks.count)]),id:activeID)
        }
    }
    #endif

    private func tick() {
        guard phase == .live else { return }
        if Date().timeIntervalSince(clockStart) >= 300 { stop("Fin des cinq minutes."); return }
        if Date().timeIntervalSince(lastSent) >= 2 { publish(.live,preview) }
        switch bridge?.poll(for:activeID) {
        case .stop: stop()
        case .removeWord: undo()
        case .removeSentence: undo(sentence:true)
        default: break
        }
    }
    func undo(sentence: Bool = false, double: Bool = false) {
        guard phase == .live else { return }
        let visible = double ? previousTap : preview
        guard !visible.isEmpty else { return }
        previousTap = visible
        prefix = rules.shorten(visible,sentence:sentence || double)
        preview = prefix
        version += 1
        let stamp = version
        processor.queue.async { [processor] in processor.split(at:stamp) }
        publish(.live,preview)
    }
    func stop(_ message: String = "") {
        guard phase == .live else { return }
        phase = .finishing
        interruptReason = message
        timer?.invalidate()
        timer = nil
        publish(.finishing,preview,notice:message.isEmpty ? nil : message)
        let id = activeID
        #if os(iOS)
        task = UIApplication.shared.beginBackgroundTask(withName:"Relecture Plume") { [weak self] in
            guard let self, self.activeID == id, self.phase == .finishing else { return }
            self.interruptReason = "Temps de relecture écoulé. Vérifie le texte provisoire."
            self.complete(nil)
        }
        #endif
        microphone.stop()
        deactivate()
        processor.queue.async { [weak self] in
            guard let self else { return }
            let output = try? self.processor.finish()
            DispatchQueue.main.async {
                guard self.activeID == id, self.phase == .finishing else { return }
                self.complete(output)
            }
        }
    }
    private func complete(_ output: Pipeline.Output?) {
        let raw = output?.original ?? preview
        let revised = output.map { join(prefix,rules.correct($0.suffix),separator:" ") } ?? preview
        let addition = auto ? rules.commands(revised) : revised
        draft.raw = join(draft.raw.isEmpty ? draft.base : draft.raw,raw)
        draft.base = join(draft.base,addition)
        draft.text = formatted(draft.base)
        preview = ""
        phase = .idle
        banner = interruptReason
        if banner.isEmpty {
            if raw.isEmpty && addition.isEmpty { banner = "Aucune parole détectée." }
            else if output == nil { banner = "Relecture indisponible. Vérifie la dictée provisoire." }
        }
        persist()
        // Ne pas transmettre au clavier les brouillons ou les prises antérieures.
        if addition.isEmpty && banner.isEmpty { bridge?.clear() }
        else { publish(.ready,addition.isEmpty ? "" : formatted(addition),notice:banner.isEmpty ? nil : banner) }
        endBackgroundTask()
        if importKeyboardChanges() || syncPending { refreshLexicon() }
    }
    func shareDraft() {
        guard !busy && !draft.text.isEmpty else { return }
        format()
        activeID = UUID()
        publish(.ready,draft.text)
        if didShare { banner = "Texte disponible dans le clavier Plume pendant 10 minutes." }
    }
    private func publish(_ phase: Snapshot.Phase, _ value: String, notice: String? = nil) {
        lastSent = Date()
        didShare = false
        guard let bridge else { return }
        do {
            try bridge.publish(Snapshot(id:activeID,phase:phase,text:value,notice:notice))
            didShare = true
            if phase == .ready {
                expiration?.invalidate()
                let id = activeID
                expiration = Timer.scheduledTimer(withTimeInterval:600,repeats:false) { [weak self] _ in
                    if self?.activeID == id { bridge.clear() }
                }
            }
        } catch { banner = "Échange avec le clavier indisponible. Le texte reste dans Plume." }
    }
    private func fail(_ message: String) {
        timer?.invalidate()
        timer = nil
        microphone.stop()
        processor.queue.async { [processor] in processor.clear() }
        deactivate()
        endBackgroundTask()
        phase = .idle
        banner = message
        publish(.ready,"",notice:message)
        if importKeyboardChanges() || syncPending { refreshLexicon() }
    }
    private func deactivate() {
        #if os(iOS)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        #endif
    }
    private func endBackgroundTask() {
        #if os(iOS)
        if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid }
        #endif
    }
}
