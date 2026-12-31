import Foundation

struct Snapshot: Codable {
    enum Phase: String, Codable { case live, finishing, ready }
    var id: UUID
    var phase: Phase
    var text: String
    var stamp = Date()
    var notice: String? = nil
    func valid(now: Date = Date()) -> Bool {
        let elapsed = now.timeIntervalSince(stamp)
        return elapsed >= -2 && elapsed < (phase == .ready ? 600 : 15)
    }
}

struct Instruction: Codable {
    enum Action: String, Codable { case stop, removeWord, removeSentence, consumed }
    var id: UUID
    var action: Action
    var stamp = Date()
}

// Le texte dicté et ses commandes utilisent deux fichiers distincts du lexique.
struct Bridge {
    let folder: URL
    static var shared: Bridge? {
        guard let name = Bundle.main.object(forInfoDictionaryKey:"PlumeGroup") as? String,
              let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) else { return nil }
        return Bridge(folder:url)
    }
    private var snapshotURL: URL { folder.appendingPathComponent("plume-current.json") }
    private var commandURL: URL { folder.appendingPathComponent("plume-control.json") }
    func publish(_ value: Snapshot) throws { try JSONEncoder().encode(value).write(to: snapshotURL, options: .atomic) }
    func read() -> Snapshot? {
        guard let data = try? Data(contentsOf: snapshotURL), let snap = try? JSONDecoder().decode(Snapshot.self,from:data),
              snap.valid() else { return nil }
        return snap
    }
    func send(_ action: Instruction.Action, id: UUID) throws {
        try JSONEncoder().encode(Instruction(id:id, action:action)).write(to:commandURL, options:.atomic)
    }
    func poll(for id: UUID) -> Instruction.Action? {
        guard let data = try? Data(contentsOf:commandURL) else { return nil }
        try? FileManager.default.removeItem(at: commandURL)
        guard let c = try? JSONDecoder().decode(Instruction.self,from:data), c.id == id,
              abs(c.stamp.timeIntervalSinceNow) < 5 else { return nil }
        return c.action
    }
    func clear() {
        for url in [snapshotURL,commandURL] { try? FileManager.default.removeItem(at:url) }
    }
}

// Le clavier ne reçoit ni identifiant de synchronisation, ni brouillon, ni historique des suppressions.
struct KeyboardRule: Codable, Equatable {
    var from: String
    var to: String
    var enabled: Bool = true
    var agent: Bool = false

    // Même normalisation que Rule.key dans l’app, sans dépendre de CryptoKit ou de JavaScriptCore.
    fileprivate static func clean(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace || $0 == "\u{feff}" }).joined(separator:" ")
    }
    fileprivate var normalizedKey: String {
        Self.clean(from).replacingOccurrences(of:"’",with:"'").lowercased(with:Locale(identifier:"fr"))
    }
}

// Les préférences d’activation et de contexte restent sous le contrôle de Plume.
private struct KeyboardPair: Codable {
    let from: String
    let to: String
    struct InvalidPair: LocalizedError {
        var errorDescription: String? { "Renseigne les deux expressions, avec 100 caractères maximum chacune." }
    }

    func checked() throws -> KeyboardRule {
        let cleanFrom = KeyboardRule.clean(from)
        let cleanTo = KeyboardRule.clean(to)
        guard !cleanFrom.isEmpty, !cleanTo.isEmpty, from.utf16.count <= 100, to.utf16.count <= 100,
              cleanFrom.utf16.count <= 100, cleanTo.utf16.count <= 100,
              !cleanFrom.contains("\0"), !cleanTo.contains("\0") else {
            throw InvalidPair()
        }
        return KeyboardRule(from:cleanFrom, to:cleanTo)
    }
}

struct KeyboardChanges {
    fileprivate var edits: [(url: URL, rule: KeyboardRule)] = []
    var isEmpty: Bool { edits.isEmpty }

    func applying(to original: [KeyboardRule], preserving keys: Set<String> = []) -> [KeyboardRule] {
        var result: [KeyboardRule] = []
        var indices: [String:Int] = [:]
        for item in original {
            let key = item.normalizedKey
            guard indices[key] == nil else { continue }
            indices[key] = result.count
            result.append(item)
        }
        for (_, rule) in edits {
            let key = rule.normalizedKey
            guard !keys.contains(key) else { continue }
            if let i = indices[key] {
                result[i].to = rule.to
            } else {
                indices[key] = result.count
                result.append(rule)
            }
        }
        return result
    }

    // Un ajout arrivé après la lecture du lot n’est jamais effacé. En cas d’échec, garder
    // les fichiers les plus récents pour que la reprise conserve la dernière correction.
    func acknowledge() throws {
        for (url, _) in edits {
            do { try FileManager.default.removeItem(at:url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
        }
    }
}

extension Bridge {
    private var lexiconFolder: URL { folder.appendingPathComponent("plume-lexique", isDirectory:true) }
    private var lexiconURL: URL { lexiconFolder.appendingPathComponent("corrections.json") }

    private func writeLexiconData(_ data: Data, to url: URL) throws {
        var directory = lexiconFolder
        try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
        #if os(iOS)
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try directory.setResourceValues(settings)
        try data.write(to:url, options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url, options:.atomic)
        #endif
    }

    // Seule l’app hôte écrit cette copie. Le clavier peut la consulter en lecture seule.
    func publishKeyboardLexicon(_ rules: [KeyboardRule]) throws {
        try writeLexiconData(JSONEncoder().encode(rules), to:lexiconURL)
    }

    func keyboardLexicon() -> [KeyboardRule] {
        // L’app remplace toujours la copie avant d’acquitter les ajouts.
        let changes = pendingKeyboardChanges()
        let rules = (try? JSONDecoder().decode([KeyboardRule].self,from:Data(contentsOf:lexiconURL))) ?? []
        return changes.applying(to:rules)
    }

    func learn(_ rule: KeyboardRule) throws {
        let clean = try KeyboardPair(from:rule.from,to:rule.to).checked()
        let pair = KeyboardPair(from:clean.from,to:clean.to)
        // Un fichier immuable par validation évite les écrasements entre deux extensions.
        let time = UInt64(Date().timeIntervalSince1970 * 1_000_000)
        let name = "ajout-\(time)-\(UUID().uuidString).json"
        try writeLexiconData(JSONEncoder().encode(pair), to:lexiconFolder.appendingPathComponent(name))
    }

    func pendingKeyboardChanges() -> KeyboardChanges {
        var pending = KeyboardChanges()
        let files = (try? FileManager.default.contentsOfDirectory(atPath:lexiconFolder.path)) ?? []
        for name in files.sorted() where name.hasPrefix("ajout-") && name.hasSuffix(".json") {
            let url = lexiconFolder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf:url), data.count <= 2048,
                  let pair = try? JSONDecoder().decode(KeyboardPair.self,from:data),
                  let rule = try? pair.checked() else { continue }
            pending.edits.append((url,rule))
        }
        return pending
    }
}
