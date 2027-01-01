import Foundation

struct DoubaoSessionAttempt: Codable, Sendable, Equatable {
    let requestID: String
    var outcome: String
    var code: Int? = nil
    var reason: String? = nil
    var phase: String? = nil
    var elapsedMs: Int? = nil
    var sentAudioFrames: Int? = nil
    var silencePaddingFrames: Int? = nil
    var sessionStartedMs: Int? = nil
}

enum DoubaoSessionAudit {
    @TaskLocal static var observer: (@Sendable ([DoubaoSessionAttempt]) throws -> Void)?
}

struct DictationStageAudit: Codable, Sendable, Equatable {
    var asrText: String?
    var polishInput: String?
    var polishOutput: String?
    var correctionInput: String? = nil
    var finalText: String?
    var error: String?
    var polishOutputs: [String]? = nil
    var asrRequestID: String? = nil
    var protocolVersion: String? = nil
    var partialAudio: Bool? = nil
    var asrPartialText: String? = nil
    var asrSessions: [DoubaoSessionAttempt]? = nil
    var polishProtectionReason: String? = nil
    // Store extra text only for a partial adoption. Otherwise the selected
    // text is already represented by the input or the provider output.
    var partialPolishText: String? = nil
    var explicitNoRewrite: Bool? = nil

    var selectedPolishText: String? {
        partialPolishText ?? (polishProtectionReason == nil ? polishOutput : polishInput)
    }

    mutating func recordProtection(_ result: TextPolishResult) {
        explicitNoRewrite = result.explicitNoRewrite ? true : nil
        polishProtectionReason = result.protectionReason
        partialPolishText = result.protectionReason != nil && result.applied ? result.text : nil
    }

    func merging(_ update: Self) -> Self {
        var result = self
        result.asrText = update.asrText ?? asrText
        result.polishInput = update.polishInput ?? polishInput
        result.polishOutput = update.polishOutput ?? polishOutput
        result.correctionInput = update.correctionInput ?? correctionInput
        result.finalText = update.finalText ?? finalText
        result.error = update.error ?? error
        result.polishOutputs = update.polishOutputs ?? polishOutputs
        result.asrRequestID = update.asrRequestID ?? asrRequestID
        result.protocolVersion = update.protocolVersion ?? protocolVersion
        result.partialAudio = update.partialAudio ?? partialAudio
        result.asrPartialText = update.asrPartialText ?? asrPartialText
        result.asrSessions = update.asrSessions ?? asrSessions
        if update.polishOutput != nil || update.polishProtectionReason != nil {
            result.polishProtectionReason = update.polishProtectionReason
            result.partialPolishText = update.partialPolishText
            result.explicitNoRewrite = update.explicitNoRewrite
        }
        return result
    }
}

struct DictationAttempt: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let startedAt: Date
    var snapshot: TranscriptionConfig
    var stages: DictationStageAudit
    var outcome: String
    var injectionSnapshot: InjectionConfig? = nil
    var schemaVersion: Int? = 1
    var kind: DictationAttemptKind? = nil

    var resolvedKind: DictationAttemptKind { kind ?? .full }
}

enum DictationAttemptKind: String, Codable, Sendable, Equatable {
    case full
    case asrOnly
    case polishOnly
}

struct DictationPipelineFailure: LocalizedError, Sendable {
    let stages: DictationStageAudit
    let detail: String
    var errorDescription: String? { "处理未完成；原声与已完成阶段已保留。\(detail)" }
}
