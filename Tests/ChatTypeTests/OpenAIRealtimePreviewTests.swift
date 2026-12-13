import Foundation
import Testing
@testable import ChatType

@Test
func openAIRealtimeSessionUsesOfficialProtocol() throws {
    var config = TranscriptionConfig()
    config.hintTerms = ["ChatType", "普适计算", "<invalid>", "line\nbreak"]
    let data = try OpenAIRealtimeProtocol.sessionUpdate(config: config)
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let session = try #require(root["session"] as? [String: Any])
    let audio = try #require(session["audio"] as? [String: Any])
    let input = try #require(audio["input"] as? [String: Any])
    let format = try #require(input["format"] as? [String: Any])
    let transcription = try #require(input["transcription"] as? [String: Any])

    #expect(root["type"] as? String == "session.update")
    #expect(session["type"] as? String == "transcription")
    #expect(format["type"] as? String == "audio/pcm")
    #expect(format["rate"] as? Int == 24_000)
    #expect(transcription["model"] as? String == "gpt-live-transcribe")
    #expect(transcription["delay"] as? String == "low")
    #expect(transcription["keywords"] as? [String] == ["ChatType", "普适计算"])
    #expect(input["turn_detection"] is NSNull)
}

@Test
func openAIRealtimeEventsDecodeDeltasAndCompletion() throws {
    let delta = try OpenAIRealtimeEvent.parse(Data(
        #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_1","delta":"你好"}"#.utf8
    ))
    #expect(delta == .delta(itemID: "item_1", text: "你好"))

    let completed = try OpenAIRealtimeEvent.parse(Data(
        #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"item_1","transcript":"你好。"}"#.utf8
    ))
    #expect(completed == .completed(itemID: "item_1", transcript: "你好。"))

    let committed = try OpenAIRealtimeEvent.parse(Data(
        #"{"type":"input_audio_buffer.committed","item_id":"item_2","previous_item_id":"item_1"}"#.utf8
    ))
    #expect(committed == .committed(itemID: "item_2", previousItemID: "item_1"))

    let sessionUpdated = try OpenAIRealtimeEvent.parse(Data(#"{"type":"session.updated"}"#.utf8))
    #expect(sessionUpdated == .sessionUpdated)
}

@Test
func openAIRealtimePreviewStateCombinesLiveSegments() async throws {
    let state = OpenAIRealtimePreviewState()
    await state.apply(.delta(itemID: "item_1", text: "你"))
    await state.apply(.delta(itemID: "item_1", text: "好"))
    #expect(await state.preview() == "你好")

    await state.apply(.delta(itemID: "item_2", text: "世"))
    await state.apply(.delta(itemID: "item_2", text: "界"))
    #expect(await state.preview() == "你好\n世界")

    await state.apply(.completed(itemID: "item_1", transcript: "你好。"))
    #expect(await state.preview() == "你好。\n世界")
}

@Test
func openAIRealtimePreviewKeepsCommitOrderWhenCompletionsArriveOutOfOrder() async throws {
    let state = OpenAIRealtimePreviewState()
    await state.apply(.committed(itemID: "first", previousItemID: nil))
    await state.apply(.committed(itemID: "second", previousItemID: "first"))
    await state.apply(.completed(itemID: "second", transcript: "第二段"))
    await state.apply(.completed(itemID: "first", transcript: "第一段"))
    #expect(await state.preview() == "第一段\n第二段")
}

@Test
func openAIRealtimeGrowingPCMIgnoresProvisionalDataLength() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }

    var wav = Data("RIFF".utf8)
    func appendUInt16(_ value: UInt16) {
        wav.append(UInt8(value & 0xFF))
        wav.append(UInt8((value >> 8) & 0xFF))
    }
    func appendUInt32(_ value: UInt32) {
        wav.append(UInt8(value & 0xFF))
        wav.append(UInt8((value >> 8) & 0xFF))
        wav.append(UInt8((value >> 16) & 0xFF))
        wav.append(UInt8((value >> 24) & 0xFF))
    }
    appendUInt32(0)
    wav.append(Data("WAVEfmt ".utf8))
    appendUInt32(16)
    appendUInt16(1)
    appendUInt16(1)
    appendUInt32(24_000)
    appendUInt32(48_000)
    appendUInt16(2)
    appendUInt16(16)
    wav.append(Data("data".utf8))
    appendUInt32(0)
    wav.append(Data(repeating: 0, count: 9_600))
    try wav.write(to: url)

    let reader = try OpenAIRealtimeGrowingPCM(url: url)
    #expect(try reader.next()?.count == 4_800)
    #expect(try reader.next()?.count == 4_800)
    #expect(try reader.next() == nil)
}

@Test
func openAIRealtimeGrowingPCMDrainsFinalPartialChunk() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGrowingWAV(seconds: 1.45, sampleValue: 1_000).write(to: url)

    let reader = try OpenAIRealtimeGrowingPCM(url: url)
    var fullBytes = 0
    while let chunk = try reader.next() {
        fullBytes += chunk.count
    }
    #expect(fullBytes == 67_200)
    #expect(try reader.next(includePartial: true)?.count == 2_400)
    #expect(try reader.next(includePartial: true) == nil)
}

@Test
func openAIRealtimeAudioSignalDistinguishesSpeechFromSilence() {
    let silence = Data(repeating: 0, count: 4_800)
    var speech = Data()
    for _ in 0..<2_400 {
        speech.append(contentsOf: [0xE8, 0x03])
    }
    #expect(!OpenAIRealtimeAudioSignal.containsSpeech(silence))
    #expect(OpenAIRealtimeAudioSignal.containsSpeech(speech))
}

