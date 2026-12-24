import Foundation
import Testing
@testable import ChatType

@Test
func latencyRecorderAppendsJsonlSamples() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let recorder = LatencyRecorder(directoryURL: root)

    try recorder.record(
        .init(
            timestamp: Date(timeIntervalSince1970: 1_234),
            audioDurationMs: 3_000,
            audioBytes: 42_000,
            provider: "chatGPTManagedAuth",
            textPolishProvider: "chatGPTAuth",
            authMs: 120,
            transcribeMs: 850,
            normalizationMs: 2,
            polishMs: 300,
            textPolishAttempted: true,
            estimatedPolishInputTokens: 1_200,
            estimatedPolishOutputTokens: 400,
            injectMs: 40,
            totalProcessingMs: 1_012,
            resultStatus: "pasted",
            errorCategory: nil,
            uploadedAudioBytes: 7_000,
            uploadEncodingMs: 15,
            uploadAudioFormat: "voice.m4a"
        )
    )

    let contents = try String(contentsOf: root.appendingPathComponent("latency.jsonl"), encoding: .utf8)
    #expect(contents.contains("\"uploadedAudioBytes\":7000"))
    #expect(contents.contains("\"uploadAudioFormat\":\"voice.m4a\""))
    #expect(contents.contains("\"provider\":\"chatGPTManagedAuth\""))
    #expect(contents.contains("\"textPolishProvider\":\"chatGPTAuth\""))
    #expect(contents.contains("\"textPolishAttempted\":true"))
    #expect(contents.contains("\"transcribeMs\":850"))
    #expect(contents.contains("\"estimatedPolishInputTokens\":1200"))
    var legacy = try #require(JSONSerialization.jsonObject(with: Data(contents.utf8)) as? [String: Any])
    for field in ["uploadedAudioBytes", "uploadEncodingMs", "uploadAudioFormat"] { legacy.removeValue(forKey: field) }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(LatencySample.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(decoded.uploadedAudioBytes == nil)
    #expect(decoded.audioBytes == 42_000)
}

