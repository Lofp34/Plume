import Foundation
import CryptoKit
import Security

extension Rule {
    static func clean(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.split(whereSeparator: { $0.isWhitespace || $0 == "\u{feff}" }).joined(separator: " ")
    }
    static func key(_ value: String) -> String {
        clean(value).replacingOccurrences(of: "’", with: "'").lowercased(with: Locale(identifier: "fr"))
    }
    var key: String { Self.key(from) }
}

/// Le document réseau ne contient ni l’identifiant du brouillon, ni son texte, ni les prises.
struct LexiconRecord: Codable, Equatable {
    let from: String
    let to: String
    let enabled: Bool
    let agent: Bool
    let deleted: Bool
    let rev: Int
    let device: String

    var key: String { Rule.key(from) }
    var valid: Bool {
        !key.isEmpty && !Rule.clean(to).isEmpty && from.utf16.count <= 100 && to.utf16.count <= 100
        && rev >= 0 && rev < 9_007_199_254_740_990 && UUID(uuidString: device)?.uuidString.lowercased() == device
    }
    func asRule(_ id: UUID = UUID()) -> Rule {
        Rule(id: id, from: from, to: to, enabled: enabled, agent: agent)
    }
    init(_ rule: Rule, rev: Int, device: String, deleted: Bool = false) {
        from = Rule.clean(rule.from); to = Rule.clean(rule.to)
        enabled = rule.enabled; agent = rule.agent
        self.rev = rev; self.device = device; self.deleted = deleted
    }
    func sameRule(_ rule: Rule) -> Bool {
        !deleted && from == Rule.clean(rule.from) && to == Rule.clean(rule.to) && enabled == rule.enabled && agent == rule.agent
    }
    func supersedes(_ other: Self) -> Bool {
        if rev != other.rev { return rev > other.rev }
        if deleted != other.deleted { return deleted }
        return device > other.device
    }
}

struct LexiconBook: Codable, Equatable {
    let device: String
    private(set) var entries: [LexiconRecord]
    var associated = false

    init(_ initial: [Rule]) {
        device = UUID().uuidString.lowercased()
        let own = device
        var seen = Set<String>()
        entries = initial.filter { seen.insert($0.key).inserted }.map { rule in
            return LexiconRecord(rule, rev: 1, device: own)
        }
    }
    func rules(keeping existing: [Rule]) -> [Rule] {
        let ids = Dictionary(existing.map { ($0.key, $0.id) }, uniquingKeysWith: { a, _ in a })
        return entries.filter { !$0.deleted }.map { $0.asRule(ids[$0.key] ?? UUID()) }
    }
    mutating func edited(_ local: [Rule]) {
        let old = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var keys = Set<String>()
        var next: [LexiconRecord] = []
        for item in local where keys.insert(item.key).inserted {
            if let record = old[item.key], record.sameRule(item) {
                next.append(record)
            } else {
                next.append(LexiconRecord(item, rev: (old[item.key]?.rev ?? 0) + 1, device: device))
            }
        }
        for item in entries where !keys.contains(item.key) {
            next.append(item.deleted ? item : LexiconRecord(item.asRule(), rev: item.rev + 1, device: device, deleted: true))
        }
        entries = next
    }
    mutating func merge(_ cloud: [LexiconRecord]) throws -> Bool {
        var occupied = Set<String>()
        guard entries.allSatisfy({ $0.valid }),
              cloud.allSatisfy({ $0.valid && occupied.insert($0.key).inserted }) else { throw SyncIssue.data }
        let remote = Dictionary(uniqueKeysWithValues: cloud.map { ($0.key, $0) })
        var next: [LexiconRecord] = []
        for local in entries {
            guard let incoming = remote[local.key] else {
                next.append(local)
                continue
            }
            occupied.remove(local.key)
            if associated {
                next.append(local.supersedes(incoming) ? local : incoming)
            } else {
                // La deuxième installation rejoint les choix existants sans écraser une règle personnalisée.
                let newCustom = incoming.rev == 0 && !incoming.deleted && local.rev > 0
                next.append(newCustom ? local : incoming)
            }
        }
        next.append(contentsOf: cloud.filter { occupied.contains($0.key) })
        entries = next
        associated = true
        return entries.count != cloud.count || entries.contains { remote[$0.key] != $0 }
    }
}

enum SyncIssue: LocalizedError {
    case code, unauthorized, keychain, data, conflict, server, size
    var errorDescription: String? {
        switch self {
        case .code: return "Code incomplet. Colle les 32 caractères du code personnel."
        case .unauthorized: return "Code refusé. Vérifie le code de ton lexique."
        case .keychain: return "Le trousseau de l’iPhone est indisponible. Déverrouille l’appareil puis réessaie."
        case .data: return "Impossible de lire ou de vérifier ce lexique. Tes corrections locales sont conservées."
        case .conflict: return "Un autre appareil a modifié le lexique. Réessaie dans quelques instants."
        case .size: return "Lexique trop volumineux. Tes corrections restent sur cet appareil."
        case .server: return "Synchronisation en attente. Les corrections locales restent disponibles."
        }
    }
}

