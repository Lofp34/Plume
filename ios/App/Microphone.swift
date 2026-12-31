import AVFoundation
import Foundation

/// Le propriétaire demande l’autorisation avant start(). Le traitement des
/// échantillons est sérialisé hors du thread principal, y compris à l’arrêt.
final class Microphone {
    enum Failure: String, LocalizedError {
        case noInput = "Aucun micro disponible. Vérifie le micro de l’iPhone."
        case format = "Format du micro incompatible. Essaie une autre entrée audio."
        case start = "Impossible de démarrer le micro. Vérifie les réglages de son et l’autorisation d’accès au micro."
        case configuration = "Le micro a changé. Relance la dictée dans Plume."
        case conversion = "Impossible de convertir le son du micro. Vérifie l’entrée audio et réessaie."
        var errorDescription: String? { rawValue }
    }

    private var engine: AVAudioEngine?
    private var stream: Stream?
    private var observer: NSObjectProtocol?

    func start(samples: @escaping ([Float]) -> Void, failed: @escaping (Failure) -> Void) throws {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard input.inputFormat(forBus: 0).channelCount > 0,
              format.channelCount > 0, format.sampleRate > 0 else { throw Failure.noInput }

        // Les notifications d’une ancienne prise ne doivent pas arrêter la suivante.
        let report: (Failure) -> Void = { [weak self, weak engine] issue in
            DispatchQueue.main.async {
                guard let self, let engine, self.engine === engine else { return }
                self.stop()
                failed(issue)
            }
        }
        let stream = try Stream(format: format, samples: samples, report: report)
        let size = AVAudioFrameCount(ceil(format.sampleRate / 10))
        do {
            // Laisser le bus choisir son format natif si le périphérique change
            // pendant l’installation. Le convertisseur contrôle chaque bloc reçu.
            #if compiler(>=6.4)
            if #available(iOS 27, macOS 27, *) {
                try input.installAudioTap(onBus: 0, bufferSize: size, format: nil) { buffer, _ in
                    stream.submit(AVAudioPCMBuffer(copying: buffer))
                }
            } else {
                input.installTap(onBus: 0, bufferSize: size, format: nil) { buffer, _ in
                    stream.submit(buffer.copy() as? AVAudioPCMBuffer)
                }
            }
            #else
            input.installTap(onBus: 0, bufferSize: size, format: nil) { buffer, _ in
                stream.submit(buffer.copy() as? AVAudioPCMBuffer)
            }
            #endif
            self.engine = engine
            self.stream = stream
            try engine.start()
        } catch {
            stop()
            throw Failure.start
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in report(.configuration) }
    }

    func stop() {
        guard let engine, let stream else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        self.engine = nil
        self.stream = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        stream.finish()
    }

    deinit { stop() }

    private final class Stream {
        private let queue = DispatchQueue(label: "tinyasr.microphone", qos: .userInitiated)
        private let converter: AVAudioConverter
        private let output: AVAudioPCMBuffer
        private let samples: ([Float]) -> Void
        private let report: (Failure) -> Void
        private var closed = false

        init(format: AVAudioFormat, samples: @escaping ([Float]) -> Void,
             report: @escaping (Failure) -> Void) throws {
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
                  let converter = AVAudioConverter(from: format, to: mono),
                  let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 1_600)
            else { throw Failure.format }
            converter.downmix = true
            self.converter = converter
            self.output = output
            self.samples = samples
            self.report = report
        }

        func submit(_ buffer: AVAudioPCMBuffer?) {
            queue.async { [self] in
                guard !closed else { return }
                guard let buffer else {
                    closed = true
                    report(.conversion)
                    return
                }
                guard buffer.format == converter.inputFormat else {
                    closed = true
                    report(.configuration)
                    return
                }
                if buffer.frameLength > 0 { convert(buffer) }
            }
        }

        func finish() {
            queue.sync {
                guard !closed else { return }
                closed = true
                convert(nil)
            }
        }

        private func convert(_ input: AVAudioPCMBuffer?) {
            var pending = input
            while true {
                output.frameLength = 0
                var error: NSError?
                let status = converter.convert(to: output, error: &error) { _, flag in
                    if let block = pending {
                        pending = nil
                        flag.pointee = .haveData
                        return block
                    }
                    flag.pointee = input == nil ? .endOfStream : .noDataNow
                    return nil
                }
                guard status != .error, let channel = output.floatChannelData?[0] else {
                    closed = true
                    report(.conversion)
                    return
                }
                // .inputRanDry peut aussi livrer le dernier bloc partiel.
                let count = Int(output.frameLength)
                if count > 0 { samples(Array(UnsafeBufferPointer(start: channel, count: count))) }
                if status != .haveData || count == 0 { return }
            }
        }
    }
}