@Test
func realtimeEvaluationOptionsRequireAbsoluteAudioAndExplicitTimeout() throws {
    let options = try OpenAIRealtimeEvaluationCLI.Options.parse([
        "--audio", "/tmp/recording.wav", "--timeout-seconds", "45",
    ])
    #expect(options.audioURL.path == "/tmp/recording.wav")
    #expect(options.timeoutSeconds == 45)

    #expect(throws: (any Error).self) {
        try OpenAIRealtimeEvaluationCLI.Options.parse(["--audio", "relative.wav"])
    }
    #expect(throws: (any Error).self) {
        try OpenAIRealtimeEvaluationCLI.Options.parse([
            "--audio", "/tmp/recording.wav", "--timeout-seconds", "0",
        ])
    }
}

@Test @MainActor
func openAIRealtimePreviewStreamsAndPublishesTranscript() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGrowingWAV(seconds: 4.2, sampleValue: 1_000).write(to: url)

    let socket = FakeOpenAIRealtimeSocket()
    let keyStore = TestOpenAIAPIKeyStore("synthetic-key")
    let config = TranscriptionConfig()
    let preview = OpenAIRealtimePreview(
        fileURL: url,
        credentials: OpenAICompatibleCredentials(keyStore: keyStore, environment: [:]),
        config: config,
        socketFactory: { _ in socket }
    )

    await waitUntil(timeout: 10) {
        let sent = await socket.sentTypesSnapshot()
        let text = await preview.state.preview()
        return text == "你好"
            && sent.filter { $0 == "input_audio_buffer.append" }.count >= 40
            && sent.filter { $0 == "input_audio_buffer.commit" }.count >= 2
    }
    let text = await preview.state.preview()
    let sentTypes = await socket.sentTypesSnapshot()
    preview.cancel()

    #expect(text == "你好")
    #expect(sentTypes.contains("session.update"))
    #expect(sentTypes.filter { $0 == "input_audio_buffer.append" }.count >= 40)
    #expect(sentTypes.filter { $0 == "input_audio_buffer.commit" }.count >= 2)
}

@Test @MainActor
func openAIRealtimePreviewFinishDrainsTrailingAudio() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGrowingWAV(seconds: 1.4, sampleValue: 1_000).write(to: url)

    let socket = FakeOpenAIRealtimeSocket()
    let preview = OpenAIRealtimePreview(
        fileURL: url,
        credentials: OpenAICompatibleCredentials(
            keyStore: TestOpenAIAPIKeyStore("synthetic-key"),
            environment: [:]
        ),
        config: TranscriptionConfig(),
        socketFactory: { _ in socket }
    )

    await waitUntil(timeout: 10) {
        await socket.sentTypesSnapshot()
            .filter { $0 == "input_audio_buffer.append" }.count >= 14
    }
    await preview.requestFinish()
    await waitUntil(timeout: 10) { await preview.isFinished() }

    let sentTypes = await socket.sentTypesSnapshot()
    #expect(sentTypes.contains("input_audio_buffer.commit"))
    #expect(await preview.state.completedCount() == 1)
    #expect(await preview.state.preview() == "你好")
    preview.cancel()
}

private actor FakeOpenAIRealtimeSocket: OpenAIRealtimeSocket {
    private var queue = [Data(#"{"type":"session.created"}"#.utf8)]
    private var sentTypes: [String] = []

    func send(_ data: Data) async throws {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let type = object?["type"] as? String ?? "unknown"
        sentTypes.append(type)
        switch type {
        case "session.update":
            queue.append(Data(#"{"type":"session.updated"}"#.utf8))
        case "input_audio_buffer.append":
            let appendCount = sentTypes.filter { $0 == "input_audio_buffer.append" }.count
            if appendCount == 2 {
                queue.append(Data(
                    #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_1","delta":"你"}"#.utf8
                ))
            } else if appendCount == 4 {
                queue.append(Data(
                    #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_1","delta":"好"}"#.utf8
                ))
            }
        case "input_audio_buffer.commit":
            queue.append(Data(
                #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"item_1","transcript":"你好"}"#.utf8
            ))
        default:
            break
        }
    }

    func receive() async throws -> Data {
        while true {
            if !queue.isEmpty {
                return queue.removeFirst()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    nonisolated func close() {}

    func sentTypesSnapshot() -> [String] {
        sentTypes
    }
}

private func makeGrowingWAV(seconds: Double, sampleValue: Int16) -> Data {
    let frameCount = Int(24_000 * seconds)
    var data = Data("RIFF".utf8)
    func appendUInt16(_ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }
    func appendUInt32(_ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
    appendUInt32(0)
    data.append(Data("WAVEfmt ".utf8))
    appendUInt32(16)
    appendUInt16(1)
    appendUInt16(1)
    appendUInt32(24_000)
    appendUInt32(48_000)
    appendUInt16(2)
    appendUInt16(16)
    data.append(Data("data".utf8))
    appendUInt32(0)
    let raw = UInt16(bitPattern: sampleValue)
    for _ in 0..<frameCount {
        appendUInt16(raw)
    }
    return data
}

@MainActor
private func waitUntil(
    timeout: TimeInterval,
    condition: @escaping @MainActor () async -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}
