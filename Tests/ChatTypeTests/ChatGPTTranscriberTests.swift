import Foundation
import Testing
@testable import ChatType

private final class RequestCapture: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requestURLs: [String] = []
    private(set) var requestBodies: [String] = []
    private(set) var authorizationHeaders: [String] = []

    func append(_ request: URLRequest, body: String, authorizationHeader: String? = nil) {
        lock.lock()
        requestURLs.append(request.url?.absoluteString ?? "")
        requestBodies.append(body)
        authorizationHeaders.append(authorizationHeader ?? "")
        lock.unlock()
    }

    func urls() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return requestURLs
    }

    func bodies() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return requestBodies
    }

    func authorizations() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return authorizationHeaders
    }
}

private final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

private func makeAudioFixture(
    named name: String = UUID().uuidString,
    byteCount: Int? = nil
) throws -> RecordedAudio {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).wav")
    if let byteCount {
        try Data(repeating: 0x2A, count: byteCount).write(to: url)
    } else {
        try Data("fake-audio".utf8).write(to: url)
    }
    return RecordedAudio(fileURL: url, durationMs: 1_000)
}

@Test
func managedAuthSendsAudioAboveLegacyTenMegabyteLimit() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth

    let capture = RequestCapture()
    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        dataLoader: { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            capture.append(request, body: body)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"text":"large audio transcript"}"#.utf8), response)
        }
    )

    let byteCount = 10 * 1024 * 1024 + 1
    let audio = try makeAudioFixture(byteCount: byteCount)
    let result = try await transcriber.transcribe(audio)

    #expect(result.text == "large audio transcript")
    #expect(result.metrics.audioBytes == byteCount)
    #expect(capture.bodies().count == 1)
}

@Test
func managedAuthSendsOfficialChatGPTAccountContextHeaders() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth

    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(accountID: "account-123"),
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        dataLoader: { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer desktop-token")
            #expect(request.value(forHTTPHeaderField: "ChatGPT-Account-ID") == "account-123")
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "ChatType/0.5 (macOS)")
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"text":"account-scoped transcript"}"#.utf8), response)
        }
    )

    let result = try await transcriber.transcribe(makeAudioFixture())
    #expect(result.text == "account-scoped transcript")
}

@Test
func rejectsAudioAboveOfficialTwentyFiveMegabyteLimit() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth

    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        dataLoader: { _ in
            Issue.record("Oversized audio should be rejected before a network request")
            throw URLError(.badServerResponse)
        }
    )

    let audio = try makeAudioFixture(byteCount: 25_000_001)
    var caughtError: Error?
    do {
        _ = try await transcriber.transcribe(audio)
    } catch {
        caughtError = error
    }

    #expect(caughtError?.localizedDescription.contains("25 MB") == true)
}

@Test
func rejectsInterruptedPCMRecordingBeforeNetworkRequest() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("interrupted-\(UUID().uuidString).wav")
    var samples = Data()
    for amplitude: Int16 in [2_000, 1] {
        let seconds = amplitude == 2_000 ? 6 : 114
        let raw = UInt16(bitPattern: amplitude)
        for _ in 0..<(100 * seconds) {
            samples.append(UInt8(raw & 0xFF))
            samples.append(UInt8((raw >> 8) & 0xFF))
        }
    }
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
    appendUInt32(UInt32(36 + samples.count))
    wav.append(Data("WAVEfmt ".utf8))
    appendUInt32(16)
    appendUInt16(1)
    appendUInt16(1)
    appendUInt32(100)
    appendUInt32(200)
    appendUInt16(2)
    appendUInt16(16)
    wav.append(Data("data".utf8))
    appendUInt32(UInt32(samples.count))
    wav.append(samples)
    try wav.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        dataLoader: { _ in
            Issue.record("Interrupted recording must fail before a network request")
            throw URLError(.badServerResponse)
        }
    )

    var caughtError: Error?
    do {
        _ = try await transcriber.transcribe(
            RecordedAudio(fileURL: url, durationMs: 120_000)
        )
    } catch {
        caughtError = error
    }

    #expect(caughtError?.localizedDescription.contains("麦克风输入在约 6 秒后中断") == true)
    #expect(caughtError?.localizedDescription.contains("未发送") == true)
}

