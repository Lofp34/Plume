import Foundation

struct ASRFailure: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum SpokenLanguage: String, CaseIterable {
    case fr, en, de, es, it, pt
    var name: String {
        switch self {
        case .fr: return "Français"
        case .en: return "Anglais"
        case .de: return "Allemand"
        case .es: return "Espagnol"
        case .it: return "Italien"
        case .pt: return "Portugais"
        }
    }
    var model: String {
        self == .fr || self == .de ? "fr-de.tzf" : "en-es-it-pt.tzf"
    }
}

struct ASRWord: Codable {
    let text: String
    let start, end: Double
    let join: Bool?
}

extension Array where Element == ASRWord {
    var transcript: String {
        var result = ""
        for word in self where !word.text.isEmpty {
            if !result.isEmpty && result.last?.isWhitespace != true &&
                word.join != true && word.text.first?.isWhitespace != true {
                result += " "
            }
            result += word.text
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

private func checkedPointer(_ make: (UnsafeMutablePointer<CChar>, Int) -> OpaquePointer?) throws -> OpaquePointer {
    var error = [CChar](repeating: 0, count: 512)
    guard let p = make(&error, 512) else {
        throw ASRFailure("TinyASR n’a pas pu démarrer. " + String(cString: error))
    }
    return p
}

private func asrJSON<T: Decodable>(_ type: T.Type, _ c: UnsafePointer<CChar>) throws -> T {
    do { return try JSONDecoder().decode(T.self, from: Data(bytes: c, count: strlen(c))) }
    catch { throw ASRFailure("La réponse du moteur TinyASR est illisible.") }
}

// Chaque instance vit et travaille sur une seule file série.
final class RecognitionEngine {
    let language: SpokenLanguage
    fileprivate let models: OpaquePointer

    init(_ language: SpokenLanguage, folder: URL) throws {
        self.language = language
        let acoustic = folder.appendingPathComponent(language.model).path
        let vad = folder.appendingPathComponent("silero_vad.onnx").path
        let para = folder.appendingPathComponent("tinypar.tpar").path
        let handle = try checkedPointer { tinyasr_load_file(acoustic, vad, $0, $1) }
        var error = [CChar](repeating: 0, count: 512)
        guard tinyasr_set_para_file(handle, para, &error, 512) == 1 else {
            tinyasr_free(handle)
            throw ASRFailure("Modèle de paragraphes indisponible. " + String(cString: error))
        }
        tinyasr_set_threads(handle, UInt32(min(2, ProcessInfo.processInfo.activeProcessorCount)))
        self.models = handle
    }

    deinit { tinyasr_free(models) }

}

final class LiveRecognizer {
    private struct Event: Decodable {
        let type: String
        let words, open, tail: [ASRWord]?
    }
    private let engine: RecognitionEngine
    private let session: OpaquePointer
    private var finalWords = [ASRWord]()
    private var active = [ASRWord]()
    init(engine: RecognitionEngine) throws {
        self.engine = engine
        session = try checkedPointer { tinyasr_session_new(engine.models, engine.language.rawValue, nil, 0, 0, $0, $1) }
    }
    deinit { tinyasr_session_free(session) }
    private func consume(_ data: UnsafePointer<CChar>?) throws -> Bool {
        guard let data else { throw ASRFailure("La transcription en direct a été interrompue.") }
        let events = try asrJSON([Event].self, data)
        for event in events {
            switch event.type {
            case "commit": finalWords += event.words ?? []; active = []
            case "replace": finalWords = event.words ?? []; active = []
            case "partial": active = (event.open ?? []) + (event.tail ?? [])
            default: break
            }
        }
        return !events.isEmpty
    }
    func push(_ block: [Float]) throws -> String? {
        let changed = try block.withUnsafeBufferPointer {
            try consume(tinyasr_session_push(session, $0.baseAddress, $0.count))
        }
        return changed ? (finalWords + active).transcript : nil
    }
    func finish() throws -> String {
        _ = try consume(tinyasr_session_finish(session))
        return finalWords.transcript
    }
}

extension RecognitionEngine {
    func transcript(_ pcm: ArraySlice<Float>) throws -> String {
        if pcm.isEmpty { return "" }
        let handle = try checkedPointer { tinyasr_file_new(models, language.rawValue, 0, $0, $1) }
        defer { tinyasr_file_free(handle) }
        var words = [ASRWord]()
        func drain() throws {
            while let value = tinyasr_file_next(handle) {
                words += try asrJSON([ASRWord].self, value)
            }
        }
        try pcm.withUnsafeBufferPointer { buf in
            for i in stride(from: 0, to: buf.count, by: 64000) {
                tinyasr_file_push(handle, buf.baseAddress?.advanced(by: i), min(64000, buf.count - i))
                try drain()
            }
        }
        tinyasr_file_finish(handle)
        try drain()
        return words.transcript
    }
}
