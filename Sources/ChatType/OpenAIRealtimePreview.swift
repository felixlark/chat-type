import Foundation
import OSLog

enum OpenAIRealtimeError: LocalizedError {
    case missingKey
    case connection(String)
    case protocolEvent(String)
    case audioFormat
    case audioNotReady

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "OpenAI 实时预览缺少 API Key。"
        case .connection(let detail):
            return "OpenAI 实时预览连接失败：\(detail)"
        case .protocolEvent(let detail):
            return "OpenAI 实时预览返回错误：\(detail)"
        case .audioFormat:
            return "录音格式不适合 OpenAI 实时预览。"
        case .audioNotReady:
            return "录音文件尚未就绪。"
        }
    }
}

protocol OpenAIRealtimeSocket: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    func close()
}

final class OpenAIRealtimeURLSocket: OpenAIRealtimeSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(apiKey: String) {
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("ChatType/0.6 (macOS)", forHTTPHeaderField: "User-Agent")
        task = URLSession.shared.webSocketTask(with: request)
        task.resume()
    }

    func send(_ data: Data) async throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw OpenAIRealtimeError.connection("无法编码 WebSocket 事件")
        }
        try await task.send(.string(text))
    }

    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            switch try await task.receive() {
            case .data(let data):
                return data
            case .string(let text):
                return Data(text.utf8)
            @unknown default:
                throw OpenAIRealtimeError.connection("未知 WebSocket 消息类型")
            }
        } onCancel: {
            close()
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

enum OpenAIRealtimeProtocol {
    static let model = "gpt-live-transcribe"

    static func sessionUpdate(config: TranscriptionConfig) throws -> Data {
        let keywords = config.hintTerms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter {
                !$0.isEmpty
                    && !$0.contains("<")
                    && !$0.contains(">")
                    && !$0.contains("\r")
                    && !$0.contains("\n")
            }

        var transcription: [String: Any] = [
            "model": model,
            "delay": "low",
        ]
        if !keywords.isEmpty {
            transcription["keywords"] = Array(keywords)
        }

        return try JSONSerialization.data(withJSONObject: [
            "type": "session.update",
            "session": [
                "type": "transcription",
                "audio": [
                    "input": [
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24_000,
                        ],
                        "transcription": transcription,
                        "turn_detection": NSNull(),
                    ],
                ],
            ],
        ])
    }

    static func append(audio: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "type": "input_audio_buffer.append",
            "audio": audio.base64EncodedString(),
        ])
    }

    static func commit() -> Data {
        Data(#"{"type":"input_audio_buffer.commit"}"#.utf8)
    }
}

enum OpenAIRealtimeEvent: Sendable, Equatable {
    case sessionCreated
    case sessionUpdated
    case committed(itemID: String, previousItemID: String?)
    case delta(itemID: String, text: String)
    case completed(itemID: String, transcript: String)
    case failed(itemID: String, message: String)
    case error(String)
    case ignored

    static func parse(_ data: Data) throws -> Self {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else {
            throw OpenAIRealtimeError.protocolEvent("无法解析事件")
        }

        switch type {
        case "session.created":
            return .sessionCreated
        case "session.updated":
            return .sessionUpdated
        case "input_audio_buffer.committed":
            guard let itemID = object["item_id"] as? String else { return .ignored }
            return .committed(
                itemID: itemID,
                previousItemID: object["previous_item_id"] as? String
            )
        case "conversation.item.input_audio_transcription.delta":
            guard let itemID = object["item_id"] as? String,
                  let delta = object["delta"] as? String else { return .ignored }
            return .delta(itemID: itemID, text: delta)
        case "conversation.item.input_audio_transcription.completed":
            guard let itemID = object["item_id"] as? String,
                  let transcript = object["transcript"] as? String else { return .ignored }
            return .completed(itemID: itemID, transcript: transcript)
        case "conversation.item.input_audio_transcription.failed":
            let error = object["error"] as? [String: Any]
            let message = error?["message"] as? String ?? "转写失败"
            return .failed(itemID: object["item_id"] as? String ?? "", message: message)
        case "error":
            let error = object["error"] as? [String: Any]
            return .error(error?["message"] as? String ?? "未知 Realtime 错误")
        default:
            return .ignored
        }
    }
}