@Test
func openAICompatibleRouteIncludesPromptField() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .openAICompatible
    config.openAIAuthTokenEnv = "CHATTYPE_TEST_OPENAI_KEY"
    config.hintTerms = ["budget v2.xlsx", "ChatType"]

    let capture = RequestCapture()
    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        openAICompatibleCredentials: OpenAICompatibleCredentials(
            environment: [config.openAIAuthTokenEnv: "test-key"]
        ),
        dataLoader: { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            capture.append(request, body: body)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"text":"ChatType budget v2.xlsx"}"#.utf8), response)
        }
    )

    let audio = try makeAudioFixture()
    let result = try await transcriber.transcribe(audio)

    #expect(result.metrics.promptIncluded == true)
    #expect(capture.bodies().count == 1)
    #expect(capture.bodies()[0].contains("name=\"prompt\""))
    #expect(capture.bodies()[0].contains("budget v2.xlsx"))
}

@Test
func openAICompatibleRouteUsesAppOwnedKey() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .openAICompatible
    config.hintTerms = ["ChatType"]

    let capture = RequestCapture()
    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        openAICompatibleCredentials: OpenAICompatibleCredentials(
            keyStore: TestOpenAIAPIKeyStore("keychain-key"),
            environment: [:]
        ),
        dataLoader: { request in
            capture.append(
                request,
                body: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "",
                authorizationHeader: request.value(forHTTPHeaderField: "Authorization")
            )
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"text":"ChatType"}"#.utf8), response)
        }
    )

    _ = try await transcriber.transcribe(try makeAudioFixture())

    #expect(capture.authorizations() == ["Bearer keychain-key"])
}

@Test
func openAICompatibleRouteRejectsInvalidEndpointBeforeNetwork() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .openAICompatible
    config.openAITranscriptionURL = "not a URL"

    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        openAICompatibleCredentials: OpenAICompatibleCredentials(
            keyStore: TestOpenAIAPIKeyStore("keychain-key"),
            environment: [:]
        ),
        dataLoader: { _ in
            Issue.record("Invalid endpoint must not make a network request")
            throw URLError(.badURL)
        }
    )

    await #expect(throws: (any Error).self) {
        _ = try await transcriber.transcribe(try makeAudioFixture())
    }
}

