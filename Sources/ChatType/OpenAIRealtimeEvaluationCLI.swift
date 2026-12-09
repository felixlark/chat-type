import Foundation

enum OpenAIRealtimeEvaluationCLI {
    enum EvaluationError: LocalizedError {
        case usage
        case unsupportedRoute
        case emptyAudio
        case timeout(String?)

        var errorDescription: String? {
            switch self {
            case .usage:
                return "Usage: openai-realtime-evaluate --audio /absolute/path.wav"
            case .unsupportedRoute:
                return "Select OpenAI API recognition before running the realtime evaluation."
            case .emptyAudio:
                return "The evaluation audio is empty or not 24 kHz mono PCM16."
            case .timeout(let detail):
                return detail.map { "Realtime evaluation timed out: \($0)" }
                    ?? "Realtime evaluation timed out without transcript text."
            }
        }
    }

    @MainActor
    static func run(arguments: [String]) async throws {
        guard arguments.count == 2,
              arguments[0] == "--audio",
              arguments[1].hasPrefix("/") else {
            throw EvaluationError.usage
        }
        let config = try ConfigStore().load()
        guard config.transcription.provider == .openAICompatible else {
            throw EvaluationError.unsupportedRoute
        }

        let source = try OpenAIRealtimeGrowingPCM(url: URL(fileURLWithPath: arguments[1]))
        var pcm = Data()
        while let chunk = try source.next() {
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
        let writer = Task.detached {
            try await writePaced(evaluationAudio, to: temporary)
        }
        defer { writer.cancel() }

        var previewText = ""
        var errorText: String?
        var firstPreviewMs: Int?
        let durationMs = pcm.count / 48
        let waitMilliseconds = min(20_000, max(3_000, durationMs + 3_000))
        let deadline = DispatchTime.now().uptimeNanoseconds
            + UInt64(waitMilliseconds) * 1_000_000
        while DispatchTime.now().uptimeNanoseconds < deadline {
            previewText = await preview.state.preview()
            errorText = await preview.state.error()
            if firstPreviewMs == nil,
               !previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                firstPreviewMs = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            if let errorText, !errorText.isEmpty {
                break
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        guard !previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EvaluationError.timeout(errorText)
        }
        let result: [String: Any] = [
            "status": "success",
            "provider": TranscriptionProvider.openAICompatible.rawValue,
            "previewModel": OpenAIRealtimeProtocol.model,
            "finalFileModel": config.transcription.openAIModel,
            "endpoint": "wss://api.openai.com/v1/realtime?intent=transcription",
            "audioBytes": pcm.count,
            "firstPreviewMs": firstPreviewMs ?? 0,
            "evaluationWaitMs": waitMilliseconds,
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