actor OpenAIRealtimePreviewState {
    private struct Segment {
        var finalText: String?
        var delta = ""
    }

    private var segmentOrder: [String] = []
    private var segments: [String: Segment] = [:]
    private var previewText = ""
    private var firstError: String?
    private var completedEvents = 0

    func apply(_ event: OpenAIRealtimeEvent) {
        switch event {
        case .committed(let itemID, let previousItemID):
            ensureSegment(itemID, after: previousItemID)
            rebuildPreview()
        case .delta(let itemID, let text):
            ensureSegment(itemID)
            segments[itemID, default: Segment()].delta += text
            rebuildPreview()
        case .completed(let itemID, let transcript):
            ensureSegment(itemID)
            segments[itemID, default: Segment()].finalText = transcript
            segments[itemID, default: Segment()].delta = ""
            completedEvents += 1
            rebuildPreview()
        case .failed(_, let message), .error(let message):
            if firstError == nil { firstError = message }
        case .sessionCreated, .sessionUpdated, .ignored:
            break
        }
    }

    func preview() -> String {
        previewText
    }

    func error() -> String? {
        firstError
    }

    func completedCount() -> Int {
        completedEvents
    }

    private func ensureSegment(_ itemID: String, after previousItemID: String? = nil) {
        guard !itemID.isEmpty else { return }
        if let existingIndex = segmentOrder.firstIndex(of: itemID) {
            guard let previousItemID,
                  let previousIndex = segmentOrder.firstIndex(of: previousItemID)
            else { return }
            let targetIndex = segmentOrder.index(after: previousIndex)
            guard existingIndex != targetIndex else { return }
            segmentOrder.remove(at: existingIndex)
            let adjustedTarget = existingIndex < targetIndex ? targetIndex - 1 : targetIndex
            segmentOrder.insert(itemID, at: adjustedTarget)
            return
        }
        segments[itemID] = Segment()
        if let previousItemID,
           let previousIndex = segmentOrder.firstIndex(of: previousItemID) {
            segmentOrder.insert(itemID, at: segmentOrder.index(after: previousIndex))
        } else {
            segmentOrder.append(itemID)
        }
    }

    private func rebuildPreview() {
        previewText = segmentOrder.compactMap { itemID in
            guard let segment = segments[itemID] else { return nil }
            if let finalText = segment.finalText {
                return finalText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let partial = segment.delta.trimmingCharacters(in: .whitespacesAndNewlines)
            return partial.isEmpty ? nil : partial
        }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
    }
}

@MainActor
protocol OpenAIRealtimePreviewControlling: AnyObject {
    func currentPreview() async -> String
    func cancel()
}

final class OpenAIRealtimeGrowingPCM {
    private let handle: FileHandle
    private var offset: UInt64

    init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        do {
            func read(_ count: Int) throws -> Data {
                let data = try handle.read(upToCount: count) ?? Data()
                guard data.count == count else { throw OpenAIRealtimeError.audioNotReady }
                return data
            }

            let header = try read(12)
            guard String(decoding: header.prefix(4), as: UTF8.self) == "RIFF",
                  String(decoding: header.suffix(4), as: UTF8.self) == "WAVE" else {
                throw OpenAIRealtimeError.audioFormat
            }

            var formatIsValid = false
            while true {
                let chunk = [UInt8](try read(8))
                let size = Int(chunk[4]) | Int(chunk[5]) << 8 | Int(chunk[6]) << 16 | Int(chunk[7]) << 24
                let name = String(decoding: chunk.prefix(4), as: UTF8.self)
                if name == "data" {
                    guard formatIsValid else { throw OpenAIRealtimeError.audioFormat }
                    break
                }

                if name == "fmt " {
                    guard size >= 16 else { throw OpenAIRealtimeError.audioFormat }
                    let format = [UInt8](try read(16))
                    let audioFormat = Int(format[0]) | Int(format[1]) << 8
                    let channels = Int(format[2]) | Int(format[3]) << 8
                    let sampleRate = Int(format[4]) | Int(format[5]) << 8 | Int(format[6]) << 16 | Int(format[7]) << 24
                    let blockAlign = Int(format[12]) | Int(format[13]) << 8
                    let bits = Int(format[14]) | Int(format[15]) << 8
                    formatIsValid = audioFormat == 1
                        && channels == 1
                        && sampleRate == 24_000
                        && blockAlign == 2
                        && bits == 16
                    try handle.seek(toOffset: handle.offset() + UInt64(size - 16 + size % 2))
                } else {
                    try handle.seek(toOffset: handle.offset() + UInt64(size + size % 2))
                }
            }
            self.handle = handle
            offset = try handle.offset()
        } catch {
            try? handle.close()
            throw error
        }
    }

    deinit {
        try? handle.close()
    }

    func next(includePartial: Bool = false) throws -> Data? {
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: 4_800) ?? Data()
        guard !data.isEmpty, includePartial || data.count == 4_800 else { return nil }
        offset += UInt64(data.count)
        return data
    }
}