@Test func processingTimingSeparatesPolishCallsHTTPRetriesAndUnknownFields() async throws {
    let trace = ProcessingTiming()
    let first = trace.beginPolishCall()
    let http1 = trace.beginHTTP(call: first)
    trace.headers(call: first, attempt: http1, status: 401)
    trace.finished(call: first, attempt: http1, status: 401, outcome: "response")
    let http2 = trace.beginHTTP(call: first)
    await ProcessingTrace.$current.withValue(trace) {
        await ProcessingTrace.$polishCall.withValue(first) {
            await ProcessingTrace.$httpAttempt.withValue(http2) {
                ProcessingTrace.observeStreamLine(#"data: {"type":"response.reasoning_summary_text.delta","delta":"reasoning"}"#)
                #expect(trace.snapshot().polishCalls[0].httpAttempts[1].firstContentDeltaMs == nil)
                ProcessingTrace.observeStreamLine(#"data: {"type":"response.output_text.delta","delta":"synthetic"}"#)
                ProcessingTrace.observeStreamLine(#"data: {"type":"response.completed","response":{"usage":{"input_tokens":50,"output_tokens":0,"input_tokens_details":{"cached_tokens":0}}}}"#)
            }
        }
    }
    trace.finished(call: first, attempt: http2, status: 200, outcome: "response")
    let second = trace.beginPolishCall()
    let next = trace.beginHTTP(call: second)
    trace.finished(call: second, attempt: next, status: nil, outcome: "error")
    let result = trace.snapshot(ready: true)
    #expect(result.polishCalls.map(\.ordinal) == [1, 2])
    #expect(result.polishCalls[0].httpAttempts.map(\.ordinal) == [1, 2])
    #expect(result.polishCalls[0].httpAttempts[1].firstContentDeltaMs != nil)
    #expect(result.polishCalls[0].httpAttempts[1].outputTokens == 0)
    #expect(result.polishCalls[0].httpAttempts[1].cachedInputTokens == 0)
    #expect(result.polishCalls[1].httpAttempts[0].headersMs == nil)
    #expect(result.polishCalls[1].httpAttempts[0].outputTokens == nil)
    #expect(result.polishUsage.httpAttempts == 3)
    #expect(result.polishUsage.successfulHTTPAttempts == 1)
    #expect(result.polishUsage.failedHTTPAttempts == 2)
    #expect(result.polishUsage.httpTransportRetries == 1)
    #expect(result.polishUsage.attemptsWithUsage == 1)
    #expect(result.polishUsage.attemptsWithPartialUsage == 0)
    #expect(result.polishUsage.attemptsMissingUsage == 2)
    #expect(result.polishUsage.usageComplete == false)
    #expect(result.polishUsage.inputTokens == 50)
    #expect(result.polishUsage.outputTokens == 0)
    #expect(result.pipelineReadyMs != nil)
    let json = try JSONEncoder().encode(result)
    #expect(!String(decoding: json, as: UTF8.self).contains("synthetic"))
    #expect(try JSONDecoder().decode(ProcessingTimingSnapshot.self, from: json) == result)
}

@Test func processingTimingSumsRealUsageAcrossAllAttemptsAndMarksMissingReports() throws {
    let trace = ProcessingTiming()
    let first = trace.beginPolishCall()
    for usage in [
        ["input_tokens": 120, "output_tokens": 30, "input_tokens_details": ["cached_tokens": 40], "output_tokens_details": ["reasoning_tokens": 5]],
        ["input_tokens": 130, "output_tokens": 20, "input_tokens_details": ["cached_tokens": 50], "output_tokens_details": ["reasoning_tokens": 7]]
    ] {
        let attempt = trace.beginHTTP(call: first)
        trace.completed(call: first, attempt: attempt, usage: usage)
        trace.finished(call: first, attempt: attempt, status: 200, outcome: "response")
    }
    let second = trace.beginPolishCall()
    let missing = trace.beginHTTP(call: second)
    trace.finished(call: second, attempt: missing, status: nil, outcome: "error")
    let third = trace.beginPolishCall()
    let partial = trace.beginHTTP(call: third)
    trace.completed(call: third, attempt: partial,
        usage: ["input_tokens": 80, "output_tokens_details": ["reasoning_tokens": 3]])
    trace.finished(call: third, attempt: partial, status: 200, outcome: "response")

    let result = trace.snapshot()
    #expect(result.polishUsage.inputTokens == 330)
    #expect(result.polishUsage.outputTokens == 50)
    #expect(result.polishUsage.cachedInputTokens == 90)
    #expect(result.polishUsage.reasoningTokens == 15)
    #expect(result.polishUsage.httpAttempts == 4)
    #expect(result.polishUsage.successfulHTTPAttempts == 3)
    #expect(result.polishUsage.failedHTTPAttempts == 1)
    #expect(result.polishUsage.httpTransportRetries == 1)
    #expect(result.polishUsage.attemptsWithUsage == 3)
    #expect(result.polishUsage.attemptsWithPartialUsage == 1)
    #expect(result.polishUsage.attemptsMissingUsage == 1)
    #expect(result.polishUsage.usageComplete == false)
    #expect(result.polishUsage.outputTokens < 60)

    let json = try JSONEncoder().encode(result)
    #expect(try JSONDecoder().decode(ProcessingTimingSnapshot.self, from: json) == result)

    let legacyData = try JSONSerialization.data(withJSONObject: [
        "traceID": result.traceID,
        "stagesMs": result.stagesMs,
        "polishCalls": try JSONSerialization.jsonObject(with: JSONEncoder().encode(result.polishCalls)),
        "pipelineReadyMs": NSNull()
    ])
    let legacy = try JSONDecoder().decode(ProcessingTimingSnapshot.self, from: legacyData)
    #expect(legacy.polishUsage == result.polishUsage)
}

@Test func processingTimingReportsCompleteZeroWhenPolishWasNotCalled() {
    let snapshot = ProcessingTiming().snapshot()
    #expect(snapshot.polishCalls.isEmpty)
    #expect(snapshot.polishUsage == PolishUsageSummary())
}

@Test func processingTimingMarksDoubaoUsageUnknownWithoutHTTPObservations() async throws {
    let trace = ProcessingTiming()
    var config = TextPolishConfig()
    config.provider = .doubaoIME
    config.mode = .always
    let polisher = OpenAICompatibleTextPolisher(config: config, chatGPTAuthAvailable: false, dataLoader: { request in
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: nil
        ))
        let body = Data("event: scene.completed\ndata: {\"content\":\"终稿\"}\n\nevent: done\ndata: [DONE]\n\n".utf8)
        return (body, response)
    })
    let result = try await ProcessingTrace.$current.withValue(trace) {
        try await polisher.polish(text: "原文", terminologyEntries: [], hintTerms: [])
    }
    #expect(result.provider == .doubaoIME)
    let snapshot = trace.snapshot()
    #expect(snapshot.polishCalls.map(\.httpAttempts.count) == [0])
    #expect(snapshot.polishUsage == PolishUsageSummary(usageComplete: false))

    let json = try JSONEncoder().encode(snapshot)
    var fields = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
    fields["polishUsage"] = nil
    let legacy = try JSONSerialization.data(withJSONObject: fields)
    #expect(try JSONDecoder().decode(ProcessingTimingSnapshot.self, from: legacy) == snapshot)

    fields["polishUsage"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PolishUsageSummary()))
    let stale = try JSONSerialization.data(withJSONObject: fields)
    #expect(try JSONDecoder().decode(ProcessingTimingSnapshot.self, from: stale) == snapshot)
}