@Test
func managedAuthFallsBackWhenPromptFieldIsRejected() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth
    config.hintTerms = ["ChatType"]

    let capture = RequestCapture()
    let capability = BridgePromptCapabilityStore()
    let authManager = FakeChatGPTAuthManager()
    let attempts = AttemptCounter()
    let transcriber = ChatGPTTranscriber(
        authManager: authManager,
        config: config,
        bridgePromptCapability: capability,
        dataLoader: { request in
            let attempt = attempts.next()
            capture.append(request, body: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")

            if attempt == 1 {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 400,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(#"{"message":"prompt unsupported"}"#.utf8), response)
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"text":"ChatType done"}"#.utf8), response)
        }
    )

    let audio = try makeAudioFixture()
    let result = try await transcriber.transcribe(audio)

    #expect(result.text == "ChatType done")
    #expect(result.metrics.promptIncluded == false)
    #expect(capture.bodies().count == 2)
    #expect(capture.bodies()[0].contains("name=\"prompt\""))
    #expect(capture.bodies()[1].contains("name=\"prompt\"") == false)
}

@Test
func managedAuthRefreshesAccessTokenAfterForbidden() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth

    let capture = RequestCapture()
    let authManager = FakeChatGPTAuthManager(
        bestTokens: [.success("stale-token")],
        refreshTokens: [.success("fresh-token")]
    )
    let attempts = AttemptCounter()
    let transcriber = ChatGPTTranscriber(
        authManager: authManager,
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        dataLoader: { request in
            let attempt = attempts.next()
            capture.append(
                request,
                body: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "",
                authorizationHeader: request.value(forHTTPHeaderField: "Authorization")
            )

            if attempt == 1 {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 403,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(#"{"message":"forbidden"}"#.utf8), response)
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"text":"refreshed transcript"}"#.utf8), response)
        }
    )

    let audio = try makeAudioFixture()
    let result = try await transcriber.transcribe(audio)

    #expect(result.text == "refreshed transcript")
    #expect(capture.authorizations() == ["Bearer stale-token", "Bearer fresh-token"])
}

@Test
func managedAuthReportsRetryableErrorAfterThreeCloudflareChallenges() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth
    config.hintTerms = ["ChatType"]
    config.openAIAuthTokenEnv = "CHATTYPE_TEST_MISSING_RECOVERY_KEY"
    unsetenv(config.openAIAuthTokenEnv)

    let capture = RequestCapture()
    let authManager = FakeChatGPTAuthManager()
    let transcriber = ChatGPTTranscriber(
        authManager: authManager,
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        cloudflareChallengeMaxAttempts: 3,
        dataLoader: { request in
            capture.append(
                request,
                body: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "",
                authorizationHeader: request.value(forHTTPHeaderField: "Authorization")
            )

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 403,
                httpVersion: nil,
                headerFields: [
                    "Content-Type": "text/html; charset=UTF-8",
                    "Server": "cloudflare",
                ]
            )!
            return (Data(#"<html><body>Just a moment...</body></html>"#.utf8), response)
        }
    )

    let audio = try makeAudioFixture()
    var caughtError: Error?
    do {
        _ = try await transcriber.transcribe(audio)
    } catch {
        caughtError = error
    }

    #expect(caughtError?.localizedDescription.contains("Cloudflare 403") == true)
    #expect(caughtError?.localizedDescription.contains("这不是 ChatType 会话过期") == true)
    #expect(capture.bodies().count == 3)
    #expect(capture.urls() == [config.chatGPTURL, config.chatGPTURL, config.chatGPTURL])
    #expect(capture.authorizations() == ["Bearer desktop-token", "Bearer desktop-token", "Bearer desktop-token"])
}

@Test
func managedAuthManualRetryPolicyAttemptsCloudflareChallengeOnlyOnce() async throws {
    var config = legacyAccountConfig().transcription
    config.provider = .chatGPTManagedAuth
    config.hintTerms = ["ChatType"]

    let capture = RequestCapture()
    let transcriber = ChatGPTTranscriber(
        authManager: FakeChatGPTAuthManager(),
        config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(),
        cloudflareChallengeMaxAttempts: 1,
        dataLoader: { request in
            capture.append(
                request,
                body: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "",
                authorizationHeader: request.value(forHTTPHeaderField: "Authorization")
            )

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 403,
                httpVersion: nil,
                headerFields: [
                    "Content-Type": "text/html; charset=UTF-8",
                    "Server": "cloudflare",
                ]
            )!
            return (Data(#"<html><body>Just a moment...</body></html>"#.utf8), response)
        }
    )

    let audio = try makeAudioFixture()
    var caughtError: Error?
    do {
        _ = try await transcriber.transcribe(audio)
    } catch {
        caughtError = error
    }

    #expect(caughtError?.localizedDescription.contains("403") == true)
    #expect(capture.urls() == [config.chatGPTURL])
    #expect(capture.authorizations() == ["Bearer desktop-token"])
}

@Test func managedAuthCancellationDoesNotRepeatUploadWithoutPrompt() async throws {
    let count = AttemptCounter()
    let transcriber = ChatGPTTranscriber(authManager: FakeChatGPTAuthManager(), config: legacyAccountConfig().transcription,
        bridgePromptCapability: BridgePromptCapabilityStore(), dataLoader: { _ in
            _ = count.next()
            throw CancellationError()
        })
    let audio = try makeAudioFixture()
    defer { try? FileManager.default.removeItem(at: audio.fileURL) }
    do {
        _ = try await transcriber.transcribe(audio)
        Issue.record("Cancellation ignored")
    } catch is CancellationError { }
    #expect(count.next() == 2)
}

@Test func localPreviewSelectsRelatedNameBeforeASRPromptBudget() async throws {
    var config = legacyAccountConfig().transcription
    config.hintTerms = ["pstack"]
    config.terminology.entries = (0..<200).map { TerminologyEntry(canonical: "AUnrelatedTerm\($0)", aliases: []) }
        + [TerminologyEntry(canonical: "陶星澜", aliases: [], source: "macos-contacts")]
    var audio = try makeAudioFixture()
    defer { try? FileManager.default.removeItem(at: audio.fileURL) }
    audio.previewText = "请联系陶新蓝处理这次验收"
    let capture = RequestCapture()
    let transcriber = ChatGPTTranscriber(authManager: FakeChatGPTAuthManager(), config: config,
        bridgePromptCapability: BridgePromptCapabilityStore(), dataLoader: { request in
            capture.append(request, body: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
            return (Data(#"{"text":"请联系陶星澜处理验收。"}"#.utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
    let result = try await transcriber.transcribe(audio)
    #expect(result.metrics.promptIncluded)
    #expect(capture.bodies().first?.contains("陶星澜") == true)
    #expect(capture.bodies().first?.contains(audio.previewText) == false)
}