@MainActor
final class OpenAIRealtimePreview: OpenAIRealtimePreviewControlling {
    let state: OpenAIRealtimePreviewState
    private let control: OpenAIRealtimeControl
    private let task: Task<Void, Never>
    nonisolated private static let logger = Logger(
        subsystem: AppIdentity.loggingSubsystem,
        category: "OpenAIRealtime"
    )

    init(
        fileURL: URL,
        credentials: OpenAICompatibleCredentials,
        config: TranscriptionConfig,
        socketFactory: @escaping @Sendable (String) -> any OpenAIRealtimeSocket = {
            OpenAIRealtimeURLSocket(apiKey: $0)
        }
    ) {
        let state = OpenAIRealtimePreviewState()
        let control = OpenAIRealtimeControl()
        self.state = state
        self.control = control
        task = Task.detached(priority: .userInitiated) {
            do {
                guard let key = try credentials.load(config: config) else {
                    throw OpenAIRealtimeError.missingKey
                }
                let socket = socketFactory(key)
                try await withTaskCancellationHandler {
                    defer { socket.close() }
                    try await Self.run(
                        fileURL: fileURL,
                        config: config,
                        socket: socket,
                        state: state,
                        control: control
                    )
                } onCancel: {
                    socket.close()
                }
            } catch is CancellationError {
                return
            } catch {
                Self.logger.error("Realtime preview stopped: \(error.localizedDescription, privacy: .public)")
                await state.apply(.error(error.localizedDescription))
            }
        }
    }

    func cancel() {
        task.cancel()
    }

    func currentPreview() async -> String {
        await state.preview()
    }

    func requestFinish() async {
        await control.requestFinish()
    }

    func isFinished() async -> Bool {
        await control.isFinished()
    }

    deinit {
        task.cancel()
    }