@Test func processingTimingKeepsObservedUsageWhenAnotherCallHasNoHTTPObservations() {
    let trace = ProcessingTiming()
    let call = trace.beginPolishCall()
    let attempt = trace.beginHTTP(call: call)
    trace.completed(call: call, attempt: attempt, usage: ["input_tokens": 80, "output_tokens": 20])
    trace.finished(call: call, attempt: attempt, status: 200, outcome: "response")
    #expect(trace.snapshot().polishUsage.usageComplete)

    _ = trace.beginPolishCall()
    let summary = trace.snapshot().polishUsage
    #expect(summary == PolishUsageSummary(
        inputTokens: 80, outputTokens: 20, httpAttempts: 1, successfulHTTPAttempts: 1,
        attemptsWithUsage: 1, usageComplete: false
    ))
}

@Test func processingTimingObservesByteStreamWithoutContentType() {
    let trace = ProcessingTiming()
    let call = trace.beginPolishCall()
    let attempt = trace.beginHTTP(call: call)
    ProcessingTrace.$current.withValue(trace) {
        ProcessingTrace.$polishCall.withValue(call) {
            ProcessingTrace.$httpAttempt.withValue(attempt) {
                var observer = PolishStreamTimingObserver()
                let reasoning = #"data: {"type":"response.reasoning_summary_text.delta","delta":"reasoning"}"# + "\r\n\r\n"
                reasoning.utf8.forEach { observer.consume($0) }
                #expect(trace.snapshot().polishCalls[0].httpAttempts[0].firstContentDeltaMs == nil)
                let text = #"data: {"type":"response.output_text.delta","delta":"合成文本"}"# + "\n\n"
                text.utf8.forEach { observer.consume($0) }
                #expect(trace.snapshot().polishCalls[0].httpAttempts[0].firstContentDeltaMs != nil)
                let completed = #"data: {"type":"response.completed","response":{"usage":{"input_tokens":100,"output_tokens":4}}}"#
                completed.utf8.forEach { observer.consume($0) }
                #expect(trace.snapshot().polishCalls[0].httpAttempts[0].protocolCompletedMs == nil)
                observer.finishLine()
            }
        }
    }
    let result = trace.snapshot().polishCalls[0].httpAttempts[0]
    #expect(result.headersMs == nil)
    #expect(result.responseMimeType == nil)
    #expect(result.protocolCompletedMs != nil)
    #expect(result.outputTokens == 4)
}
