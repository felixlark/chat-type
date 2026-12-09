import Foundation

enum OpenAIRealtimeEvaluationCLI {
    enum EvaluationError: LocalizedError {
        case usage
        case unsupportedRoute
        case emptyAudio
        case failed(String)
        case timeout(String?)

        var errorDescription: String? {
            switch self {
            case .usage:
                return "Usage: openai-realtime-evaluate --audio /absolute/path.wav [--timeout-seconds N]"
            case .unsupportedRoute:
                return "Select OpenAI API recognition with the official api.openai.com endpoint before running the realtime evaluation."
            case .emptyAudio:
                return "The evaluation audio is empty or not 24 kHz mono PCM16."
            case .failed(let detail):
                return "Realtime evaluation failed: \(detail)"
            case .timeout(let detail):
                return detail.map { "Realtime evaluation timed out: \($0)" }
                    ?? "Realtime evaluation timed out without transcript text."
            }
        }
    }

    struct Options: Equatable {
        let audioURL: URL
        let timeoutSeconds: Double?

        static func parse(_ arguments: [String]) throws -> Options {
            var audioURL: URL?
            var timeoutSeconds: Double?
            var index = 0
            while index < arguments.count {
                switch arguments[index] {
                case "--audio":
                    guard audioURL == nil, index + 1 < arguments.count else {
                        throw EvaluationError.usage
                    }
                    let path = arguments[index + 1]
                    guard path.hasPrefix("/") else { throw EvaluationError.usage }
                    audioURL = URL(fileURLWithPath: path)
                    index += 2
                case "--timeout-seconds":
                    guard timeoutSeconds == nil, index + 1 < arguments.count,
                          let value = Double(arguments[index + 1]),
                          value.isFinite, value > 0
                    else { throw EvaluationError.usage }
                    timeoutSeconds = value
                    index += 2
                default:
                    throw EvaluationError.usage
                }
            }
            guard let audioURL else { throw EvaluationError.usage }
            return Options(audioURL: audioURL, timeoutSeconds: timeoutSeconds)
        }
    }

    private actor EvaluationProgress {
        struct Snapshot: Sendable {
            let audioFinished: Bool
            let writerError: String?
        }

        private var audioFinished = false
        private var writerError: String?

        func markAudioFinished() {
            audioFinished = true
        }

        func markAudioFailed(_ error: Error) {
            writerError = error.localizedDescription
        }

        func snapshot() -> Snapshot {
            Snapshot(audioFinished: audioFinished, writerError: writerError)
        }
    }

    @MainActor
    static func run(arguments: [String]) async throws {
        let options = try Options.parse(arguments)
        let config = try ConfigStore().load()
        guard config.transcription.provider == .openAICompatible,
              LivePreviewProvider.isOfficialOpenAIEndpoint(
                  config.transcription.openAITranscriptionURL
              )
        else {
            throw EvaluationError.unsupportedRoute
        }

        let source = try OpenAIRealtimeGrowingPCM(url: options.audioURL)
        var pcm = Data()
        while let chunk = try source.next(includePartial: true) {
            pcm.append(chunk)
        }
        guard !pcm.isEmpty else { throw EvaluationError.emptyAudio }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("chattype-realtime-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(
            at: temporary.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try growingWAVHeader(pcmBytes: 0).write(to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)

        let start = DispatchTime.now().uptimeNanoseconds
        let preview = OpenAIRealtimePreview(
            fileURL: temporary,
            credentials: OpenAICompatibleCredentials(),
            config: config.transcription
        )
        defer { preview.cancel() }

        let evaluationAudio = pcm
        let progress = EvaluationProgress()
        let writer = Task.detached {
            do {
                try await writePaced(evaluationAudio, to: temporary)
                await progress.markAudioFinished()
            } catch {
                await progress.markAudioFailed(error)
            }
        }
        defer { writer.cancel() }

        var previewText = ""
        var firstPreviewMs: Int?
        var finishRequested = false
        let deadline = options.timeoutSeconds.map { Date().addingTimeInterval($0) }
        while true {
            try Task.checkCancellation()
            previewText = await preview.state.preview()
            let errorText = await preview.state.error()
            let progressSnapshot = await progress.snapshot()
            if firstPreviewMs == nil,
               !previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                firstPreviewMs = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            if let errorText, !errorText.isEmpty {
                throw EvaluationError.failed(errorText)
            }
            if let writerError = progressSnapshot.writerError {
                throw EvaluationError.failed(writerError)
            }
            if progressSnapshot.audioFinished, !finishRequested {
                await preview.requestFinish()
                finishRequested = true
            }
            if finishRequested, await preview.isFinished() {
                guard !previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw EvaluationError.failed("完整音频没有产生实时预听文本")
                }
                break
            }
            if let deadline, Date() >= deadline {
                throw EvaluationError.timeout(errorText)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        guard !previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EvaluationError.timeout(nil)
        }
        let evaluationWaitMs = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        let result: [String: Any] = [
            "status": "success",
            "provider": TranscriptionProvider.openAICompatible.rawValue,
            "previewModel": OpenAIRealtimeProtocol.model,
            "finalFileModel": config.transcription.openAIModel,
            "endpoint": "wss://api.openai.com/v1/realtime?intent=transcription",
            "audioBytes": pcm.count,
            "audioComplete": true,
            "firstPreviewMs": firstPreviewMs ?? 0,
            "evaluationWaitMs": evaluationWaitMs,
            "timeoutSeconds": options.timeoutSeconds.map { $0 as Any } ?? NSNull(),
            "preview": previewText,
        ]
        let output = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(output)
        FileHandle.standardOutput.write(Data([0x0A]))
    }

    private static func growingWAVHeader(pcmBytes: Int) -> Data {
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        append(UInt32(36 + pcmBytes))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(24_000))
        append(UInt32(48_000))
        append(UInt16(2))
        append(UInt16(16))
        data.append(Data("data".utf8))
        append(UInt32(pcmBytes))
        return data
    }

    nonisolated private static func writePaced(_ pcm: Data, to url: URL) async throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let clock = ContinuousClock()
        let began = clock.now
        var offset = 0
        while offset < pcm.count {
            let end = min(offset + 4_800, pcm.count)
            try await clock.sleep(until: began.advanced(
                by: .milliseconds((end / 48))
            ))
            try handle.write(contentsOf: pcm[offset..<end])
            offset = end
        }
        try handle.synchronize()
    }
}
