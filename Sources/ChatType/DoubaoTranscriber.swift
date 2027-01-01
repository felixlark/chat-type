import Foundation

struct DoubaoTranscriptionFailure: LocalizedError, Sendable {
    let partialText: String
    let detail: String
    var requestID: String? = nil
    var underlyingError: (any Error)? = nil
    var sessions: [DoubaoSessionAttempt]? = nil
    var errorDescription: String? {
        (partialText.isEmpty ? "豆包识别未完成，原声保留。" : "豆包识别未完成，已取得的部分文字保留。") + detail
    }
}

protocol DoubaoSocket: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    func close()
    func abort()
}

extension DoubaoSocket {
    func abort() { close() }
}

/// URLSession's HTTP timeout does not give us a completion deadline for an
/// upgraded socket. Reuse the session's request idle interval for outstanding
/// network work only. No total recording limit and no replay on expiry.
private actor DoubaoNetworkProgress {
    private(set) var phase = "configuration"
    private var last = ContinuousClock.now
    private(set) var expired = false
    private var idle = false
    private(set) var sentAudioFrames = 0
    private(set) var silencePaddingFrames = 0
    private(set) var sessionStartedMs: Int?

    func sessionStarted(at elapsedMs: Int) { sessionStartedMs = elapsedMs }
    func frameSent(padding: Bool = false) {
        sentAudioFrames += 1
        if padding { silencePaddingFrames += 1 }
    }

    func advance(_ next: String) {
        guard !expired else { return }
        phase = next
        idle = next == "waitingForPCM"
        last = .now
    }

    func advancedFinalSegment() {
        if phase == "SessionFinished", !expired { last = .now }
    }

    func monitor(_ socket: any DoubaoSocket, interval: Duration) async {
        guard interval > .zero else { return }
        while !Task.isCancelled {
            let deadline = last.advanced(by: interval)
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            if idle { last = .now; continue }
            if last.advanced(by: interval) <= .now {
                expired = true
                socket.abort()
                return
            }
        }
    }
}

final class DoubaoURLSocket: DoubaoSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    init(deviceID: String) {
        var request = URLRequest(url: URL(string: "wss://frontier-audio-ime-ws.doubao.com/ocean/api/v1/ws?aid=685343&device_id=\(deviceID)")!)
        request.setValue("v2", forHTTPHeaderField: "proto-version")
        request.setValue("true", forHTTPHeaderField: "x-custom-keepalive")
        request.setValue("ChatType/macOS", forHTTPHeaderField: "User-Agent")
        task = DoubaoHTTP.session.webSocketTask(with: request)
        task.resume()
    }
    func send(_ data: Data) async throws { try await task.send(.data(data)) }
    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            switch try await task.receive() {
            case .data(let data): return data
            case .string(let text): return Data(text.utf8)
            @unknown default: throw DoubaoError.malformedMessage
            }
        } onCancel: { self.close() }
    }
    func close() { task.cancel(with: .goingAway, reason: nil) }
    func abort() { task.cancel() }
}

/// Evaluation only. Serialize the last caption and the PCM boundary on one
/// clock, even if the producer seals the WAV before the live worker catches up.
final class DoubaoPreviewBoundary: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var latest: String?
    func update(_ preview: String) -> UInt64 {
        lock.withLock {
            if !stopped { latest = preview }
            return DispatchTime.now().uptimeNanoseconds
        }
    }
    func stop() -> (UInt64, String?) {
        lock.withLock {
            stopped = true
            defer { latest = nil }
            return (DispatchTime.now().uptimeNanoseconds, latest)
        }
    }
}