    private static func run(
        fileURL: URL,
        config: TranscriptionConfig,
        socket: any OpenAIRealtimeSocket,
        state: OpenAIRealtimePreviewState,
        control: OpenAIRealtimeControl
    ) async throws {
        try await waitForSessionEvents(socket: socket, state: state)
        try await socket.send(OpenAIRealtimeProtocol.sessionUpdate(config: config))
        try await waitForSessionEvents(socket: socket, state: state, requireUpdated: true)
        Self.logger.info("Realtime preview session ready")

        let receiver = Task {
            var loggedFirstText = false
            do {
                while true {
                    let data = try await socket.receive()
                    let event = try OpenAIRealtimeEvent.parse(data)
                    await state.apply(event)
                    if !loggedFirstText {
                        let preview = await state.preview()
                        if !preview.isEmpty {
                            loggedFirstText = true
                            Self.logger.info(
                                "Realtime transcript delta arrived with \(preview.count, privacy: .public) characters"
                            )
                        }
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await state.apply(.error(error.localizedDescription))
            }
        }
        defer { receiver.cancel() }

        var reader: OpenAIRealtimeGrowingPCM?
        var speechSeen = false
        var silenceMilliseconds = 0
        var turnMilliseconds = 0

        while true {
            try Task.checkCancellation()
            if reader == nil {
                do {
                    reader = try OpenAIRealtimeGrowingPCM(url: fileURL)
                } catch OpenAIRealtimeError.audioNotReady {
                    try await Task.sleep(for: .milliseconds(50))
                    continue
                }
            }
            guard let chunk = try reader?.next() else {
                guard await control.isFinishRequested() else {
                    try await Task.sleep(for: .milliseconds(50))
                    continue
                }
                if let tail = try reader?.next(includePartial: true) {
                    try await socket.send(OpenAIRealtimeProtocol.append(audio: tail))
                    let tailMilliseconds = max(1, tail.count / 48)
                    turnMilliseconds += tailMilliseconds
                    if OpenAIRealtimeAudioSignal.containsSpeech(tail) {
                        speechSeen = true
                        silenceMilliseconds = 0
                    } else if speechSeen {
                        silenceMilliseconds += tailMilliseconds
                    }
                    continue
                }
                if speechSeen {
                    let completedBeforeCommit = await state.completedCount()
                    try await socket.send(OpenAIRealtimeProtocol.commit())
                    while true {
                        try Task.checkCancellation()
                        if let error = await state.error() {
                            throw OpenAIRealtimeError.protocolEvent(error)
                        }
                        if await state.completedCount() > completedBeforeCommit {
                            await control.markFinished()
                            return
                        }
                        try await Task.sleep(for: .milliseconds(50))
                    }
                }
                await control.markFinished()
                return
            }

            try await socket.send(OpenAIRealtimeProtocol.append(audio: chunk))
            turnMilliseconds += 100
            if OpenAIRealtimeAudioSignal.containsSpeech(chunk) {
                speechSeen = true
                silenceMilliseconds = 0
            } else if speechSeen {
                silenceMilliseconds += 100
            }

            let shouldCommitAtPause = speechSeen && silenceMilliseconds >= 650 && turnMilliseconds >= 1_000
            let shouldCommitAtBoundary = speechSeen && turnMilliseconds >= 2_000
            if shouldCommitAtPause || shouldCommitAtBoundary {
                try await socket.send(OpenAIRealtimeProtocol.commit())
                speechSeen = false
                silenceMilliseconds = 0
                turnMilliseconds = 0
            }
        }
    }

    private static func waitForSessionEvents(
        socket: any OpenAIRealtimeSocket,
        state: OpenAIRealtimePreviewState,
        requireUpdated: Bool = false
    ) async throws {
        while true {
            try Task.checkCancellation()
            let data = try await socket.receive()
            let event = try OpenAIRealtimeEvent.parse(data)
            await state.apply(event)
            switch event {
            case .sessionUpdated where requireUpdated:
                return
            case .sessionCreated where !requireUpdated:
                return
            case .error(let message):
                throw OpenAIRealtimeError.protocolEvent(message)
            default:
                continue
            }
        }
    }
}

enum OpenAIRealtimeAudioSignal {
    static func containsSpeech(_ pcm: Data) -> Bool {
        guard pcm.count >= 2 else { return false }
        var sum = 0.0
        var count = 0
        var index = 0
        while index + 1 < pcm.count {
            let raw = UInt16(pcm[index]) | UInt16(pcm[index + 1]) << 8
            let sample = Double(Int16(bitPattern: raw))
            sum += sample * sample
            count += 1
            index += 2
        }
        guard count > 0 else { return false }
        let rms = sqrt(sum / Double(count)) / 32_768.0
        return rms >= 0.006
    }
}

private actor OpenAIRealtimeControl {
    private var finishRequested = false
    private var finished = false

    func requestFinish() {
        finishRequested = true
    }

    func isFinishRequested() -> Bool {
        finishRequested
    }

    func markFinished() {
        finished = true
    }

    func isFinished() -> Bool {
        finished
    }
}