// La clé de déchiffrement est dérivée sur l’appareil, séparément du jeton d’accès.
struct LexiconKey {
    static let maxBoxSize = 1_500_000
    let code: String
    let bearer: String
    private let encryption: SymmetricKey
    init(_ raw: String) throws {
        let normalized = raw.lowercased().filter { !$0.isWhitespace && $0 != "-" }
        guard normalized.utf8.count == 32,
              normalized.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw SyncIssue.code }
        code = normalized
        bearer = SHA256.hash(data: Data(("plume-v1:access:" + normalized).utf8)).map { String(format:"%02x", $0) }.joined()
        encryption = SymmetricKey(data: SHA256.hash(data: Data(("plume-v1:encryption:" + normalized).utf8)))
    }
    private struct Document: Codable { let version: Int; let entries: [LexiconRecord] }
    func seal(_ entries: [LexiconRecord]) throws -> String {
        let bytes = try JSONEncoder().encode(Document(version: 1, entries: entries))
        guard let data = try AES.GCM.seal(bytes, using: encryption).combined else { throw SyncIssue.data }
        let box = data.base64EncodedString()
        guard box.utf8.count <= Self.maxBoxSize else { throw SyncIssue.size }
        return box
    }
    func open(_ box: String) throws -> [LexiconRecord] {
        guard box.utf8.count <= Self.maxBoxSize else { throw SyncIssue.size }
        guard let data = Data(base64Encoded: box),
              let sealed = try? AES.GCM.SealedBox(combined: data),
              let bytes = try? AES.GCM.open(sealed, using: encryption),
              let doc = try? JSONDecoder().decode(Document.self, from: bytes), doc.version == 1 else { throw SyncIssue.data }
        return doc.entries
    }
}

enum LexiconKeychain {
    private static var query: [String:Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Plume") + ".lexique.v1",
         kSecAttrAccount as String: LexiconAPI.endpoint?.host ?? "local",
         kSecAttrSynchronizable as String: false]
    }
    static func read() throws -> LexiconKey {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { throw SyncIssue.keychain }
        return try LexiconKey(String(decoding: data, as: UTF8.self))
    }
    static func save(_ key: LexiconKey) throws {
        let fields = [kSecValueData as String:Data(key.code.utf8), kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String:Any]
        let status = SecItemAdd(query.merging(fields) { _, b in b } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard SecItemUpdate(query as CFDictionary, fields as CFDictionary) == errSecSuccess else { throw SyncIssue.keychain }
        } else if status != errSecSuccess { throw SyncIssue.keychain }
    }
    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SyncIssue.keychain }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LexiconAPI {
    let key: LexiconKey
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)
    private let transport: Transport
    private let url: URL?
    init(key: LexiconKey, endpoint: URL? = LexiconAPI.endpoint, transport: @escaping Transport = { try await LexiconAPI.session.data(for:$0) }) {
        self.key = key
        self.url = endpoint
        self.transport = transport
    }
    static let endpoint = syncURL(host: Bundle.main.object(forInfoDictionaryKey:"PlumeSyncHost") as? String)
    static func syncURL(host: String?) -> URL? {
        guard let host, !host.isEmpty, host.utf8.count <= 253,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.utf8.count <= 63 && $0.first != "-" && $0.last != "-" &&
                  $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        return URL(string:"https://\(host)/api/lexicon")
    }
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 25
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private struct Reply: Decodable { let version: Int; let etag: String?; let box: String? }
    private func send(_ body: Data? = nil) async throws -> Reply {
        guard let url else { throw SyncIssue.server }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = body == nil ? "GET" : "PUT"
        request.setValue("Bearer " + key.bearer, forHTTPHeaderField:"Authorization")
        request.setValue("application/json", forHTTPHeaderField:"Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        }
        let (data,response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw SyncIssue.server }
        switch http.statusCode {
        case 200: break
        case 401,403: throw SyncIssue.unauthorized
        case 409,412: throw SyncIssue.conflict
        case 413: throw SyncIssue.size
        default: throw SyncIssue.server
        }
        guard let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any], json["etag"] != nil,
              body != nil || json["box"] != nil,
              let reply = try? JSONDecoder().decode(Reply.self, from:data),reply.version == 1 else { throw SyncIssue.data }
        return reply
    }
    func synchronize(_ book: LexiconBook) async throws -> LexiconBook {
        for attempt in 1...4 {
            try Task.checkCancellation()
            let remote = try await send()
            guard (remote.etag == nil) == (remote.box == nil) else { throw SyncIssue.data }
            var next = book
            let entries = try remote.box.map { try key.open($0) } ?? []
            if try next.merge(entries) {
                let payload: [String:Any] = ["version":1, "box":try key.seal(next.entries), "etag":remote.etag as Any? ?? NSNull()]
                try Task.checkCancellation()
                do {
                    let result = try await send(JSONSerialization.data(withJSONObject:payload))
                    guard let tag = result.etag, !tag.isEmpty else { throw SyncIssue.data }
                } catch SyncIssue.conflict where attempt < 4 { continue }
            }
            return next
        }
        throw SyncIssue.conflict
    }
}