actor DoubaoLiveState {
    // Opt in only from streaming-evaluate. Do not retain old captions or record
    // metrics for normal dictation. Counts include case, spacing and punctuation.
    struct PreviewChange: Sendable {
        let tick: UInt64
        let length: Int
        let replacedSuffix: Int
    }
    private(set) var previewChanges: [PreviewChange]?

    private let boundary: DoubaoPreviewBoundary?
    init(boundary: DoubaoPreviewBoundary? = nil) {
        self.boundary = boundary
        previewChanges = boundary == nil ? nil : []
    }

    private(set) var finished: RecordedAudio?
    private(set) var finishedAtNs: UInt64?
    private(set) var preview = ""
    private(set) var firstTextAtNs: UInt64?
    private(set) var finishRequested = false
    private var receiverFailure: (any Error)?
    func finish(_ audio: RecordedAudio) {
        finishedAtNs = DispatchTime.now().uptimeNanoseconds
        finished = audio
    }
    func update(_ text: String) {
        if let boundary, text != preview {
            let tick = boundary.update(text)
            if firstTextAtNs == nil, !text.isEmpty { firstTextAtNs = tick }
            let shared = zip(preview, text).prefix(while: { $0.0 == $0.1 }).count
            previewChanges?.append(.init(tick: tick, length: text.count,
                                         replacedSuffix: preview.count - shared))
        } else if firstTextAtNs == nil, !text.isEmpty {
            firstTextAtNs = DispatchTime.now().uptimeNanoseconds
        }
        preview = text
    }
    private(set) var connectionFailed = false
    func failed() { connectionFailed = true }
    func requestFinish() { finishRequested = true }
    func receiverFailed(_ error: any Error) { receiverFailure = error }
    func checkReceiver() throws { if let receiverFailure { throw receiverFailure } }
}

@MainActor
final class DoubaoLiveRecognition {
    let state: DoubaoLiveState
    private let task: Task<TranscriptionResult, Error>
    init(url: URL, boundary: DoubaoPreviewBoundary? = nil,
         sessionAudit: (@Sendable ([DoubaoSessionAttempt]) throws -> Void)? = nil) {
        let state = DoubaoLiveState(boundary: boundary)
        self.state = state
        task = Task.detached {
            do {
                return try await DoubaoSessionAudit.$observer.withValue(sessionAudit) {
                    try await DoubaoTranscriber().run(url: url, durationMs: 0, live: state)
                }
            }
            catch { await state.failed(); throw error }
        }
    }
    func finish(_ audio: RecordedAudio) -> Task<TranscriptionResult, Error> {
        let state = state; let task = task
        return Task {
            await state.finish(audio)
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
    }
    func cancel() { task.cancel() }
}

struct DoubaoTranscriber: Transcriber {
    typealias KeyProvider = @Sendable () async throws -> String
    typealias SocketFactory = @Sendable (String) -> any DoubaoSocket
    var keyProvider: KeyProvider = { try await DoubaoCredentials.shared.key() }
    var socketFactory: SocketFactory = { DoubaoURLSocket(deviceID: $0) }
    // Existing product budget: initial automatic work has three attempts;
    // explicit manual Retry passes one through SelectedRouteTranscriber.
    var maximumSessionAttempts = 3
    var networkIdleInterval: Duration = .seconds(DoubaoHTTP.session.configuration.timeoutIntervalForRequest)

    func transcribe(_ audio: RecordedAudio) async throws -> TranscriptionResult {
        if let live = audio.cloudTranscript {
            return try await withTaskCancellationHandler { try await live.value } onCancel: { live.cancel() }
        }
        let data = try Data(contentsOf: audio.fileURL)
        switch PCMRecordingIntegrityAnalyzer().analyze(wavData: data) {
        case .noUsableSignal: throw TranscriptionError.noUsableAudioSignal
        case .interruptedInput(let captured, let tail):
            if !audio.isPartialReplay {
                throw TranscriptionError.interruptedAudioInput(capturedSignalSeconds: captured, silentTailSeconds: tail)
            }
        case nil: break
        }
        return try await run(url: audio.fileURL, durationMs: audio.durationMs)
    }

