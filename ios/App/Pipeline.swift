import Foundation

// Le modèle et les sessions C ne sont utilisés que depuis la file de transcription.
final class Pipeline {
    let queue = DispatchQueue(label: "fr.plume.transcription", qos: .userInitiated)
    private var engine: RecognitionEngine?
    private var live: LiveRecognizer?
    private var audio = [Float]()
    private var epoch = 0
    private var cut: Int?
    private var accepting = false
    static let maximum = 5 * 60 * 16_000

    func begin(folder: URL) throws {
        // Les trames du micro peuvent déjà attendre derrière ce chargement.
        // Si le chargement échoue, elles ne doivent rejoindre aucune autre prise.
        clear()
        if engine == nil { engine = try RecognitionEngine(.fr, folder: folder) }
        guard let engine else { throw ASRFailure("Le modèle français est indisponible.") }
        epoch = 0
        live = try LiveRecognizer(engine: engine)
        accepting = true
    }

    struct Frame {
        let version: Int
        let text: String?
        let seconds: Double
        let limit: Bool
    }

    func append(_ samples: [Float]) -> Frame? {
        guard accepting else { return nil }
        let block = Array(samples.prefix(Self.maximum - audio.count))
        audio.append(contentsOf: block)
        accepting = audio.count < Self.maximum
        let hypothesis = try? live?.push(block)
        return Frame(version: epoch, text: hypothesis, seconds: Double(audio.count)/16000, limit: !accepting)
    }

    func split(at version: Int) {
        guard accepting else { return }
        epoch = version
        cut = audio.count
        live = nil
        if let engine { live = try? LiveRecognizer(engine: engine) }
    }

    struct Output { let original: String; let suffix: String }
    func finish() throws -> Output {
        accepting = false
        live = nil
        defer { audio.removeAll(); cut = nil }
        guard !audio.isEmpty, let engine else { throw ASRFailure("Aucun son enregistré.") }
        let original = try engine.transcript(audio[...])
        let suffix = try cut.map { try engine.transcript(audio[$0...]) } ?? original
        return Output(original: original, suffix: suffix)
    }

    func clear() { accepting = false; live = nil; audio.removeAll(); cut = nil }
}
