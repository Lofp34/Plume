import Foundation
import JavaScriptCore

struct Rule: Identifiable, Codable, Equatable {
    var id = UUID()
    var from: String
    var to: String
    var enabled = true
    var agent = false
    static let standard: [Rule] = []
}

enum Mode: String, Codable, CaseIterable {
    case reply, comment, post
    var label: String {
        switch self { case .reply: return "Réponse"; case .comment: return "Commentaire"; case .post: return "Post" }
    }
}

// Réutilise les règles de Plume, sans navigateur. Les entrées utilisateur restent des valeurs JS.
final class Rules {
    private let js = JSContext()!
    private var corrector: JSValue?
    init(file: URL? = Bundle.main.url(forResource: "Regles", withExtension: "js")) {
        if let file, let source = try? String(contentsOf: file, encoding: .utf8) { js.evaluateScript(source) }
        update(Rule.standard)
    }
    func update(_ values: [Rule]) {
        let rules: [[String:Any]] = values.map { ["from":$0.from,"to":$0.to,"enabled":$0.enabled,"agent":$0.agent] }
        corrector = js.objectForKeyedSubscript("dictionary")?.call(withArguments: [rules])
    }
    private func transform(_ fn: JSValue?, _ args: [Any], _ fallback: String) -> String {
        guard let value = fn?.call(withArguments: args), value.isString else { return fallback }
        return value.toString() ?? fallback
    }
    func correct(_ t: String) -> String { transform(corrector,[t],t) }
    func shorten(_ t: String, sentence: Bool) -> String {
        transform(js.objectForKeyedSubscript("shorten"),[t,sentence],t)
    }
    func format(_ t: String, mode: Mode) -> String {
        transform(js.objectForKeyedSubscript("formatText"),[t,mode.rawValue],t)
    }
    func commands(_ t: String) -> String {
        transform(js.objectForKeyedSubscript("spokenCommands"),[t],t)
    }
}