    func run(url: URL, durationMs: Int, live: DoubaoLiveState? = nil) async throws -> TranscriptionResult {
        let started = DispatchTime.now().uptimeNanoseconds
        var sessions: [DoubaoSessionAttempt] = []
        for ordinal in 0..<max(1, maximumSessionAttempts) {
            try Task.checkCancellation()
            let id = UUID().uuidString.lowercased()
            sessions.append(.init(requestID: id, outcome: "started"))
            try DoubaoSessionAudit.observer?(sessions)
            let progress = DoubaoNetworkProgress()
            let sessionStart = DispatchTime.now().uptimeNanoseconds
            do {
                let result = try await runSession(url: url, durationMs: durationMs, live: live, requestID: id, network: progress)
                sessions[ordinal].phase = "SessionFinished"
                sessions[ordinal].elapsedMs = elapsed(sessionStart)
                sessions[ordinal].sentAudioFrames = await progress.sentAudioFrames
                sessions[ordinal].silencePaddingFrames = await progress.silencePaddingFrames
                sessions[ordinal].sessionStartedMs = await progress.sessionStartedMs
                sessions[ordinal].outcome = "success"
                try DoubaoSessionAudit.observer?(sessions)
                let m = result.metrics
                return TranscriptionResult(text: result.text, metrics: TranscriptionMetrics(provider: m.provider,
                    audioDurationMs: m.audioDurationMs, audioBytes: m.audioBytes, authMs: m.authMs,
                    transcribeMs: elapsed(started) - m.authMs, promptIncluded: m.promptIncluded,
                    uploadedBytes: m.uploadedBytes, uploadFormat: m.uploadFormat,
                    protocolRequestID: id, protocolSessions: sessions,
                    liveFinishToLastSendMs: m.liveFinishToLastSendMs, sessionFinishWaitMs: m.sessionFinishWaitMs))
            } catch {
                sessions[ordinal].phase = await progress.phase
                sessions[ordinal].elapsedMs = elapsed(sessionStart)
                sessions[ordinal].sentAudioFrames = await progress.sentAudioFrames
                sessions[ordinal].silencePaddingFrames = await progress.silencePaddingFrames
                sessions[ordinal].sessionStartedMs = await progress.sessionStartedMs
                let failure = error as? DoubaoTranscriptionFailure
                let received = failure?.underlyingError ?? error
                sessions[ordinal].outcome = Task.isCancelled ? "cancelled" : "failed"
                if let e = received as? DoubaoError {
                    switch e {
                    case .serviceDiscoveryFailure:
                        sessions[ordinal].code = 50_700_000
                        sessions[ordinal].reason = "service discovery failure"
                    case .stalled: sessions[ordinal].reason = "network idle timeout"
                    case .rejected(let code): sessions[ordinal].code = code
                    default: break
                    }
                }
                // Preserve a concurrent server code, but once the deadline fired
                // only user cancellation can supersede timeout. Never replay it.
                let underlying: any Error
                if await progress.expired {
                    sessions[ordinal].reason = "network idle timeout"
                    underlying = DoubaoError.stalled(await progress.phase)
                } else {
                    underlying = received
                }
                try DoubaoSessionAudit.observer?(sessions)
                try Task.checkCancellation()
                // Never reconnect after any recognition text. Each new session
                // reopens the same durable WAV at zero, with fresh receive state.
                if underlying as? DoubaoError == .serviceDiscoveryFailure,
                   failure?.partialText.isEmpty == true, ordinal + 1 < maximumSessionAttempts { continue }
                throw DoubaoTranscriptionFailure(partialText: failure?.partialText ?? "",
                    detail: underlying.localizedDescription, requestID: id, underlyingError: underlying, sessions: sessions)
            }
        }
        throw DoubaoError.incomplete("识别")
    }

    private func runSession(url: URL, durationMs: Int, live: DoubaoLiveState?, requestID: String,
                            network: DoubaoNetworkProgress) async throws -> TranscriptionResult {
        let start = DispatchTime.now().uptimeNanoseconds
        let token = try await keyProvider()
        let authMs = elapsed(start)
        try Task.checkCancellation()
        let did = String(UInt64.random(in: 10_000_000_000_000_000..<99_999_999_999_999_999))
        let socket = socketFactory(did)
        defer { socket.close() }
        await network.advance("StartTask")
        let monitor = Task { await network.monitor(socket, interval: networkIdleInterval) }
        defer { monitor.cancel() }
        let progress = DoubaoLiveState()
        do { return try await withTaskCancellationHandler {
            let id = requestID
            func send(_ method: String, payload: Data? = nil, audio: Data? = nil, frame: UInt64? = nil) async throws {
                try Task.checkCancellation()
                try await socket.send(DoubaoProtobuf.request(token: token, method: method, id: id,
                    payload: payload, audio: audio, frame: frame))
            }
            func awaitReply(_ expected: String) async throws {
                while true {
                    try Task.checkCancellation()
                    let reply = try DoubaoReply(await socket.receive())
                    if reply.kind == expected { return }
                    if reply.kind == "SessionFinished" { throw DoubaoError.incomplete("识别初始化") }
                }
            }
            try await send("StartTask")
            await network.advance("TaskStarted")
            try await awaitReply("TaskStarted")
            await network.advance("StartSession")
            let payload: [String: Any] = [
                "audio_info": ["channel": 1, "format": "speech_opus", "sample_rate": 16000],
                "enable_punctuation": true, "enable_speech_rejection": false,
                "extra": ["app_name": "ChatType", "did": did, "cell_compress_rate": 4,
                    "enable_asr_threepass": true, "enable_asr_twopass": true, "input_mode": "shortcut_single"]
            ]
            try await send("StartSession", payload: JSONSerialization.data(withJSONObject: payload))
            await network.advance("SessionStarted")
            try await awaitReply("SessionStarted")
            await network.sessionStarted(at: elapsed(start))
            await network.advance("waitingForPCM")
            let receiveTask = Task {
                var transcript = DoubaoTranscript()
                do {
                    while true {
                        try Task.checkCancellation()
                        let reply = try DoubaoReply(await socket.receive())
                        if let result = reply.result {
                            let confirmed = transcript.finalSegmentCount
                            // A VAD can arrive while one 20 ms send is in flight.
                            // After requesting FinishSession the count is exact.
                            let inFlight = await progress.finishRequested ? 0 : 1
                            let frames = await network.sentAudioFrames + inFlight
                            try transcript.consume(result, audioFrameCount: frames)
                            if transcript.finalSegmentCount > confirmed { await network.advancedFinalSegment() }
                            await progress.update(transcript.text)
                            if let live { await live.update(transcript.text) }
                        }
                        if reply.kind == "SessionFinished" {
                            guard await progress.finishRequested else { throw DoubaoError.incomplete("识别（服务提前结束）") }
                            guard transcript.complete else { throw DoubaoError.incomplete("识别") }
                            return transcript.finalText
                        }
                    }
                } catch {
                    await progress.receiverFailed(error)
                    socket.abort(); throw error
                }
            }
            defer { receiveTask.cancel() }
            do {
            let encoder = try DoubaoOpusEncoder()
            let fileReader = live == nil ? try DoubaoFilePCM(url: url) : nil
            var growingReader: DoubaoGrowingPCM?
            var sentFrames = 0
            var uploaded = 0
            var pending: Data?
            var boundary = DoubaoPauseBoundary()
            let silence = Data(count: 640)
            while true {
                try Task.checkCancellation()
                try await progress.checkReceiver()
                let final = live == nil ? true : await live?.finished != nil
                if live != nil, growingReader == nil {
                    do { growingReader = try DoubaoGrowingPCM(url: url) }
                    catch DoubaoError.audioNotReady where !final {
                        try await Task.sleep(for: .milliseconds(50)); continue
                    }
                }
                let next = try fileReader?.next() ?? growingReader?.next(final: final)
                if let next {
                    // Send the held frame, then any gap before the next one.
                    // The last real frame stays pending for the terminal flag.
                    let padding = boundary.paddingBefore(next)
                    if let pending {
                        for frame in 0...padding {
                            let opus = try encoder.encode(frame == 0 ? pending : silence)
                            let metadata = try JSONSerialization.data(withJSONObject: ["extra": [:], "timestamp_ms": sentFrames * 20] as [String: Any])
                            // Capture already supplies the media clock. Await the
                            // socket's backpressure, but drain available frames so
                            // handshake/recording-journal latency can be caught up.
                            await network.advance("TaskRequest")
                            try await send("TaskRequest", payload: metadata, audio: opus, frame: sentFrames == 0 ? 1 : 3)
                            await network.frameSent(padding: frame != 0)
                            uploaded += opus.count; sentFrames += 1
                        }
                    }
                    pending = next
                } else if final { break }
                else {
                    await network.advance("waitingForPCM")
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            guard let pending else { throw TranscriptionError.invalidAudio }
            let opus = try encoder.encode(pending)
            let metadata = try JSONSerialization.data(withJSONObject: ["extra": [:], "timestamp_ms": sentFrames * 20] as [String: Any])
            await network.advance("lastAudio")
            try await send("TaskRequest", payload: metadata, audio: opus, frame: sentFrames == 0 ? 1 : 9)
            let lastSendCompleted = DispatchTime.now().uptimeNanoseconds
            await network.frameSent()
            await network.advance("waitingForPCM")
            let liveFinished = await live?.finishedAtNs
            uploaded += opus.count
            if live != nil {
                switch PCMRecordingIntegrityAnalyzer().analyze(wavData: try Data(contentsOf: url)) {
                case .noUsableSignal: throw TranscriptionError.noUsableAudioSignal
                case .interruptedInput(let captured, let tail):
                    throw TranscriptionError.interruptedAudioInput(capturedSignalSeconds: captured, silentTailSeconds: tail)
                case nil: break
                }
            }
            await progress.requestFinish()
            let finishStarted = DispatchTime.now().uptimeNanoseconds
            await network.advance("FinishSession")
            try await send("FinishSession")
            await network.advance("SessionFinished")
            let text = try await receiveTask.value
            monitor.cancel()
            if await network.expired { throw DoubaoError.stalled(await network.phase) }
            let finishWaitMs = elapsed(finishStarted)
            try Task.checkCancellation()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TranscriptionError.invalidResponse }
            let duration = await live?.finished?.durationMs ?? durationMs
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return TranscriptionResult(text: text, metrics: TranscriptionMetrics(provider: .doubaoIME,
                audioDurationMs: duration, audioBytes: size, authMs: authMs, transcribeMs: elapsed(start) - authMs,
                promptIncluded: false, uploadedBytes: uploaded, uploadFormat: "opus/16000/mono", protocolRequestID: id,
                liveFinishToLastSendMs: liveFinished.map { Int(max(0, Double(lastSendCompleted) - Double($0)) / 1_000_000) },
                sessionFinishWaitMs: finishWaitMs))
            } catch {
                let sendingError = error
                socket.abort()
                receiveTask.cancel()
                // A receiver-side protocol rejection closes the transport and
                // wakes send() with URLError.cancelled. Preserve the actual
                // rejection instead of misclassifying it as user cancellation.
                do { _ = try await receiveTask.value }
                catch {
                    if let url = error as? URLError, url.code == .cancelled { }
                    else if error is CancellationError { }
                    else { throw error }
                }
                throw sendingError
            }
        } onCancel: { socket.abort() }
        } catch {
            try Task.checkCancellation()
            monitor.cancel()
            let partial = await progress.preview
            throw DoubaoTranscriptionFailure(partialText: partial, detail: error.localizedDescription,
                requestID: requestID, underlyingError: error)
        }
    }

    private func elapsed(_ start: UInt64) -> Int { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
}
