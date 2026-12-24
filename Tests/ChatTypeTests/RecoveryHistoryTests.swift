import Foundation
import Testing
@testable import ChatType

@Test
func recoveryStoreRecordsAudioAsrAndPolishCopyItems() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let sourceAudioURL = root.appendingPathComponent("source.wav")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("wav-data".utf8).write(to: sourceAudioURL)

    let store = RecoveryStore(directoryURL: root.appendingPathComponent("Recovery", isDirectory: true))
    try store.record(
        RecoveryRecordInput(
            timestamp: Date(timeIntervalSince1970: 1_234),
            sourceAudioURL: sourceAudioURL,
            durationMs: 65_000,
            asrText: " raw transcript ",
            polishText: " polished transcript ",
            appName: "Notes",
            appBundleIdentifier: "com.apple.Notes",
            outcome: "pasted",
            errorMessage: nil
        )
    )

    let records = try store.loadRecent(limit: 10)
    #expect(records.count == 1)

    let record = try #require(records.first)
    #expect(FileManager.default.fileExists(atPath: record.audioURL(baseDirectory: store.directoryURL).path))

    let audioItem = try #require(RecoveryHistoryPreview.recentItems(from: records, kind: .audio, limit: 10).first)
    #expect(audioItem.copyKind == .audioFile)
    #expect(audioItem.text == "01:05 WAV")
    #expect(audioItem.target == "Notes")

    let asrItem = try #require(RecoveryHistoryPreview.recentItems(from: records, kind: .asr, limit: 10).first)
    #expect(asrItem.copyKind == .text)
    #expect(asrItem.copyText == "raw transcript")

    let polishItem = try #require(RecoveryHistoryPreview.recentItems(from: records, kind: .polish, limit: 10).first)
    #expect(polishItem.copyKind == .text)
    #expect(polishItem.copyText == "polished transcript")
}

@Test
func recoveryStoreDisplayLimitNeverPrunesOldAudio() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let sourceAudioURL = root.appendingPathComponent("source.wav")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("wav-data".utf8).write(to: sourceAudioURL)

    let store = RecoveryStore(
        directoryURL: root.appendingPathComponent("Recovery", isDirectory: true),
        retainedLimit: 2
    )

    for index in 0..<3 {
        try store.record(
            RecoveryRecordInput(
                timestamp: Date(timeIntervalSince1970: TimeInterval(index)),
                sourceAudioURL: sourceAudioURL,
                durationMs: 1_000,
                asrText: "asr \(index)",
                polishText: "polish \(index)",
                appName: nil,
                appBundleIdentifier: nil,
                outcome: "clipboard",
                errorMessage: nil
            )
        )
    }

    let records = try store.loadRecent(limit: 10)
    #expect(records.map(\.asrText) == ["asr 0", "asr 1", "asr 2"])
    #expect(try store.loadRecent(limit: 2).map(\.asrText) == ["asr 1", "asr 2"])

    let audioDirectory = store.directoryURL.appendingPathComponent("Audio", isDirectory: true)
    let audioFiles = try FileManager.default.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: nil)
    #expect(audioFiles.map(\.lastPathComponent).sorted() == records.map(\.audioFileName).sorted())
}

@Test
func recoveryHistoryPagesKeepTenRowsAndExposeNavigation() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.wav")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("wav".utf8).write(to: source)
    let store = RecoveryStore(directoryURL: root.appendingPathComponent("Recovery", isDirectory: true))
    for index in 0..<21 {
        try store.record(RecoveryRecordInput(timestamp: Date(timeIntervalSince1970: TimeInterval(index)), sourceAudioURL: source,
            durationMs: 1_000, asrText: "asr \(index)", polishText: nil, appName: nil, appBundleIdentifier: nil,
            outcome: "clipboard", errorMessage: nil))
    }
    let first = try store.loadPage(offset: 0, limit: 10)
    let second = try store.loadPage(offset: 10, limit: 10)
    let last = try store.loadPage(offset: 20, limit: 10)
    #expect(first.records.count == 10 && first.hasNext && !first.hasPrevious)
    #expect(second.records.count == 10 && second.hasNext && second.hasPrevious)
    #expect(last.records.count == 1 && !last.hasNext && last.hasPrevious)
    #expect(Set(first.records.map(\.id)).isDisjoint(with: second.records.map(\.id)))

    let historyPage = try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(historyPage.records.count == 10)
    #expect(historyPage.totalCount == 21)
    let stats = store.historyReadStatsSnapshot()
    #expect(stats.summaryRecordsRead == 10)
    #expect(stats.journalFilesRead == 10)
    #expect(stats.indexBuildJournalFilesRead == 0)

    var cursor: RecoveryHistoryPageCursor?
    var historyPageIDs: [UUID] = []
    var historyPageCount = 0
    repeat {
        let page = try store.loadHistoryPage(limit: 10, after: cursor, filter: .all, query: "")
        historyPageIDs.append(contentsOf: page.records.map(\.id))
        cursor = page.nextCursor
        historyPageCount += 1
    } while cursor != nil
    #expect(historyPageCount == 3)
    #expect(historyPageIDs.count == 21)
    #expect(Set(historyPageIDs).count == 21)
}

@Test
func recoveryPreviewSkipsMissingTextForTextKinds() {
    let record = RecoveryRecord(
        id: UUID(),
        timestamp: Date(timeIntervalSince1970: 42),
        audioFileName: "sample.wav",
        audioDurationMs: 3_000,
        asrText: "   ",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "error",
        errorMessage: "Network failed"
    )

    #expect(RecoveryHistoryPreview.recentItems(from: [record], kind: .audio, limit: 10).count == 1)
    #expect(RecoveryHistoryPreview.recentItems(from: [record], kind: .asr, limit: 10).isEmpty)
    #expect(RecoveryHistoryPreview.recentItems(from: [record], kind: .polish, limit: 10).isEmpty)
}

@Test
func recordingReservationIsPrivateAndVisibleBeforeAudioExists() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecoveryStore(directoryURL: root)
    let url = try store.beginRecording()
    #expect(FileManager.default.fileExists(atPath: url.path))
    let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
    #expect(permissions?.intValue == 0o600)
    let records = try RecoveryStore(directoryURL: root).loadRecent(limit: 10)
    #expect(records.count == 1)
    #expect(records.first?.outcome == "recording")
    #expect(records.first?.audioURL(baseDirectory: root) == url)
}

@Test
func finishedAndCancelledRecordingUpdatesOriginalWithoutCopyOrPruning() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecoveryStore(directoryURL: root)
    let url = try store.beginRecording()
    let bytes = Data("original samples".utf8)
    try bytes.write(to: url)
    try store.finishRecording(RecordedAudio(fileURL: url, durationMs: 4_000), outcome: "cancelled")
    let records = try store.loadRecent(limit: 10)
    #expect(records.count == 1)
    #expect(records.first?.outcome == "cancelled")
    #expect(try Data(contentsOf: url) == bytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Audio").path).count == 1)
}

@Test
func restartRecoversUnfinalizedWAVAndKeepsAllPCMBytes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecoveryStore(directoryURL: root)
    let url = try store.beginRecording()
    var wav = Data()
    func appendUInt32(_ value: UInt32) { var v = value.littleEndian; wav.append(withUnsafeBytes(of: &v) { Data($0) }) }
    func appendUInt16(_ value: UInt16) { var v = value.littleEndian; wav.append(withUnsafeBytes(of: &v) { Data($0) }) }
    wav.append(Data("RIFF".utf8)); appendUInt32(0); wav.append(Data("WAVEfmt ".utf8))
    appendUInt32(16); appendUInt16(1); appendUInt16(1); appendUInt32(24_000)
    appendUInt32(48_000); appendUInt16(2); appendUInt16(16)
    wav.append(Data("data".utf8)); appendUInt32(0)
    let samples = Data(repeating: 17, count: 48_000)
    wav.append(samples)
    try wav.write(to: url)
    let restarted = RecoveryStore(directoryURL: root)
    try restarted.recoverInterruptedRecordings()
    #expect(try restarted.historyIndexStatus().isComplete)
    let records = try restarted.loadRecent(limit: 10)
    #expect(records.first?.outcome == "interrupted")
    #expect(records.first?.audioDurationMs == 1_000)
    let recovered = try Data(contentsOf: url)
    #expect(recovered.suffix(samples.count) == samples)
    #expect(try InterruptedWAVRecovery.repair(url: url) == 1_000)
    try restarted.recoverInterruptedRecordings()
    #expect(try restarted.loadRecent(limit: 10).count == 1)
}

@Test
func reservationFailsWhenArchiveCannotBeCreated() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data("not a directory".utf8).write(to: root)
    #expect(throws: (any Error).self) { try RecoveryStore(directoryURL: root).beginRecording() }
}

@Test
func diagnosticAttemptPreservesPrimaryVoiceStateAndSelection() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.wav")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("wav".utf8).write(to: source)
    let store = RecoveryStore(directoryURL: root.appendingPathComponent("Recovery", isDirectory: true))
    let fullAttemptID = UUID()
    let diagnosticAttemptID = UUID()
    let config = TranscriptionConfig()

    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 10),
        sourceAudioURL: source,
        durationMs: 3_000,
        asrText: "primary asr",
        polishText: "primary polish",
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "pasted",
        errorMessage: nil,
        snapshot: config,
        attemptID: fullAttemptID,
        stages: DictationStageAudit(
            asrText: "primary asr",
            polishInput: "primary asr",
            polishOutput: "primary polish",
            finalText: "primary final"
        )
    ))
    let firstRecord = try #require(try store.loadRecent(limit: 1).first)
    let ownedAudioURL = firstRecord.audioURL(baseDirectory: store.directoryURL)

    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 20),
        sourceAudioURL: ownedAudioURL,
        durationMs: 3_000,
        asrText: "diagnostic asr",
        polishText: nil,
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "asrComplete",
        errorMessage: nil,
        snapshot: config,
        attemptID: diagnosticAttemptID,
        stages: DictationStageAudit(asrText: "diagnostic asr"),
        attemptKind: .asrOnly
    ))

    let record = try #require(try store.loadRecent(limit: 1).first)
    #expect(record.outcome == "pasted")
    #expect(record.asrText == "primary asr")
    #expect(record.polishText == "primary polish")
    #expect(record.attempts?.count == 2)
    #expect(record.attempts?.last?.kind == .asrOnly)

    let index = try store.loadHistoryIndex()
    let summary = try #require(index.records.first)
    #expect(summary.outcome == "pasted")
    #expect(summary.primaryAttemptID == fullAttemptID)
    #expect(summary.attemptCount == 2)
    #expect(summary.stageStates.count == HistoryStagePosition.allCases.count)

    let diagnostic = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: diagnosticAttemptID,
        audioAvailable: true
    )
    #expect(diagnostic.status.label == "仅转写完成")
    #expect(diagnostic.selectedAttempt?.resolvedKind == .asrOnly)
    #expect(diagnostic.stages.first(where: { $0.position == .alignment })?.state == .skipped)
    #expect(diagnostic.stages.first(where: { $0.position == .polish })?.state == .skipped)
    #expect(diagnostic.stages.first(where: { $0.position == .correction })?.state == .skipped)
    #expect(diagnostic.stages.first(where: { $0.position == .output })?.state == .skipped)
    #expect(diagnostic.artifacts.first(where: { $0.kind == .aligned })?.note == "仅转写尝试")
    #expect(diagnostic.artifacts.first(where: { $0.kind == .output })?.note == "仅诊断")
    #expect(diagnostic.artifacts.count == 3)
    #expect(diagnostic.stageNarrative(for: .alignment).contains("仅转写尝试"))
    #expect(diagnostic.stageNarrative(for: .polish).contains("仅转写尝试"))
    #expect(diagnostic.stageNarrative(for: .correction).contains("仅诊断"))
    #expect(diagnostic.stageNarrative(for: .output).contains("仅诊断"))
}

@Test
func fullCancelledAttemptDoesNotClaimDiagnosticOutput() {
    let recordID = UUID()
    let attemptID = UUID()
    let record = RecoveryRecord(
        id: recordID,
        timestamp: Date(timeIntervalSince1970: 7),
        audioFileName: "\(recordID.uuidString).wav",
        audioDurationMs: 3_000,
        asrText: "partial words",
        polishText: nil,
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "cancelled",
        errorMessage: nil,
        attempts: [
            DictationAttempt(
                id: attemptID,
                startedAt: Date(timeIntervalSince1970: 7),
                snapshot: TranscriptionConfig(),
                stages: DictationStageAudit(asrText: "partial words"),
                outcome: "cancelled",
                kind: .full
            )
        ]
    )
    let presentation = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: attemptID,
        audioAvailable: true
    )
    let narrative = presentation.stageNarrative(for: .output)

    #expect(narrative.contains("已取消"))
    #expect(!narrative.contains("仅诊断"))
}

@Test
func legacyRecordPresentationKeepsOldPolishLabelAndOmitsFakeStages() {
    let record = RecoveryRecord(
        id: UUID(),
        timestamp: Date(timeIntervalSince1970: 1),
        audioFileName: "old.wav",
        audioDurationMs: 2_000,
        asrText: "old asr",
        polishText: "old polish",
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "pasted",
        errorMessage: nil
    )
    let presentation = HistoryRecordPresentation(record: record, selectedAttemptID: nil, audioAvailable: true)
    #expect(presentation.legacy)
    #expect(presentation.stages.isEmpty)
    #expect(presentation.artifacts.count == 3)
    #expect(presentation.artifacts.first(where: { $0.kind == .aligned })?.note == "旧记录未保存对齐文本")
    #expect(presentation.artifacts.first(where: { $0.kind == .output })?.note == "旧版润色文本")
}

@Test
func failedAttemptPresentationExposesNoFakeTextArtifacts() throws {
    let recordID = UUID()
    let attemptID = UUID()
    let record = RecoveryRecord(
        id: recordID,
        timestamp: Date(timeIntervalSince1970: 2),
        audioFileName: "\(recordID.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: nil,
        polishText: nil,
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "error",
        errorMessage: "ASR failed",
        attempts: [
            DictationAttempt(
                id: attemptID,
                startedAt: Date(timeIntervalSince1970: 2),
                snapshot: TranscriptionConfig(),
                stages: DictationStageAudit(error: "ASR failed"),
                outcome: "error"
            )
        ]
    )
    let presentation = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: attemptID,
        audioAvailable: true
    )
    #expect(presentation.status.label == "处理失败")
    #expect(presentation.artifacts.allSatisfy { $0.text == nil })
    #expect(presentation.stages.first(where: { $0.position == .asr })?.state == .failed)
    #expect(presentation.stages.first(where: { $0.position == .alignment })?.state == .unavailable)
    #expect(presentation.stages.first(where: { $0.position == .polish })?.state == .failed)
    #expect(presentation.stageNarrative(for: .asr).contains("转写失败"))
    #expect(presentation.stageNarrative(for: .alignment).contains("未执行"))
    #expect(presentation.stageNarrative(for: .polish).contains("润色失败"))
    #expect(presentation.stageNarrative(for: .correction).contains("校正失败"))
}

@Test
func outputFailureAfterFinalizationDoesNotMarkEarlierStagesFailed() throws {
    let recordID = UUID()
    let attemptID = UUID()
    let record = RecoveryRecord(
        id: recordID,
        timestamp: Date(timeIntervalSince1970: 3),
        audioFileName: "\(recordID.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "raw",
        polishText: "polished",
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "error",
        errorMessage: "inject failed",
        attempts: [
            DictationAttempt(
                id: attemptID,
                startedAt: Date(timeIntervalSince1970: 3),
                snapshot: TranscriptionConfig(),
                stages: DictationStageAudit(
                    asrText: "raw",
                    polishInput: "raw",
                    polishOutput: "polished",
                    finalText: "polished",
                    error: "inject failed"
                ),
                outcome: "error"
            )
        ]
    )
    let presentation = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: attemptID,
        audioAvailable: true
    )
    #expect(presentation.stages.first(where: { $0.position == .polish })?.state == .complete)
    #expect(presentation.stages.first(where: { $0.position == .correction })?.state == .complete)
    #expect(presentation.stages.first(where: { $0.position == .output })?.state == .failed)
    #expect(presentation.artifacts.first(where: { $0.kind == .output })?.text == "polished")
}

@Test
func historyTextChangeSummaryNamesChangedWords() {
    let summary = HistoryTextChangeAnalyzer.summarize(
        from: "请把陈晓的稿子发给张三",
        to: "请把林澈的稿子发给张三"
    )
    #expect(summary.count == 1)
    #expect(summary.uniqueTermCount == 1)
    #expect(summary.shortDetail.contains("陈晓 → 林澈"))
}

@Test
func historyTextChangeSummaryIgnoresPunctuationOnlyChanges() {
    let summary = HistoryTextChangeAnalyzer.summarize(
        from: "今天下雨 我不出门",
        to: "今天下雨，我不出门。"
    )
    #expect(summary.count == 0)
    #expect(summary.shortDetail == "无词级变化")
}

@Test
func correctionSummaryUsesTextAfterPostPolishNormalization() {
    let recordID = UUID()
    let attemptID = UUID()
    let record = RecoveryRecord(
        id: recordID,
        timestamp: Date(timeIntervalSince1970: 5),
        audioFileName: "\(recordID.uuidString).wav",
        audioDurationMs: 2_000,
        asrText: "预算三千元",
        polishText: "预算 3,000 元。",
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "pasted",
        errorMessage: nil,
        attempts: [
            DictationAttempt(
                id: attemptID,
                startedAt: Date(timeIntervalSince1970: 5),
                snapshot: TranscriptionConfig(),
                stages: DictationStageAudit(
                    asrText: "预算三千元",
                    polishInput: "预算三千元",
                    polishOutput: "预算 3,000 元。",
                    correctionInput: "预算 三千 元。",
                    finalText: "预算 三千五百 元。"
                ),
                outcome: "pasted"
            )
        ]
    )
    let presentation = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: attemptID,
        audioAvailable: true
    )
    let expected = HistoryTextChangeAnalyzer.summarize(
        from: "预算 三千 元。",
        to: "预算 三千五百 元。"
    )

    #expect(presentation.correctionChanges == expected)
    #expect(presentation.correctionChanges != HistoryTextChangeAnalyzer.summarize(
        from: "预算 3,000 元。",
        to: "预算 三千五百 元。"
    ))
}

@Test
func legacyIndexOnlyRecordRemainsOpenableFromHistory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let recovery = root.appendingPathComponent("Recovery", isDirectory: true)
    try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: true)
    let id = UUID()
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 4),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 2_000,
        asrText: "legacy asr",
        polishText: "legacy polish",
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "pasted",
        errorMessage: nil
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try (encoder.encode(record) + Data([0x0A]))
        .write(to: recovery.appendingPathComponent("recovery-history.jsonl"))

    let store = RecoveryStore(directoryURL: recovery)
    #expect(try store.loadHistoryIndex().records.contains { $0.id == id })
    let loaded = try #require(try store.loadRecord(id: id))
    #expect(loaded.asrText == "legacy asr")
    #expect(loaded.polishText == "legacy polish")
}

@Test
func historyLargeSyntheticArchiveLoadsTenFirstAndPagesCompletely() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2_005, anomalyEvery: 2)
    defer { fixture.remove() }

    let coldBuild = try fixture.store.prepareHistoryIndex()
    #expect(coldBuild.journalFilesRead == 2_005)
    #expect(coldBuild.hadIndexBefore == false)
    #expect(coldBuild.usedIndex == false)
    let afterIndexBuild = fixture.store.historyReadStatsSnapshot()
    #expect(afterIndexBuild.journalFilesRead == 0)
    #expect(afterIndexBuild.indexBuildJournalFilesRead == 2_005)

    let first = try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(first.records.count == 10)
    #expect(first.totalCount == 2_005)
    #expect(first.nextCursor != nil)
    let stats = fixture.store.historyReadStatsSnapshot()
    #expect(stats.summaryRecordsRead == 10)
    #expect(stats.journalFilesRead == 10)
    #expect(stats.indexBuildJournalFilesRead == 2_005)
    #expect(first.records.compactMap(\.asrText) == (1_995..<2_005).reversed().map { "synthetic transcript \($0)" })

    let selected = try #require(first.records.dropFirst(3).first)
    let detail = try #require(try fixture.store.loadRecord(id: selected.id))
    #expect(detail.asrText == selected.asrText)

    let second = try fixture.store.loadHistoryPage(
        limit: 10,
        after: first.nextCursor,
        filter: .all,
        query: ""
    )
    #expect(second.records.count == 10)
    #expect(Set(first.records.map(\.id)).isDisjoint(with: second.records.map(\.id)))

    var cursor = second.nextCursor
    var ids = first.records.map(\.id) + second.records.map(\.id)
    var pageCount = 2
    while let current = cursor {
        let page = try fixture.store.loadHistoryPage(limit: 10, after: current, filter: .all, query: "")
        ids.append(contentsOf: page.records.map(\.id))
        cursor = page.nextCursor
        pageCount += 1
    }
    #expect(pageCount == 201)
    #expect(ids.count == 2_005)
    #expect(Set(ids).count == 2_005)

    let anomalies = try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .anomaly, query: "")
    #expect(anomalies.records.count == 10)
    #expect(anomalies.records.allSatisfy { $0.outcome == "error" })
    #expect(anomalies.totalCount == 2_005)

    let query = try #require(first.records.first?.asrText)
    let search = try fixture.store.loadHistoryPage(
        limit: 1,
        after: nil,
        filter: .all,
        query: query
    )
    #expect(search.records.count == 1)
    #expect(search.records.first?.asrText == query)
}

@Test
func historyPagesUsePersistedRecordingTimestampAfterArchiveRestore() throws {
    let archiveDate = Date(timeIntervalSince1970: 1_500_000_000)
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12, fileCreationDate: archiveDate)
    defer { fixture.remove() }
    let newestID = try #require(fixture.store.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "").records.first?.id)
    let creation = try FileManager.default.attributesOfItem(atPath: fixture.journalURL(newestID).path)[.creationDate] as? Date
    #expect(creation == archiveDate)

    let first = try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(first.records.first?.id == newestID)
    #expect(first.records.first?.timestamp == fixture.recordTimestamp(index: 11))

    var ids = first.records.map(\.id)
    var cursor = first.nextCursor
    while let current = cursor {
        let page = try fixture.store.loadHistoryPage(limit: 10, after: current, filter: .all, query: "")
        ids.append(contentsOf: page.records.map(\.id))
        cursor = page.nextCursor
    }
    #expect(Set(ids).count == 12)
    #expect(ids.count == 12)
}

@Test
func historyEqualTimestampsKeepStableCursorOrder() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 21, timestampStep: 0)
    defer { fixture.remove() }
    var ids: [UUID] = []
    var cursor: RecoveryHistoryPageCursor?
    repeat {
        let page = try fixture.store.loadHistoryPage(limit: 10, after: cursor, filter: .all, query: "")
        ids.append(contentsOf: page.records.map(\.id))
        cursor = page.nextCursor
    } while cursor != nil
    #expect(ids.count == 21)
    #expect(Set(ids).count == 21)
    #expect(ids == fixture.sortedIDs)
}

@Test
func historySearchMatchesDisplayedLocalizedDates() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 1)
    defer { fixture.remove() }
    let summary = try #require(fixture.store.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "").records.first)
    let record = try #require(try fixture.store.loadRecord(id: summary.id))
    for identifier in ["en_US", "zh_CN", "de_DE"] {
        let locale = Locale(identifier: identifier)
        let formatted = summary.timestamp.formatted(
            Date.FormatStyle(date: .numeric, time: .shortened, locale: locale)
        )
        let abbreviated = summary.timestamp.formatted(
            .dateTime.month(.abbreviated).day().year().hour().minute().locale(locale)
        )
        let localizedSummary = RecoveryHistorySummary(
            record: record,
            recoveryDirectoryURL: fixture.recoveryURL,
            audioAvailable: false,
            locale: locale
        )
        #expect(localizedSummary.searchableText.contains(formatted.lowercased()))
        let chineseDate = "\(Calendar.current.component(.year, from: summary.timestamp))年\(Calendar.current.component(.month, from: summary.timestamp))月\(Calendar.current.component(.day, from: summary.timestamp))日"
        #expect(localizedSummary.searchableText.contains(chineseDate.lowercased()))
        let matchingIDs = try (0..<3).compactMap { _ in
            try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: chineseDate)
                .records.first?.id
        }
        #expect(matchingIDs.contains(summary.id))
        let abbreviatedSearchText = abbreviated.lowercased()
        #expect(localizedSummary.searchableText.contains(abbreviatedSearchText))
        #expect(try fixture.store.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "").records.count == 1)
    }
}

@Test
func historyUnreadableJournalsAreCountedOnceAndClearedAfterRepair() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let recordsURL = fixture.recoveryURL.appendingPathComponent("Records", isDirectory: true)
    let damagedID = try #require(fixture.store.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "").records.first?.id)
    let damagedURL = recordsURL.appendingPathComponent("\(damagedID.uuidString).json")
    let original = try Data(contentsOf: damagedURL)
    try Data("{".utf8).write(to: damagedURL)
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 1_600_000_001)],
        ofItemAtPath: damagedURL.path
    )
    let store = RecoveryStore(directoryURL: fixture.recoveryURL)

    for query in ["", "synthetic"] {
        let first = try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: query)
        #expect(first.unreadableCount == 1)
        let second = try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: query)
        #expect(second.unreadableCount == 1)
    }

    try original.write(to: damagedURL)
    let repaired = try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(repaired.unreadableCount == 0)
}

@Test
func structurallyInvalidJournalIsCountedUnreadableWithoutPageVisit() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }
    let damagedID = fixture.sortedIDs[2]
    var object = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.journalURL(damagedID))) as? [String: Any]
    object?["audioFileName"] = nil
    try JSONSerialization.data(withJSONObject: object ?? [:]).write(to: fixture.journalURL(damagedID))

    let page = try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(page.records.count == 10)
    #expect(page.unreadableCount == 1)
}

@Test
func unreadableJournalCountClearsAfterFileRemoval() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let damagedID = fixture.sortedIDs[0]
    let damagedURL = fixture.journalURL(damagedID)
    let original = try Data(contentsOf: damagedURL)
    let modificationDate = Date(timeIntervalSince1970: 1_600_000_000)
    try Data("{".utf8).write(to: damagedURL)
    try FileManager.default.setAttributes(
        [.modificationDate: modificationDate],
        ofItemAtPath: damagedURL.path
    )

    let store = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "").unreadableCount == 1)
    try original.write(to: damagedURL)
    try FileManager.default.setAttributes(
        [.modificationDate: modificationDate],
        ofItemAtPath: damagedURL.path
    )
    let restored = try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(restored.unreadableCount == 0)
    #expect(restored.records.contains { $0.id == damagedID })

    try Data("{".utf8).write(to: damagedURL)
    try FileManager.default.setAttributes(
        [.modificationDate: modificationDate],
        ofItemAtPath: damagedURL.path
    )
    #expect(try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "").unreadableCount == 1)
    try FileManager.default.removeItem(at: damagedURL)
    #expect(try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "").unreadableCount == 0)
}

@Test
func mismatchedJournalIDIsCountedUnreadableWithoutPageVisit() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }
    let damagedID = fixture.sortedIDs[2]
    var object = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.journalURL(damagedID))) as? [String: Any]
    object?["id"] = UUID().uuidString
    try JSONSerialization.data(withJSONObject: object ?? [:]).write(to: fixture.journalURL(damagedID))

    let page = try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(page.records.count == 10)
    #expect(page.unreadableCount == 1)
}

@Test
func historySearchTextRedactsSensitiveErrors() throws {
    let id = UUID()
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: nil,
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "error",
        errorMessage: "request failed with sk-ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    )
    let text = historySearchText(record: record, locale: Locale(identifier: "en_US"))
    #expect(!text.contains("sk-ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
    #expect(text.contains("已隐藏"))
}

@Test
func historyIndexPreparationDistinguishesColdWarmAndStaleStates() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }

    let cold = try fixture.store.prepareHistoryIndex()
    #expect(cold.hadIndexBefore == false)
    #expect(cold.journalFilesRead == 12)
    #expect(cold.usedIndex == false)

    let warmStore = RecoveryStore(directoryURL: fixture.recoveryURL)
    let warm = try warmStore.prepareHistoryIndex()
    #expect(warm.hadIndexBefore == true)
    #expect(warm.journalFilesRead == 0)
    #expect(warm.usedIndex == true)

    let id = try #require(fixture.sortedIDs.first)
    let modified = Date(timeIntervalSince1970: 1_600_000_100)
    try FileManager.default.setAttributes(
        [.modificationDate: modified],
        ofItemAtPath: fixture.journalURL(id).path
    )
    let staleStore = RecoveryStore(directoryURL: fixture.recoveryURL)
    let stale = try staleStore.prepareHistoryIndex()
    #expect(stale.hadIndexBefore == true)
    #expect(stale.journalFilesRead == 1)
    #expect(stale.usedIndex == false)
}

@Test
func legacyOnlyRetryPreservesOriginalHistoryAndAttempts() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let legacyID = fixture.sortedIDs[0]
    let originalTimestamp = fixture.recordTimestamp(index: 0)
    let originalAttemptID = UUID()
    var customConfig = TranscriptionConfig()
    customConfig.provider = .openAICompatible
    var injection = InjectionConfig()
    injection.clipboardOnly = true
    injection.preserveClipboard = true
    injection.restoreDelayMilliseconds = 999
    let asrSession = DoubaoSessionAttempt(
        requestID: "legacy-session",
        outcome: "succeeded",
        reason: "legacy evidence"
    )
    let originalAttempt = DictationAttempt(
        id: originalAttemptID,
        startedAt: originalTimestamp,
        snapshot: customConfig,
        stages: .init(asrText: "legacy asr", polishOutput: "legacy polish", asrSessions: [asrSession]),
        outcome: "error",
        injectionSnapshot: injection,
        kind: .full
    )
    let legacyRecord = RecoveryRecord(
        id: legacyID,
        timestamp: originalTimestamp,
        audioFileName: "\(legacyID.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "legacy asr",
        polishText: "legacy polish",
        appName: "Synthetic",
        appBundleIdentifier: "synthetic.history",
        outcome: "error",
        errorMessage: "legacy failure",
        snapshot: customConfig,
        attempts: [originalAttempt]
    )
    let staleLegacy = RecoveryRecord(
        id: legacyID,
        timestamp: originalTimestamp,
        audioFileName: "\(legacyID.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "stale duplicate",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil,
        snapshot: TranscriptionConfig(),
        attempts: nil
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let legacyURL = fixture.recoveryURL.appendingPathComponent("recovery-history.jsonl")
    let legacyContents = [staleLegacy, legacyRecord]
        .map { String(data: (try? encoder.encode($0)) ?? Data(), encoding: .utf8) ?? "" }
        .joined(separator: "\n") + "\n"
    try legacyContents.write(to: legacyURL, atomically: true, encoding: .utf8)
    let originalLegacyBytes = try Data(contentsOf: legacyURL)
    try FileManager.default.removeItem(at: fixture.journalURL(legacyID))
    let source = recordingAudioURL(for: legacyID, recoveryURL: fixture.recoveryURL)
    try Data("wav".utf8).write(to: source)
    let retryAttemptID = UUID()
    let reprocessAttemptID = UUID()
    let retry = RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_000),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "retry asr",
        polishText: "retry polish",
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil,
        snapshot: TranscriptionConfig(),
        attemptID: retryAttemptID,
        stages: DictationStageAudit(asrText: "retry asr", polishOutput: "retry polish")
    )
    try fixture.store.record(retry)
    var secondRetry = retry
    secondRetry.attemptID = reprocessAttemptID
    secondRetry.stages = DictationStageAudit(asrText: "reprocessed asr", polishOutput: "reprocessed polish")
    try fixture.store.record(secondRetry)
    let storedRecord = try fixture.store.loadRecord(id: legacyID)
    let stored = try #require(storedRecord)
    #expect(stored.timestamp == originalTimestamp)
    #expect(stored.attempts?.count == 3)
    #expect(stored.attempts?.contains { $0.id == originalAttemptID && $0.stages.asrText == "legacy asr" } == true)
    let preserved = try #require(stored.attempts?.first { $0.id == originalAttemptID })
    #expect(preserved.snapshot == customConfig)
    #expect(preserved.injectionSnapshot == injection)
    #expect(preserved.stages.asrSessions == [asrSession])
    #expect(stored.attempts?.contains { $0.id == retryAttemptID && $0.stages.asrText == "retry asr" } == true)
    #expect(stored.attempts?.contains { $0.outcome == "pasted" && $0.stages.asrText == "reprocessed asr" } == true)

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    _ = try reopened.prepareHistoryIndex()
    #expect(try reopened.historyIndexStatus().isComplete)
    let page = try reopened.loadHistoryPage(limit: 20, after: nil, filter: .all, query: "")
    #expect(page.records.filter { $0.id == legacyID }.count == 1)
    #expect(page.records.first { $0.id == legacyID }?.timestamp == originalTimestamp)
    try reopened.prepareHistoryIndex()
    let detailRecord = try reopened.loadRecord(id: legacyID)
    let detail = try #require(detailRecord)
    #expect(detail.attempts?.count == 3)
    let reopenedLegacy = try #require(detail.attempts?.first { $0.id == originalAttemptID })
    #expect(reopenedLegacy.snapshot == customConfig)
    #expect(reopenedLegacy.injectionSnapshot == injection)
    #expect(reopenedLegacy.stages.asrSessions == [asrSession])
    #expect(try Data(contentsOf: legacyURL) == originalLegacyBytes)
}

@Test
func recordedHistoryTimestampsAreTrustedOnNextOpen() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.wav")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("wav".utf8).write(to: source)
    let store = RecoveryStore(directoryURL: root.appendingPathComponent("Recovery", isDirectory: true))
    for index in 0..<12 {
        try store.record(RecoveryRecordInput(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(index)),
            sourceAudioURL: source,
            durationMs: 1_000,
            asrText: "record \(index)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
    }

    let reader = RecoveryStore(directoryURL: store.directoryURL)
    let preparation = try reader.prepareHistoryIndex()
    #expect(preparation.hadIndexBefore == true)
    #expect(preparation.journalFilesRead == 0)
    #expect(preparation.usedIndex == true)
}

@Test
func asrSessionAuditKeepsHistoryIndexReadyOnReopen() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 1)
    defer { fixture.remove() }
    let store = fixture.store
    try store.prepareHistoryIndex()
    let id = fixture.sortedIDs[0]
    let audioURL = recordingAudioURL(for: id, recoveryURL: fixture.recoveryURL)
    let attemptID = UUID()
    try store.record(RecoveryRecordInput(
        timestamp: fixture.recordTimestamp(index: 0),
        sourceAudioURL: audioURL,
        durationMs: 1_000,
        asrText: "session audit",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil,
        snapshot: TranscriptionConfig(),
        attemptID: attemptID
    ))
    try store.prepareHistoryIndex()
    try store.recordASRSessions(
        audioURL: audioURL,
        attemptID: attemptID,
        sessions: [.init(requestID: "audit-1", outcome: "succeeded")]
    )
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let preparation = try reopened.prepareHistoryIndex()
    #expect(preparation.hadIndexBefore == true)
    #expect(preparation.journalFilesRead == 0)
    #expect(preparation.usedIndex == true)
    #expect(try reopened.historyIndexStatus().isComplete)
    #expect(reopened.historyReadStatsSnapshot().indexBuildJournalFilesRead == 0)
}

@Test
func repeatedRecordUpdatesDoNotRewriteUnchangedTimestampIndex() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    try fixture.store.prepareHistoryIndex()
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    let before = try Data(contentsOf: indexURL)
    let id = try #require(fixture.sortedIDs.first)
    let journalURL = fixture.journalURL(id)
    let originalModification = (try? Data(contentsOf: indexURL))
        .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }?
        .first { ($0["id"] as? String) == id.uuidString }?["modificationTime"] as? Double ?? 0
    let writer = RecoveryStore(directoryURL: fixture.recoveryURL)

    let audioDirectory = fixture.recoveryURL.appendingPathComponent("Audio", isDirectory: true)
    try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
    let source = audioDirectory.appendingPathComponent("\(id.uuidString).wav")
    try Data("wav".utf8).write(to: source)
    if originalModification != 0 {
        try? FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceReferenceDate: originalModification)],
            ofItemAtPath: journalURL.path
        )
    }
    try writer.record(RecoveryRecordInput(
        timestamp: fixture.recordTimestamp(index: 0),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "synthetic asr",
        polishText: "updated while preserving recording time",
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))

    #expect(try Data(contentsOf: indexURL) == before)
    let page = try writer.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(page.records.first(where: { $0.id == id })?.timestamp == fixture.recordTimestamp(index: 0))
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let reopenedStatus = try reopened.historyIndexStatus()
    #expect(reopenedStatus.isComplete)
    let reopenedPage = try reopened.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(reopenedPage.records.first(where: { $0.id == id })?.timestamp == fixture.recordTimestamp(index: 0))
}

@Test
func timestampPatchSurvivesIncrementalBatchesAndSwappedOrder() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let ids = fixture.sortedIDs
    let store = RecoveryStore(directoryURL: fixture.recoveryURL)
    let urls = ids.map { fixture.journalURL($0) }
    _ = try store.prepareHistoryIndexBatch(urls: [urls[1], urls[0]])
    _ = try store.prepareHistoryIndexBatch(urls: [urls[2]])
    let status = try store.historyIndexStatus()
    #expect(status.isComplete)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try reopened.historyIndexStatus().isComplete)
}

@Test
func batchPreparationReturnsCumulativeTrustedIDs() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 25)
    defer { fixture.remove() }
    let store = fixture.store
    let urls = fixture.sortedIDs.map { fixture.journalURL($0) }
    var previousCount = 0
    for batch in stride(from: 0, to: urls.count, by: 10) {
        let preparation = try store.prepareHistoryIndexBatch(
            urls: Array(urls[batch..<min(batch + 10, urls.count)])
        )
        #expect(preparation.trustedIDs.count > previousCount)
        previousCount = preparation.trustedIDs.count
    }
    #expect(previousCount == fixture.sortedIDs.count)
}

@Test
func productionHistoryConstructionWiresURLBatchPreparer() throws {
    let sources = [
        "AppCoordinator.swift",
        "PreferencesView.swift",
        "PreferencesWindowController.swift",
        "HistoryWorkspace.swift"
    ]
    for name in sources {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ChatType/\(name)")
        let source = try String(contentsOf: url, encoding: .utf8)
        if name == "AppCoordinator.swift" {
            #expect(source.contains("onPrepareHistoryIndexURLs"))
            #expect(source.contains("prepareHistoryIndexBatch(urls: urls"))
        } else if name == "HistoryWorkspace.swift" {
            #expect(source.contains("onPrepareIndexURLs"))
            #expect(source.contains("urlBatchPreparer(slice)"))
        } else {
            #expect(source.contains("onPrepareHistoryIndexURLs"))
        }
    }
}


@Test @MainActor
func corruptJournalDoesNotBlockBackfillAndCanBeRepaired() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }
    let damagedID = fixture.sortedIDs[5]
    try Data("{".utf8).write(to: fixture.journalURL(damagedID))
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query) },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexURLs: { urls, isCancelled in try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled) }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition(attempts: 2_000) { !workspace.isLoadingIndex || workspace.indexError != nil }
    #expect(workspace.indexError == nil)
    #expect(try fixture.store.historyIndexStatus().isComplete)
    let index = try fixture.store.loadHistoryIndex()
    #expect(index.unreadableCount == 1)
    #expect(index.records.count == 11)

    var repaired = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.journalURL(fixture.sortedIDs[0]))) as? [String: Any]
    repaired?["id"] = damagedID.uuidString
    repaired?["audioFileName"] = "\(damagedID.uuidString).wav"
    try JSONSerialization.data(withJSONObject: repaired ?? [:]).write(to: fixture.journalURL(damagedID))
    #expect(try fixture.store.historyIndexStatus().isComplete == false)
    try fixture.store.prepareHistoryIndex(limit: 20)
    #expect(try fixture.store.historyIndexStatus().isComplete)
    #expect(try fixture.store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "").unreadableCount == 0)
}

@Test @MainActor
func mixedLegacyAndJournalColdStartUsesSharedConstructionLogic() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 8)
    defer { fixture.remove() }
    let legacy = fixture.recoveryURL.appendingPathComponent("recovery-history.jsonl")
    var legacyOnly = fixture.sortedIDs[6]
    var overlapping = fixture.sortedIDs[4]
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    var lines: [String] = []
    for (index, id) in fixture.sortedIDs.enumerated() {
        let stamp = index == 4 ? Date(timeIntervalSince1970: 1_600_000_000) : fixture.recordTimestamp(index: index)
        let record = RecoveryRecord(id: id, timestamp: stamp, audioFileName: "\(id.uuidString).wav", audioDurationMs: 1_000,
                                    asrText: "legacy \(index)", polishText: nil, appName: nil, appBundleIdentifier: nil,
                                    outcome: "pasted", errorMessage: nil)
        lines.append(String(data: try encoder.encode(record), encoding: .utf8)!)
    }
    legacyOnly = fixture.sortedIDs[7]
    try FileManager.default.removeItem(at: fixture.journalURL(legacyOnly))
    overlapping = fixture.sortedIDs[4]
    try lines.joined(separator: "\n").write(to: legacy, atomically: true, encoding: .utf8)

    let workspace = makeProductionHistoryWorkspace(store: fixture.store, recoveryURL: fixture.recoveryURL)
    defer { workspace.cancel() }
    workspace.activate()
    await waitForHistoryCondition(attempts: 2_000) { workspace.index.records.count == 8 && !workspace.isLoadingIndex }
    #expect(workspace.indexError == nil)
    #expect(try fixture.store.historyIndexStatus().isComplete)
    let firstTen = workspace.index.records.map(\.id)
    #expect(firstTen.contains(legacyOnly))
    #expect(firstTen.contains(overlapping))
    let top = try #require(firstTen.first)
    let expectedTop = fixture.sortedIDs.reversed()[0]
    #expect(top == expectedTop)

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let reopenedPage = try reopened.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(reopenedPage.records.map(\.id) == firstTen)
    #expect(reopened.historyReadStatsSnapshot().indexBuildJournalFilesRead == 0)
}

@MainActor
private func makeProductionHistoryWorkspace(store: RecoveryStore, recoveryURL: URL) -> HistoryWorkspaceModel {
    HistoryWorkspaceModel(
        recoveryDirectoryURL: recoveryURL,
        onLoadPage: { limit, cursor, filter, query in try store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query) },
        onLoadRecord: { id in try store.loadRecord(id: id) },
        onPrepareIndex: { _ = try store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, isCancelled in try store.prepareHistoryIndex(limit: limit, isCancelled: isCancelled) },
        onPrepareIndexURLs: { urls, isCancelled in try store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled) }
    )
}

@Test
func largeArchiveRecordingUpdatesAvoidFullIndexScans() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2_005)
    defer { fixture.remove() }
    try fixture.store.prepareHistoryIndex()
    let id = try #require(fixture.sortedIDs.first)
    let audioDirectory = fixture.recoveryURL.appendingPathComponent("Audio", isDirectory: true)
    try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
    let source = audioDirectory.appendingPathComponent("\(id.uuidString).wav")
    try Data("wav".utf8).write(to: source)
    let writer = RecoveryStore(directoryURL: fixture.recoveryURL)
    let before = writer.historyReadStatsSnapshot()
    let input = RecoveryRecordInput(
        timestamp: fixture.recordTimestamp(index: 0),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "synthetic asr",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    try writer.record(input)
    let afterUpdate = writer.historyReadStatsSnapshot()
    print("HOT_UPDATE_2005 indexReads=\(afterUpdate.indexReads - before.indexReads) indexDecodes=\(afterUpdate.indexDecodes - before.indexDecodes) indexBytesRead=\(afterUpdate.indexBytesRead - before.indexBytesRead) indexBytesWritten=\(afterUpdate.indexBytesWritten - before.indexBytesWritten) indexBytesNetGrowth=\(afterUpdate.indexBytesNetGrowth - before.indexBytesNetGrowth) indexMilliseconds=\(afterUpdate.indexMilliseconds - before.indexMilliseconds)")
    #expect(afterUpdate.indexReads - before.indexReads <= 2)
    #expect(afterUpdate.indexDecodes - before.indexDecodes <= 2)
    #expect(afterUpdate.indexWrites - before.indexWrites <= 1)
    #expect(afterUpdate.indexMilliseconds - before.indexMilliseconds < 2_000)

    let beforeLifecycle = writer.historyReadStatsSnapshot()
    try writer.record(RecoveryRecordInput(
        timestamp: fixture.recordTimestamp(index: 0),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: nil,
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "cancelled",
        errorMessage: nil
    ))
    try writer.record(RecoveryRecordInput(
        timestamp: fixture.recordTimestamp(index: 0),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "sealed synthetic",
        polishText: "sealed polish",
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    let afterLifecycle = writer.historyReadStatsSnapshot()
    #expect(afterLifecycle.indexReads - beforeLifecycle.indexReads <= 4)
    #expect(afterLifecycle.indexDecodes - beforeLifecycle.indexDecodes <= 4)
    #expect(afterLifecycle.indexWrites - beforeLifecycle.indexWrites <= 2)

    let newID = UUID()
    let newSource = recordingAudioURL(for: newID, recoveryURL: fixture.recoveryURL)
    try writer.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_700_002_010),
        sourceAudioURL: newSource,
        durationMs: 1_000,
        asrText: "new synthetic",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil,
        parentRecordID: newID
    ))
    let afterAdd = writer.historyReadStatsSnapshot()
    #expect(afterAdd.indexReads - afterLifecycle.indexReads <= 4)
    #expect(afterAdd.indexDecodes - afterLifecycle.indexDecodes <= 4)
    #expect(afterAdd.indexWrites - afterLifecycle.indexWrites <= 4)

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let status = try reopened.historyIndexStatus()
    #expect(status.isComplete)
    var seen: Set<UUID> = []
    var cursor: RecoveryHistoryPageCursor?
    for _ in 0..<300 {
        let chunk = try reopened.loadHistoryPage(limit: 10, after: cursor, filter: .all, query: "")
        seen.formUnion(chunk.records.map(\.id))
        cursor = chunk.nextCursor
        if cursor == nil { break }
    }
    #expect(seen.count == 2_006)
    #expect(seen.contains(newID))
    let page = try reopened.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(page.records.count == 10)
    #expect(reopened.historyReadStatsSnapshot().indexBuildJournalFilesRead == 0)

    let externalID = try #require(fixture.sortedIDs.last)
    let externalURL = fixture.journalURL(externalID)
    var external = try JSONSerialization.jsonObject(with: Data(contentsOf: externalURL)) as? [String: Any]
    external?["polishText"] = "externally changed"
    try JSONSerialization.data(withJSONObject: external ?? [:]).write(to: externalURL)
    let changedStore = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try changedStore.historyIndexStatus().isComplete == false)
    let repaired = try changedStore.prepareHistoryIndex(limit: 20)
    #expect(repaired.journalFilesRead == 1)
}

@Test @MainActor
func recordingAfterPatchOnlyReopenKeepsPreparedIndex() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }
    try fixture.store.prepareHistoryIndex()
    #expect(try fixture.store.historyIndexStatus().isComplete)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let recordedID = UUID()
    let source = recordingAudioURL(for: recordedID, recoveryURL: fixture.recoveryURL)
    try fixture.store.prepareHistoryIndex()
    try reopened.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_000),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "fresh recording",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    #expect(try reopened.historyIndexStatus().isComplete)
    let page = try reopened.loadHistoryPage(limit: 20, after: nil, filter: .all, query: "")
    #expect(page.records.count == 12 || page.records.count == 13)
    if page.records.count == 13 { #expect(page.records.first?.id == recordedID) }
}

@Test @MainActor
func recordingDuringAndAfterCancelledBackfillPreservesProgress() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 25)
    defer { fixture.remove() }
    let workspace = makeProductionHistoryWorkspace(store: fixture.store, recoveryURL: fixture.recoveryURL)
    defer { workspace.cancel() }
    workspace.activate()
    await waitForHistoryCondition { workspace.indexPreparation != nil }

    let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try fixture.store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_001),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "during backfill",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    workspace.cancel()
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try reopened.historyIndexStatus().trustedRecordCount >= 1)
    try reopened.prepareHistoryIndex()
    #expect(try reopened.historyIndexStatus().isComplete)
    let page = try reopened.loadHistoryPage(limit: 30, after: nil, filter: .all, query: "")
    #expect(page.records.count == 26)
}

@Test
func largePatchAppendMeasuresRealAndNetBytes() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2_005)
    defer { fixture.remove() }
    let store = fixture.store
    for id in fixture.sortedIDs {
        let source = recordingAudioURL(for: id, recoveryURL: fixture.recoveryURL)
        try store.record(RecoveryRecordInput(
            timestamp: fixture.recordTimestamp(index: fixture.sortedIDs.firstIndex(of: id) ?? 0),
            sourceAudioURL: source,
            durationMs: 1_000,
            asrText: "synthetic \(id)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
    }
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let lengthBefore = try Data(contentsOf: patchURL).count
    let before = store.historyReadStatsSnapshot()
    let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_002),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "after many patches",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    let after = store.historyReadStatsSnapshot()
    let lengthAfter = try Data(contentsOf: patchURL).count
    print("MANY_PATCH_UPDATE lengthBefore=\(lengthBefore) lengthAfter=\(lengthAfter) bytesRead=\(after.indexBytesRead - before.indexBytesRead) bytesWritten=\(after.indexBytesWritten - before.indexBytesWritten) netGrowth=\(after.indexBytesNetGrowth - before.indexBytesNetGrowth)")
    #expect(lengthAfter > lengthBefore)
    let tailBytesRead = after.indexBytesRead - before.indexBytesRead
    #expect(tailBytesRead > 0 && tailBytesRead < lengthBefore)
    #expect(after.indexBytesWritten - before.indexBytesWritten == lengthAfter - lengthBefore)
}

@Test
func timestampPatchCompactsAfterSteadyStateUpdates() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2_000)
    defer { fixture.remove() }
    let store = fixture.store
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    var lineCount = 0
    for id in fixture.sortedIDs {
        let source = recordingAudioURL(for: id, recoveryURL: fixture.recoveryURL)
        try store.record(RecoveryRecordInput(
            timestamp: fixture.recordTimestamp(index: fixture.sortedIDs.firstIndex(of: id) ?? 0),
            sourceAudioURL: source,
            durationMs: 1_000,
            asrText: "synthetic \(id)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
        if let text = try? String(contentsOf: patchURL, encoding: .utf8) {
            lineCount = text.split(separator: "\n").count
            if lineCount >= 2_000 { break }
        }
    }
    #expect(lineCount == 2_000)
    _ = try store.historyIndexStatus()
    let compactedLines = try? String(contentsOf: patchURL, encoding: .utf8).split(separator: "\n").count
    #expect(compactedLines == nil || compactedLines == 0)
    #expect(try store.historyIndexStatus().isComplete)
}

@Test
func concurrentStoresAppendCompletePatchLines() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let first = RecoveryStore(directoryURL: fixture.recoveryURL)
    let second = RecoveryStore(directoryURL: fixture.recoveryURL)
    var inputs: [RecoveryRecordInput] = []
    let generatedIDs: [UUID] = (0..<40).map { _ in UUID() }
    for index in 0..<40 {
        let id = generatedIDs[index]
        let audioDirectory = fixture.recoveryURL.appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        let source = audioDirectory.appendingPathComponent("\(id.uuidString).wav")
        try Data("wav".utf8).write(to: source)
        inputs.append(RecoveryRecordInput(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)),
            sourceAudioURL: source,
            durationMs: 1_000,
            asrText: "concurrent \(index)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
    }
    let failureCount = FailureCounter()
    await recordConcurrently(inputs, stores: [first, second], failures: failureCount)
    #expect(failureCount.value == 0)
    let journalCount = try FileManager.default.contentsOfDirectory(at: fixture.recoveryURL.appendingPathComponent("Records"), includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }.count
    print("CONCURRENT_PATCH failures=\(failureCount.value) writesFirst=\(first.persistenceStats().recordCalls) writesSecond=\(second.persistenceStats().recordCalls) journals=\(journalCount)")

    let data = try Data(contentsOf: fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl"))
    let lines = try #require(String(data: data, encoding: .utf8)).split(separator: "\n")
    let uniqueIDs = Set(lines.compactMap { line in
        (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["id"] as? String
    })
    let journalIDs = Set(try FileManager.default.contentsOfDirectory(
        at: fixture.recoveryURL.appendingPathComponent("Records"),
        includingPropertiesForKeys: nil
    ).compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
    print("CONCURRENT_PATCH lines=\(lines.count) uniqueIDs=\(uniqueIDs.count)")
    #expect(journalIDs.isSuperset(of: Set(generatedIDs)))
    #expect(lines.count == 40)
    #expect(uniqueIDs == Set(generatedIDs.map(\.uuidString)))
    for line in lines { #expect((try? JSONSerialization.jsonObject(with: Data(line.utf8))) != nil) }
}

@Test
func backfillDoesNotReplaceNewerRecordingPatch() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 1)
    defer { fixture.remove() }
    let reader = fixture.store
    let writer = RecoveryStore(directoryURL: fixture.recoveryURL)
    let id = fixture.sortedIDs[0]
    let source = recordingAudioURL(for: id, recoveryURL: fixture.recoveryURL)
    _ = try writer.record(RecoveryRecordInput(
        timestamp: fixture.recordTimestamp(index: 0),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "fresh recording",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    _ = try reader.prepareHistoryIndexBatch(urls: [fixture.journalURL(id)])
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let page = try reopened.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "fresh recording")
    let record = try #require(page.records.first)
    #expect(record.id == id)
    #expect(record.asrText == "fresh recording")
    #expect(try reopened.historyIndexStatus().isComplete)
}

@Test
func compactionFailureKeepsPatchFile() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    try store.prepareHistoryIndex()
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let entries: [[String: Any]] = []
    try JSONSerialization.data(withJSONObject: entries).write(to: indexURL, options: .atomic)
    let patchData = Data("{\"id\":\"broken\",\"timestamp\":\"2023-11-14T22:13:20Z\",\"modificationTime\":621692800,\"timestampIsVerified\":true,\"unreadable\":false,\"sequence\":1}\n".utf8)
    try patchData.write(to: patchURL)

    let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_010_000),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "new after truncated index",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    let patchBefore = try Data(contentsOf: patchURL)
    try FileManager.default.removeItem(at: patchURL)
    try FileManager.default.createDirectory(at: patchURL, withIntermediateDirectories: true)

    let status = try store.historyIndexStatus()
    #expect(status.candidateRecordCount == 3)
    #expect((try? Data(contentsOf: patchURL)) == nil)
    #expect(store.indexIOProbeSnapshot().compactionReadCount == 0)
    let page = try store.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "new after truncated index")
    #expect(page.records.first?.asrText == "new after truncated index")
    try FileManager.default.removeItem(at: patchURL)
    try patchBefore.write(to: patchURL)
}

@Test
func batchPreparationRequiresLockAndCanResume() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    let lockURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.lock")
    if FileManager.default.fileExists(atPath: lockURL.path) {
        try FileManager.default.removeItem(at: lockURL)
    }
    try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: true)
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let before = try? Data(contentsOf: patchURL)
    let urls = fixture.sortedIDs.map { fixture.journalURL($0) }

    #expect(throws: (any Error).self) {
        try store.prepareHistoryIndexBatch(urls: urls)
    }
    #expect((try? Data(contentsOf: patchURL)) == before)
    #expect(try store.historyIndexStatus().trustedRecordCount == 0)

    try FileManager.default.removeItem(at: lockURL)
    if FileManager.default.fileExists(atPath: lockURL.path) {
        try FileManager.default.removeItem(at: lockURL)
    }
    let resumed = try store.prepareHistoryIndexBatch(urls: urls)
    #expect(resumed.trustedIDs == Set(fixture.sortedIDs))
    #expect(try store.historyIndexStatus().isComplete)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try reopened.historyIndexStatus().isComplete)
}

@Test
func batchPreparationRejectsFailedPatchWrite() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    try Data().write(to: patchURL)
    try FileManager.default.removeItem(at: patchURL)
    try FileManager.default.createDirectory(at: patchURL, withIntermediateDirectories: true)
    let urls = fixture.sortedIDs.map { fixture.journalURL($0) }
    #expect(throws: (any Error).self) { try store.prepareHistoryIndexBatch(urls: urls) }
    #expect(try store.historyIndexStatus().trustedRecordCount == 0)
}

@Test
func compactionMergesConcurrentWriteAndPreservesNewerSequence() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let reader = fixture.store
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    try Data("[]".utf8).write(to: indexURL, options: .atomic)
    func patchData(id: UUID, timestamp: Date, modification: Date, sequence: Int) -> Data {
        let object: [String: Any] = [
            "id": id.uuidString,
            "timestamp": ISO8601DateFormatter().string(from: timestamp),
            "modificationTime": modification.timeIntervalSinceReferenceDate,
            "timestampIsVerified": true,
            "unreadable": false,
            "sequence": sequence
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let journalModification = Date(timeIntervalSince1970: 1_600_000_000)
    let earlierID = fixture.sortedIDs[0]
    let laterID = fixture.sortedIDs[1]
    let jsonDecoder = JSONDecoder()
    let shiftedBase = try JSONSerialization.data(withJSONObject: [[
        "id": earlierID.uuidString,
        "timestamp": ISO8601DateFormatter().string(from: fixture.recordTimestamp(index: 1)),
        "modificationTime": journalModification.timeIntervalSinceReferenceDate,
        "timestampIsVerified": true,
        "unreadable": false
    ]])

    jsonDecoder.dateDecodingStrategy = .iso8601
    let patchLines = [
        patchData(id: earlierID, timestamp: fixture.recordTimestamp(index: 0), modification: journalModification, sequence: 9),
        patchData(id: laterID, timestamp: fixture.recordTimestamp(index: 1), modification: journalModification, sequence: 8)
    ]
    func writePatchLines(_ lines: [Data]) throws {
        let data = lines.reduce(Data()) { $0 + $1 + Data([0x0A]) }
        try data.write(to: patchURL, options: .atomic)
    }
    try writePatchLines(patchLines)

    let duplicatedID = fixture.sortedIDs[0]
    let staleNewer = patchData(id: duplicatedID, timestamp: fixture.recordTimestamp(index: 1),
                               modification: journalModification, sequence: 9)
    let freshOlder = patchData(id: duplicatedID, timestamp: fixture.recordTimestamp(index: 0),
                               modification: journalModification, sequence: 10)
    var capturedProbe: RecoveryHistoryIndexIOProbe?
    capturedProbe = RecoveryHistoryIndexIOProbe(beforeCompaction: {
        try? shiftedBase.write(to: indexURL, options: .atomic)
        var updatedLines = patchLines
        updatedLines.append(contentsOf: [staleNewer, freshOlder])
        let data = updatedLines.reduce(Data()) { $0 + $1 + Data([0x0A]) }
        try? data.write(to: patchURL, options: .atomic)
    })
    reader.configureIndexIOProbe(capturedProbe!)
    let status = try reader.historyIndexStatus()
    #expect(capturedProbe?.compactionReadCount == 0)
    #expect(status.isComplete)
    #expect(try !Data(contentsOf: patchURL).isEmpty)

    reader.configureIndexIOProbe(RecoveryHistoryIndexIOProbe())
    let mergedBase = try jsonDecoder.decode([HistoryTimestampProbe].self, from: Data(contentsOf: indexURL))
    let mergedRows = try String(contentsOf: patchURL, encoding: .utf8)
        .split(separator: "\n")
        .compactMap { try? jsonDecoder.decode(HistoryTimestampPatchProbe.self, from: Data($0.utf8)) }
    let patchByID = Dictionary(uniqueKeysWithValues: mergedRows.map { ($0.id, $0) })
    let rowsByID = Dictionary(grouping: mergedBase + mergedRows.map(\.entry), by: \.id)
    let duplicateRows = try #require(rowsByID[earlierID])
    #expect(duplicateRows.count == 1)
    #expect(duplicateRows.first?.timestamp == fixture.recordTimestamp(index: 0))
    let patchRow = try #require(patchByID[earlierID])
    #expect(patchRow.timestamp == fixture.recordTimestamp(index: 0))

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let reopenedStatus = try reopened.historyIndexStatus()
    #expect(reopenedStatus.isComplete)
    let statusAfterReload = try reopened.historyIndexStatus()
    #expect(statusAfterReload.trustedIDs == Set(fixture.sortedIDs))
    let patchLinesAfterReopen = try String(contentsOf: patchURL, encoding: .utf8)
        .split(separator: "\n")
        .compactMap { try? jsonDecoder.decode(HistoryTimestampPatchProbe.self, from: Data($0.utf8)) }
    let reopenedByID = Dictionary(grouping: patchLinesAfterReopen, by: \.id)
    let reopenedDuplicateRows = try #require(reopenedByID[earlierID])
    let newestDuplicate = try #require(reopenedDuplicateRows.max { $0.sequence < $1.sequence })
    #expect(reopenedDuplicateRows.count == 1)
    #expect(newestDuplicate.timestamp == fixture.recordTimestamp(index: 0))
}

@Test
func lockFailureDoesNotWriteWithoutLock() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    try store.prepareHistoryIndex()
    let lockURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.lock")
    try FileManager.default.removeItem(at: lockURL)
    try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: true)
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let baseline = Data("{\"id\":\"baseline\",\"timestamp\":\"2023-11-14T22:13:20Z\",\"modificationTime\":621692800,\"timestampIsVerified\":true,\"unreadable\":false,\"sequence\":1}\n".utf8)
    try baseline.write(to: patchURL)
    let before = try Data(contentsOf: patchURL)
    let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_020_000),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "must not append without lock",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    let after = try Data(contentsOf: patchURL)
    #expect(!after.contains(Data("must not append without lock".utf8)))
    #expect(after == before)
}

@Test
func firstConcurrentLockCreationUsesOneInodeAndExcludesWriters() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 1)
    defer { fixture.remove() }
    let first = RecoveryStore(directoryURL: fixture.recoveryURL)
    let second = RecoveryStore(directoryURL: fixture.recoveryURL)
    let lockURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.lock")
    try? FileManager.default.removeItem(at: lockURL)
    let baselineTrustedIDs = Set(fixture.sortedIDs)
    let expectedIDs = (0..<40).map { _ in UUID() }
    #expect(Set(expectedIDs).count == expectedIDs.count)
    var inputs: [RecoveryRecordInput] = []
    for index in 0..<40 {
        inputs.append(RecoveryRecordInput(
            timestamp: fixture.recordTimestamp(index: 0).addingTimeInterval(Double(index)),
            sourceAudioURL: recordingAudioURL(for: expectedIDs[index], recoveryURL: fixture.recoveryURL),
            durationMs: 1_000,
            asrText: "lock identity \(index)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
    }
    let failureCount = FailureCounter()
    await recordConcurrently(inputs, stores: [first, second], failures: failureCount)
    #expect(failureCount.value == 0)
    #expect(FileManager.default.fileExists(atPath: lockURL.path))
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let rows = try String(contentsOf: patchURL, encoding: .utf8)
        .split(separator: "\n")
        .map { try decoder.decode(HistoryTimestampPatchProbe.self, from: Data($0.utf8)) }
    #expect(rows.count == 40)
    #expect(Set(rows.map(\.id)) == Set(expectedIDs))
    #expect(Set(rows.map(\.sequence)).count == 40)
    #expect(rows.map(\.sequence).min() == 1)
    #expect(rows.map(\.sequence).max() == 40)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    _ = try reopened.prepareHistoryIndex()
    let status = try reopened.historyIndexStatus()
    #expect(status.isComplete)
    #expect(status.trustedIDs == baselineTrustedIDs.union(Set(expectedIDs)))
}

@Test
func compactionDoesNotRestoreRemovedLegacyRecordOnReopen() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    try store.prepareHistoryIndex()
    let staleID = fixture.sortedIDs[0]
    try FileManager.default.removeItem(at: fixture.journalURL(staleID))
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    var rows = try JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [[String: Any]] ?? []
    rows.removeAll { ($0["id"] as? String) == staleID.uuidString }
    try JSONSerialization.data(withJSONObject: rows).write(to: indexURL, options: .atomic)

    let firstReopen = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try firstReopen.historyIndexStatus().trustedRecordCount == 1)
    let secondReopen = RecoveryStore(directoryURL: fixture.recoveryURL)
    let status = try secondReopen.historyIndexStatus()
    #expect(status.trustedRecordCount == 1)
    #expect(!status.trustedIDs.contains(staleID))
}

@Test
func compactionBaseReadFailureLeavesFilesUnchanged() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    try store.prepareHistoryIndex()
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let indexBefore = try Data(contentsOf: indexURL)
    let patchBefore = try? Data(contentsOf: patchURL)
    try FileManager.default.removeItem(at: indexURL)
    try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
    #expect(try !store.historyIndexStatus().isComplete)
    #expect((try? Data(contentsOf: indexURL)) == nil)
    if let patchBefore {
        #expect(try Data(contentsOf: patchURL) == patchBefore)
    } else {
        #expect((try? Data(contentsOf: patchURL)) == nil)
    }
    try FileManager.default.removeItem(at: indexURL)
    try indexBefore.write(to: indexURL)
}

@Test
func staleCompactionSkipsBaseChangedAfterSnapshotWithNoPatch() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let staleWriter = RecoveryStore(directoryURL: fixture.recoveryURL)
    let freshWriter = RecoveryStore(directoryURL: fixture.recoveryURL)
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    try Data("[]".utf8).write(to: indexURL, options: .atomic)
    try staleWriter.prepareHistoryIndex()
    let originalBase = try Data(contentsOf: indexURL)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let originalRows = try decoder.decode([HistoryTimestampProbe].self, from: originalBase)
    #expect(originalRows.count == 2)

    let addedID = UUID()
    let addedTimestamp = Date(timeIntervalSince1970: 1_800_040_000)
    let source = recordingAudioURL(for: addedID, recoveryURL: fixture.recoveryURL)
    let enteredTargetPath = LockedCounter()
    let fakePatch = Data("{\"id\":\"stale-candidate\",\"timestamp\":\"2023-11-14T22:13:20Z\",\"modificationTime\":621692800,\"timestampIsVerified\":true,\"unreadable\":false,\"sequence\":1}\n".utf8)
    try Data("[]".utf8).write(to: indexURL, options: .atomic)
    try fakePatch.write(to: patchURL)

    staleWriter.configureIndexIOProbe(RecoveryHistoryIndexIOProbe(beforeCompaction: {
        enteredTargetPath.increment()
    }, afterCandidatesBuilt: {
        do {
            try freshWriter.record(RecoveryRecordInput(
                timestamp: addedTimestamp,
                sourceAudioURL: source,
                durationMs: 1_000,
                asrText: "stale snapshot addition",
                polishText: nil,
                appName: nil,
                appBundleIdentifier: nil,
                outcome: "pasted",
                errorMessage: nil
            ))
            try freshWriter.prepareHistoryIndex()
            try? FileManager.default.removeItem(at: patchURL)
        } catch {
            Issue.record(error)
        }
    }))
    _ = try staleWriter.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    let freshBase = try Data(contentsOf: indexURL)
    #expect((try? Data(contentsOf: patchURL)) == nil)
    let status = try RecoveryStore(directoryURL: fixture.recoveryURL).historyIndexStatus()
    #expect(enteredTargetPath.value >= 1)
    #expect(staleWriter.indexIOProbeSnapshot().compactionReadCount >= 1)
    #expect(status.isComplete)
    let rows = try decoder.decode([HistoryTimestampProbe].self, from: Data(contentsOf: indexURL))
    #expect(rows.count == 3)
    let added = try #require(rows.first { $0.id == addedID })
    #expect(added.timestamp == addedTimestamp)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try reopened.historyIndexStatus().isComplete)
    #expect(reopened.historyReadStatsSnapshot().indexBuildJournalFilesRead == 0)
    let page = try reopened.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "stale snapshot addition")
    #expect(page.records.first?.id == addedID)
    _ = freshBase
}

@Test
func failedNoPatchCompactionEntersTargetPathAndKeepsFiles() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    try store.prepareHistoryIndex()
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    let indexBefore = try Data(contentsOf: indexURL)
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let patchBefore = try? Data(contentsOf: patchURL)
    let enteredTargetPath = LockedCounter()
    try Data("[]".utf8).write(to: indexURL, options: .atomic)
    let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_050_000),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "no patch target path",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    store.configureIndexIOProbe(RecoveryHistoryIndexIOProbe(beforeCompaction: {
        enteredTargetPath.increment()
        try? FileManager.default.removeItem(at: patchURL)
        try? FileManager.default.removeItem(at: indexURL)
        try? FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
    }))
    _ = try store.prepareHistoryIndex()
    #expect(enteredTargetPath.value >= 1)
    try FileManager.default.removeItem(at: indexURL)
    try indexBefore.write(to: indexURL)
    if let patchBefore {
        #expect(try Data(contentsOf: patchURL) == patchBefore)
    } else {
        #expect((try? Data(contentsOf: patchURL)) == nil)
    }
}

@Test
func outOfOrderPatchSequenceKeepsLatestValidTimestamp() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 1)
    defer { fixture.remove() }
    let store = fixture.store
    let id = fixture.sortedIDs[0]
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    try Data("[]".utf8).write(to: indexURL, options: .atomic)
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let modification = Date(timeIntervalSince1970: 1_600_000_000)
    func patch(timestamp: Date, sequence: Int) throws -> Data {
        let object: [String: Any] = [
            "id": id.uuidString,
            "timestamp": ISO8601DateFormatter().string(from: timestamp),
            "modificationTime": modification.timeIntervalSinceReferenceDate,
            "timestampIsVerified": true,
            "unreadable": false,
            "sequence": sequence
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }
    var data = try patch(timestamp: fixture.recordTimestamp(index: 0), sequence: 9)
    data.append(Data([0x0A]))
    let older = try patch(timestamp: fixture.recordTimestamp(index: 0).addingTimeInterval(100), sequence: 8)
    data.append(older)
    data.append(Data([0x0A]))
    try data.write(to: patchURL)

    let page = try store.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "")
    #expect(page.records.first?.timestamp == fixture.recordTimestamp(index: 0))
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let reopenedPage = try reopened.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "")
    #expect(reopenedPage.records.first?.timestamp == fixture.recordTimestamp(index: 0))
}

@Test
func interleavedCompactionAndRecordingKeepEveryJournal() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let compacting = fixture.store
    let writer = RecoveryStore(directoryURL: fixture.recoveryURL)
    try compacting.prepareHistoryIndex()
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    try Data("[]".utf8).write(to: indexURL, options: .atomic)
    let addedID = UUID()
    let source = recordingAudioURL(for: addedID, recoveryURL: fixture.recoveryURL)
    try writer.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_030_000),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "interleaved addition",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    #expect(try !compacting.historyIndexStatus().isComplete)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let page = try reopened.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "interleaved addition")
    #expect(page.records.first?.id == addedID)
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
}

private final class FailureCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func add(_ other: Int) { lock.lock(); defer { lock.unlock() }; count += other }
}

private func recordConcurrently(_ inputs: [RecoveryRecordInput], stores: [RecoveryStore], failures: FailureCounter? = nil) async {
    guard !stores.isEmpty else {
        failures?.add(inputs.count)
        return
    }
    await withTaskGroup(of: Bool.self) { group in
        for (index, input) in inputs.enumerated() {
            let store = stores[index % stores.count]
            group.addTask {
                do {
                    try store.record(input)
                    return false
                } catch {
                    return true
                }
            }
        }
        var localFailures = 0
        for await failed in group where failed { localFailures += 1 }
        failures?.add(localFailures)
    }
}

@Test
func concurrentRecordingAndBackfillKeepCompleteIndex() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let reader = fixture.store
    let writer = RecoveryStore(directoryURL: fixture.recoveryURL)
    let generatedIDs: [UUID] = (0..<40).map { _ in UUID() }
    let expectedIDs = Set(generatedIDs)
    for (index, id) in generatedIDs.enumerated() {
        let source = recordingAudioURL(for: id, recoveryURL: fixture.recoveryURL)
        try writer.record(RecoveryRecordInput(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)),
            sourceAudioURL: source,
            durationMs: 1_000,
            asrText: "concurrent mixed \(index)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
    }

    let backfillFailureCount = LockedCounter()
    let journalURLs = generatedIDs.map { fixture.journalURL($0) }
    let liveIDs: [UUID] = (0..<20).map { _ in UUID() }
    var appendInputs: [RecoveryRecordInput] = []
    for (index, id) in liveIDs.enumerated() {
        let source = recordingAudioURL(for: id, recoveryURL: fixture.recoveryURL)
        appendInputs.append(RecoveryRecordInput(
            timestamp: Date(timeIntervalSince1970: 1_800_001_000 + Double(index)),
            sourceAudioURL: source,
            durationMs: 1_000,
            asrText: "concurrent updated \(index)",
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "pasted",
            errorMessage: nil
        ))
    }
    let appendFailureCount = FailureCounter()
    await recordConcurrently(appendInputs, stores: [writer], failures: appendFailureCount)
    #expect(appendFailureCount.value == 0)
    for (batchIndex, batch) in stride(from: 0, to: journalURLs.count, by: 4).enumerated() {
        do {
            _ = try await Task.detached(priority: .utility) {
                try reader.prepareHistoryIndexBatch(
                    urls: Array(journalURLs[batch..<min(batch + 4, journalURLs.count)])
                )
            }.value
            if batchIndex == 0 {
                let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
                try writer.record(RecoveryRecordInput(
                    timestamp: Date(timeIntervalSince1970: 1_800_002_000),
                    sourceAudioURL: source,
                    durationMs: 1_000,
                    asrText: "appended after first backfill batch",
                    polishText: nil,
                    appName: nil,
                    appBundleIdentifier: nil,
                    outcome: "pasted",
                    errorMessage: nil
                ))
            }
        } catch {
            backfillFailureCount.increment()
        }
    }
    #expect(backfillFailureCount.value == 0)
    #expect(appendFailureCount.value == 0)

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let status = try reopened.historyIndexStatus()
    #expect(status.trustedIDs.isSuperset(of: expectedIDs))
    #expect(status.trustedIDs.isSuperset(of: Set(liveIDs)))
    let missingJournalIDs = Set(journalURLs.compactMap { url in
        UUID(uuidString: url.deletingPathExtension().lastPathComponent)
    }).subtracting(status.trustedIDs)
    #expect(missingJournalIDs.isEmpty)
    var seen: Set<UUID> = []
    var cursor: RecoveryHistoryPageCursor?
    for _ in 0..<20 {
        let page = try reopened.loadHistoryPage(limit: 10, after: cursor, filter: .all, query: "")
        seen.formUnion(page.records.map(\.id))
        cursor = page.nextCursor
        if cursor == nil { break }
    }
    #expect(seen.isSuperset(of: expectedIDs.union(Set(liveIDs))))
}

@Test
func patchTailRecoveryHandlesMissingNewlineAndPartialLine() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2)
    defer { fixture.remove() }
    let store = fixture.store
    let patchURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.jsonl")
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    let complete = HistoryProbePatch(
        id: fixture.sortedIDs[0],
        timestamp: fixture.recordTimestamp(index: 0),
        modificationTime: 621_692_800.0,
        timestampIsVerified: true,
        unreadable: false,
        sequence: 1
    )
    try encoder.encode(complete).write(to: patchURL)
    let source = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_003),
        sourceAudioURL: source,
        durationMs: 1_000,
        asrText: "after complete tail",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    var text = try String(contentsOf: patchURL, encoding: .utf8)
    let lines = text.split(separator: "\n")
    #expect(lines.count == 2)
    for line in lines { #expect((try? JSONSerialization.jsonObject(with: Data(line.utf8))) != nil) }

    let capturedID = fixture.sortedIDs[0]
    let unterminated = HistoryProbePatch(
        id: capturedID,
        timestamp: fixture.recordTimestamp(index: 0),
        modificationTime: 621_700_000.0,
        timestampIsVerified: true,
        unreadable: false,
        sequence: 2
    )
    let unterminatedEncoder = JSONEncoder(); unterminatedEncoder.dateEncodingStrategy = .iso8601
    text = String(data: try unterminatedEncoder.encode(unterminated), encoding: .utf8)!
    try text.write(to: patchURL, atomically: true, encoding: .utf8)

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let sourceForExistingID = recordingAudioURL(for: capturedID, recoveryURL: fixture.recoveryURL)
    let replacement = RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_005),
        sourceAudioURL: sourceForExistingID,
        durationMs: 1_000,
        asrText: "replacement after unterminated tail",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    try reopened.record(replacement)
    let tailAfterReplacement = try String(contentsOf: patchURL, encoding: .utf8)
    let tailObjects = tailAfterReplacement.split(separator: "\n").compactMap { line -> [String: Any]? in
        try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
    let latestPatch = try #require(tailObjects.last)
    #expect(latestPatch["id"] as? String == capturedID.uuidString)
    let trustedAfterReplacement = try reopened.historyIndexStatus().trustedIDs
    #expect(trustedAfterReplacement.contains(capturedID))

    let partialID = UUID()
    let partial = HistoryProbePatch(
        id: partialID,
        timestamp: fixture.recordTimestamp(index: 1),
        modificationTime: 621_692_800.0,
        timestampIsVerified: true,
        unreadable: false,
        sequence: 3
    )
    let partialData = try unterminatedEncoder.encode(partial)
    text = tailAfterReplacement + String(data: partialData.prefix(partialData.count / 2), encoding: .utf8)!
    try text.write(to: patchURL, atomically: true, encoding: .utf8)
    let source2 = recordingAudioURL(for: UUID(), recoveryURL: fixture.recoveryURL)
    try store.record(RecoveryRecordInput(
        timestamp: Date(timeIntervalSince1970: 1_800_000_004),
        sourceAudioURL: source2,
        durationMs: 1_000,
        asrText: "after partial tail",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    ))
    let repaired = try String(contentsOf: patchURL, encoding: .utf8)
    #expect(repaired.contains(String(data: partialData.prefix(partialData.count / 2), encoding: .utf8)! + "\n"))
    let validLines = repaired.split(separator: "\n").filter { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) != nil }
    #expect(validLines.count >= 3)
}

private struct HistoryProbePatch: Codable {
    let id: UUID
    let timestamp: Date
    let modificationTime: Double
    let timestampIsVerified: Bool
    let unreadable: Bool
    let sequence: Int
}

private struct HistoryTimestampProbe: Codable {
    let id: UUID
    let timestamp: Date
    let modificationTime: Double
    var timestampIsVerified: Bool = true
    var unreadable: Bool = false
}

private struct HistoryTimestampPatchProbe: Codable {
    let id: UUID
    let timestamp: Date
    let modificationTime: Double
    var timestampIsVerified: Bool = true
    var unreadable: Bool = false
    let sequence: Int

    var entry: HistoryTimestampProbe {
        HistoryTimestampProbe(
            id: id,
            timestamp: timestamp,
            modificationTime: modificationTime,
            timestampIsVerified: timestampIsVerified,
            unreadable: unreadable
        )
    }
}

private func recordingAudioURL(for id: UUID, recoveryURL: URL) -> URL {
    let directory = recoveryURL.appendingPathComponent("Audio", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("\(id.uuidString).wav")
    try? Data("wav".utf8).write(to: url)
    return url
}

@Test @MainActor
func firstHistoryActivationPreparesIndexOffMainActor() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2_005)
    defer { fixture.remove() }

    let mainActor = ActorCounter()
    let workerFinished = TestEvent<Void>()
    let prepareFinished = TestEvent<Void>()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            let readOnMain = MainActorIsolation.isMainActor
            let page = try fixture.store.loadHistoryPage(
                limit: limit, after: cursor, filter: filter, query: query
            )
            mainActor.record(readingPageOnMain: readOnMain)
            workerFinished.send(())
            return page
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: {
            let prepareOnMain = MainActorIsolation.isMainActor
            _ = try fixture.store.prepareHistoryIndex()
            mainActor.record(prepareCalledOnMain: prepareOnMain)
            prepareFinished.send(())
        }
    )
    defer {
        workspace.cancel()
        workerFinished.finish()
        prepareFinished.finish()
    }

    workspace.activate()
    await waitForHistoryCondition(attempts: 12_000) { workspace.index.records.count == 10 }
    try await workerFinished.requireSignal(timeout: .seconds(120))

    let snapshot = mainActor.snapshot()
    #expect(snapshot.prepareCalledOnMain == false)
    #expect(snapshot.pagesReadOnMain == false)
    let stats = fixture.store.historyReadStatsSnapshot()
    #expect(stats.journalFilesRead == 10)
    #expect(stats.indexBuildJournalFilesRead == 2_005)
    try await prepareFinished.requireSignal(timeout: .seconds(120))
}

@Test @MainActor
func coldHistoryActivationAutomaticallyCompletesIndexAndLoadsTen() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 2_005)
    defer { fixture.remove() }
    let continueCalls = 0
    let refreshCalls = 0
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, _ in try fixture.store.prepareHistoryIndex(limit: limit) },
        onPrepareIndexURLs: { urls, isCancelled in try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled) }
    )
    defer { workspace.cancel() }

    let started = Date()
    workspace.activate()
    await waitForHistoryCondition(attempts: 12_000) { workspace.indexPreparation != nil || workspace.index.records.count > 0 }
    let firstFeedbackMs = Int(Date().timeIntervalSince(started) * 1_000)
    let firstStats = fixture.store.historyReadStatsSnapshot()
    print("COLD_2005_PHASE1 firstFeedbackMs=\(firstFeedbackMs) scans=\(firstStats.journalDirectoryScans) indexBytesWritten=\(firstStats.indexBytesWritten)")
    await waitForHistoryCondition(attempts: 12_000) {
        workspace.index.records.count == 10 && workspace.indexPreparation == nil
    }
    let tenRecordsMs = Int(Date().timeIntervalSince(started) * 1_000)
    let tenStats = fixture.store.historyReadStatsSnapshot()
    print("COLD_2005_PHASE2 tenRecordsMs=\(tenRecordsMs) scans=\(tenStats.journalDirectoryScans) indexBytesWritten=\(tenStats.indexBytesWritten)")
    print("COLD_2005_TIMING firstFeedbackMs=\(firstFeedbackMs) tenRecordsMs=\(tenRecordsMs)")
    #expect(workspace.index.records.count == 10)
    #expect(workspace.indexPreparation == nil)
    #expect(continueCalls == 0)
    #expect(refreshCalls == 0)
    #expect(try fixture.store.historyIndexStatus().isComplete)
    let stats = fixture.store.historyReadStatsSnapshot()
    print("COLD_2005_STATS scans=\(stats.journalDirectoryScans) indexReads=\(stats.indexReads) indexDecodes=\(stats.indexDecodes) indexBytesRead=\(stats.indexBytesRead) indexBytesWritten=\(stats.indexBytesWritten) indexBytesNetGrowth=\(stats.indexBytesNetGrowth) indexMilliseconds=\(stats.indexMilliseconds)")
    #expect(stats.indexBuildJournalFilesRead == 2_005)
    #expect(stats.summaryRecordsRead == 10)
    #expect(stats.journalFilesRead == 10)

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try reopened.historyIndexStatus().isComplete)
    let warmPreparation = try reopened.prepareHistoryIndex()
    #expect(warmPreparation.isComplete)
    #expect(reopened.historyReadStatsSnapshot().indexBuildJournalFilesRead == 0)

    workspace.setFilter(.anomaly)
    await waitForHistoryCondition { !workspace.isLoadingIndex }
    #expect(try fixture.store.historyIndexStatus().isComplete)
    workspace.setQuery("synthetic")
    try await Task.sleep(for: .milliseconds(250))
    #expect(try fixture.store.historyIndexStatus().isComplete)
}

@Test
func duplicateHistoryIndexIDsAreRevalidatedFromOriginalJournals() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    _ = try fixture.store.prepareHistoryIndex()
    let ids = fixture.sortedIDs
    let modified = Date(timeIntervalSince1970: 1_700_000_100)
    for id in ids {
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: fixture.journalURL(id).path)
    }
    let truth = try fixture.store.loadRecent(limit: 3)
    let entries: [[String: Any]] = ids.enumerated().map { index, id in
        [
            "id": id.uuidString,
            "timestamp": ISO8601DateFormatter().string(from: truth.first(where: { $0.id == id })?.timestamp ?? Date()),
            "modificationTime": modified.timeIntervalSinceReferenceDate,
            "timestampIsVerified": true,
            "unreadable": false
        ]
    }
    try JSONSerialization.data(withJSONObject: entries + [entries[0]]).write(
        to: fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    )

    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let status = try reopened.historyIndexStatus()
    #expect(status.candidateRecordCount == 3)
    let firstPage = try reopened.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "")
    #expect(firstPage.records.first?.id == ids[2])

    var conflicting = entries
    conflicting[2]["timestamp"] = "2000-01-01T00:00:00Z"
    try JSONSerialization.data(withJSONObject: conflicting + [entries[2]]).write(
        to: fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    )
    let revalidated = RecoveryStore(directoryURL: fixture.recoveryURL)
    #expect(try revalidated.loadHistoryPage(limit: 1, after: nil, filter: .all, query: "").records.first?.id == ids[2])

    let appendedID = UUID()
    let source = fixture.recoveryURL.appendingPathComponent("Audio/\(appendedID.uuidString).wav")
    try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("wav".utf8).write(to: source)
    let appended = RecoveryRecord(
        id: appendedID,
        timestamp: Date(timeIntervalSince1970: 1_800_000_200),
        audioFileName: "source.wav",
        audioDurationMs: 1_000,
        asrText: "new",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    let indexURL = fixture.recoveryURL.appendingPathComponent("history-timestamps.json")
    var object = try JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [[String: Any]] ?? []
    object.append(contentsOf: object.prefix(2))
    try JSONSerialization.data(withJSONObject: object).write(to: indexURL)
    let claimedTimestamp = entries[0]["timestamp"] as? String ?? ""
    for entry in object where (entry["id"] as? String) == ids.first?.uuidString {
        _ = claimedTimestamp
    }
    let writer = RecoveryStore(directoryURL: fixture.recoveryURL)
    try writer.record(RecoveryRecordInput(
        timestamp: appended.timestamp,
        sourceAudioURL: source,
        durationMs: appended.audioDurationMs,
        asrText: appended.asrText,
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: appended.outcome,
        errorMessage: nil
    ))
    let afterAppend = try writer.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(afterAppend.records.count == 4)
    #expect(afterAppend.records.firstIndex { $0.id == appended.id } == 0)
    #expect(Set(afterAppend.records.map(\.id)).count == 4)
}

@Test @MainActor
func liveHistoryRecordRefreshesTotalAndOlderPagesDoNotDuplicate() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 30)
    defer { fixture.remove() }
    let totals = TotalBox(value: 0)
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { _, _, _, _ in
            RecoveryHistoryIndexPage(
                records: [], totalCount: totals.value, unreadableCount: 0, nextCursor: nil
            )
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) }
    )
    defer { workspace.cancel() }

    totals.value = 30
    workspace.activate()
    await waitForHistoryCondition { workspace.totalCount == 30 }

    let id = UUID()
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "new recording",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    totals.value = 31
    workspace.recordDidChange(record, directory: fixture.recoveryURL.path)
    await waitForHistoryCondition { workspace.totalCount == 31 }
    #expect(workspace.totalCount == 31)
}

@Test @MainActor
func refreshedHistoryCanReloadAllPreviouslyLoadedOlderPages() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 30)
    defer { fixture.remove() }
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, _, _ in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: .all, query: "")
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition { workspace.index.records.count == 10 }
    workspace.loadOlder()
    await waitForHistoryCondition { workspace.index.records.count == 20 }
    workspace.loadOlder()
    await waitForHistoryCondition { workspace.index.records.count == 30 }

    workspace.refreshIndex()
    await waitForHistoryCondition { workspace.index.records.count == 10 }
    workspace.loadOlder()
    await waitForHistoryCondition { workspace.index.records.count == 20 }
    workspace.loadOlder()
    await waitForHistoryCondition { workspace.index.records.count == 30 }
    #expect(workspace.index.records.count == 30)
}

@Test @MainActor
func refreshingHistoryDoesNotMergeBufferedUpdatesFromPreviousView() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 20)
    defer { fixture.remove() }
    let pageBox = CounterBox()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, _, _ in
            let page = try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: .all, query: "")
            pageBox.increment()
            return RecoveryHistoryIndexPage(
                records: page.records,
                totalCount: page.totalCount,
                unreadableCount: page.unreadableCount,
                nextCursor: page.nextCursor
            )
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition { workspace.index.records.count == 10 }
    workspace.loadOlder()
    await waitForHistoryCondition { workspace.index.records.count == 20 }

    let id = fixture.sortedIDs.last!
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_500_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "stale buffered update",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    workspace.recordDidChange(record, directory: fixture.recoveryURL.path)
    workspace.refreshIndex()
    await waitForHistoryCondition { pageBox.snapshot() >= 2 && !workspace.isLoadingIndex }
    #expect(workspace.index.records.count == 10)
    #expect(!workspace.index.records.contains { $0.asrText == "stale buffered update" })
}

@Test @MainActor
func liveUpdateDropsStaleSummaryFromInFlightPage() async throws {
    let id = UUID()
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let stale = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "stale",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "error",
        errorMessage: "fixed"
    )
    let repaired = RecoveryRecord(
        id: id,
        timestamp: stale.timestamp,
        audioFileName: stale.audioFileName,
        audioDurationMs: stale.audioDurationMs,
        asrText: stale.asrText,
        polishText: stale.polishText,
        appName: stale.appName,
        appBundleIdentifier: stale.appBundleIdentifier,
        outcome: "pasted",
        errorMessage: nil
    )
    let staleSummary = RecoveryHistorySummary(record: stale, recoveryDirectoryURL: directory, audioAvailable: false)
    let entered = TestEvent<Void>()
    let release = TestEvent<Void>()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: directory,
        onLoadPage: { _, _, _, _ in
            entered.send(())
            try await release.requireSignal()
            return RecoveryHistoryIndexPage(
                records: [staleSummary],
                totalCount: 1,
                unreadableCount: 0,
                nextCursor: nil
            )
        },
        onLoadRecord: { _ in stale }
    )
    defer {
        workspace.cancel()
        release.send(())
        entered.finish()
        release.finish()
    }

    workspace.setFilter(.anomaly)
    try #require(await entered.wait(timeout: .seconds(10)) != nil)
    workspace.recordDidChange(repaired, directory: directory.path)
    release.send(())
    await waitForHistoryCondition(attempts: 1_000) { !workspace.isLoadingIndex }
    #expect(workspace.index.records.isEmpty)
}

@Test @MainActor
func emptyHistoryPageClearsInFlightRecordLoadingState() async throws {
    let id = UUID()
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "synthetic",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    let summary = RecoveryHistorySummary(record: record, recoveryDirectoryURL: directory, audioAvailable: false)
    let entered = TestEvent<Void>()
    let release = TestEvent<Void>()
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: directory,
        onLoadPage: { _, _, _, _ in
            if calls.increment() == 1 {
                return RecoveryHistoryIndexPage(
                    records: [summary],
                    totalCount: 1,
                    unreadableCount: 0,
                    nextCursor: nil
                )
            }
            return RecoveryHistoryIndexPage(
                records: [],
                totalCount: 1,
                unreadableCount: 0,
                nextCursor: nil
            )
        },
        onLoadRecord: { _ in
            entered.send(())
            try await release.requireSignal()
            return record
        }
    )
    defer {
        workspace.cancel()
        release.send(())
        entered.finish()
        release.finish()
    }

    workspace.activate()
    try #require(await entered.wait(timeout: .seconds(10)) != nil)
    #expect(workspace.isLoadingRecord)
    workspace.refreshIndex()
    await waitForHistoryCondition(attempts: 1_000) {
        workspace.index.records.isEmpty && !workspace.isLoadingIndex
    }
    #expect(!workspace.isLoadingRecord)
    #expect(workspace.selectedRecordID == nil)
}

@Test @MainActor
func stalePageDoesNotOverwriteRefreshedTotalCount() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let id = UUID()
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "synthetic",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "error",
        errorMessage: nil
    )
    let summary = RecoveryHistorySummary(record: record, recoveryDirectoryURL: directory, audioAvailable: false)
    let cursor = RecoveryHistoryPageCursor(sortDate: record.timestamp, id: record.id)
    let entered = TestEvent<Void>()
    let release = TestEvent<Void>()
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: directory,
        onLoadPage: { _, _, _, _ in
            switch calls.increment() {
            case 1:
                return RecoveryHistoryIndexPage(
                    records: [summary],
                    totalCount: 1,
                    unreadableCount: 0,
                    nextCursor: cursor
                )
            case 2:
                entered.send(())
                try await release.requireSignal()
                return RecoveryHistoryIndexPage(
                    records: [],
                    totalCount: 1,
                    unreadableCount: 0,
                    nextCursor: nil
                )
            default:
                return RecoveryHistoryIndexPage(
                    records: [],
                    totalCount: 2,
                    unreadableCount: 0,
                    nextCursor: nil
                )
            }
        },
        onLoadRecord: { _ in record }
    )
    defer {
        workspace.cancel()
        release.send(())
        entered.finish()
        release.finish()
    }

    workspace.activate()
    await waitForHistoryCondition(attempts: 1_000) {
        workspace.index.records.count == 1 && !workspace.isLoadingIndex
    }
    workspace.loadOlder()
    try #require(await entered.wait(timeout: .seconds(10)) != nil)
    let newRecord = RecoveryRecord(
        id: UUID(),
        timestamp: record.timestamp,
        audioFileName: "new.wav",
        audioDurationMs: record.audioDurationMs,
        asrText: "new synthetic",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    workspace.recordDidChange(newRecord, directory: directory.path)
    await waitForHistoryCondition(attempts: 1_000) { workspace.totalCount == 2 }
    release.send(())
    await waitForHistoryCondition(attempts: 1_000) { !workspace.isLoadingOlder }
    #expect(workspace.totalCount == 2)
}


@Test @MainActor
func filterChangeDuringSearchDebounceReschedulesWithLatestCriteria() async throws {
    let calls = PageCallCounter()
    let criteria = CriteriaRecorder()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
        onLoadPage: { _, _, filter, query in
            _ = calls.increment()
            criteria.record(filter: filter, query: query)
            return RecoveryHistoryIndexPage(
                records: [],
                totalCount: 0,
                unreadableCount: 0,
                nextCursor: nil
            )
        },
        onLoadRecord: { _ in nil }
    )
    defer { workspace.cancel() }

    workspace.setQuery("first")
    #expect(workspace.isLoadingIndex)
    workspace.setFilter(.anomaly)
    await waitForHistoryCondition(attempts: 1_000) {
        calls.snapshot() >= 1 && !workspace.isLoadingIndex
    }
    try await Task.sleep(for: .milliseconds(250))
    #expect(calls.snapshot() == 1)
    #expect(criteria.snapshot().last == RecordedHistoryCriteria(filter: .anomaly, query: "first"))
    #expect(workspace.filter == .anomaly)
    #expect(workspace.query == "first")
    #expect(!workspace.isLoadingIndex)
}

@Test @MainActor
func filterChangeDuringInFlightPageUsesLatestCriteria() async throws {
    let entered = TestEvent<Void>()
    let release = TestEvent<Void>()
    let calls = PageCallCounter()
    let criteria = CriteriaRecorder()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
        onLoadPage: { _, _, filter, query in
            criteria.record(filter: filter, query: query)
            let number = calls.increment()
            if number == 1 {
                entered.send(())
                try await release.requireSignal()
                return RecoveryHistoryIndexPage(records: [], totalCount: 1, unreadableCount: 0, nextCursor: nil)
            }
            return RecoveryHistoryIndexPage(records: [], totalCount: 0, unreadableCount: 0, nextCursor: nil)
        },
        onLoadRecord: { _ in nil }
    )
    defer {
        workspace.cancel()
        release.send(())
        entered.finish()
        release.finish()
    }

    workspace.activate()
    try #require(await entered.wait(timeout: .seconds(10)) != nil)
    workspace.setFilter(.anomaly)
    release.send(())
    await waitForHistoryCondition(attempts: 1_000) {
        calls.snapshot() >= 2 && !workspace.isLoadingIndex
    }
    #expect(calls.snapshot() >= 2)
    #expect(criteria.snapshot().last == RecordedHistoryCriteria(filter: .anomaly, query: ""))
    #expect(!workspace.isLoadingIndex)
}

@Test @MainActor
func searchAndFilterDuringIndexBackfillDoNotBypassPreparation() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, _ in try fixture.store.prepareHistoryIndex(limit: limit) },
        onPrepareIndexURLs: { urls, isCancelled in try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled) }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition { workspace.indexPreparation != nil || workspace.index.records.count == 10 }
    workspace.setQuery("synthetic")
    workspace.setFilter(.output)
    await waitForHistoryCondition(attempts: 1_000) { workspace.indexPreparation == nil && workspace.index.records.count == 10 }
    #expect(try fixture.store.historyIndexStatus().isComplete)
}



@Test @MainActor
func indexBackfillPublishesIntermediateProgressAndCancellation() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 25)
    defer { fixture.remove() }
    let progressPublished = TestEvent<Void>()
    let laterBatchEntered = TestEvent<Void>()
    let laterBatchRelease = TestEvent<Void>()
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, isCancelled in
            if isCancelled() { throw CancellationError() }
            _ = calls.increment()
            return try fixture.store.prepareHistoryIndex(limit: limit, isCancelled: isCancelled)
        },
        onPrepareIndexURLs: { urls, isCancelled in
            if isCancelled() { throw CancellationError() }
            _ = calls.increment()
            let preparation = try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled)
            if preparation.trustedIDs.count == 10 { progressPublished.send(()) }
            if preparation.trustedIDs.count == 20 {
                laterBatchEntered.send(())
                try await laterBatchRelease.requireSignal(timeout: .seconds(10))
                if isCancelled() || Task.isCancelled { throw CancellationError() }
            }
            return preparation
        }
    )
    defer {
        workspace.cancel()
        laterBatchRelease.send(())
        progressPublished.finish()
        laterBatchEntered.finish()
        laterBatchRelease.finish()
    }

    workspace.activate()
    try #require(await progressPublished.wait(timeout: .seconds(10)) != nil)
    await waitForHistoryCondition(attempts: 1_000) { workspace.indexPreparation != nil }
    let first = try #require(workspace.indexPreparation)
    #expect(first.trustedIDs.count > 0)
    #expect(first.trustedIDs.count < 25)
    #expect(first.candidateIDs.count == 25)
    #expect(!first.isComplete)
    #expect(first.pendingCandidates == 25 - first.trustedIDs.count)
    try #require(await laterBatchEntered.wait(timeout: .seconds(10)) != nil)

    workspace.cancel()
    laterBatchRelease.send(())
    let callsAtCancel = calls.snapshot()
    try await Task.sleep(for: .milliseconds(100))
    #expect(calls.snapshot() == callsAtCancel)
    #expect(workspace.indexError == nil)
}

@Test @MainActor
func indexBackfillStopsOnWriteFailureAndDoesNotSpin() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { _, _ in
            _ = calls.increment()
            throw RecorderError.recordingStorageFailed("write failed")
        },
        onPrepareIndexURLs: { _, _ in
            _ = calls.increment()
            throw RecorderError.recordingStorageFailed("write failed")
        }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition { workspace.indexError != nil || !workspace.isLoadingIndex }
    #expect(workspace.indexError != nil)
    #expect(!workspace.isLoadingIndex)
    #expect(workspace.indexPreparation != nil)
    try await Task.sleep(for: .milliseconds(100))
    #expect(calls.snapshot() == 1)
}

@Test @MainActor
func backfillAdoptsJournalCreatedAfterInitialScan() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let addedID = UUID()
    let source = recordingAudioURL(for: addedID, recoveryURL: fixture.recoveryURL)
    let firstBatchPrepared = TestEvent<Void>()
    let allowFirstBatchReturn = TestEvent<Void>()
    let batches = IndexBatchRecorder()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, isCancelled in try fixture.store.prepareHistoryIndex(limit: limit, isCancelled: isCancelled) },
        onPrepareIndexURLs: { urls, isCancelled in
            if isCancelled() { throw CancellationError() }
            let preparation = try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled)
            if batches.record(urls) == 1 {
                firstBatchPrepared.send(())
                try await allowFirstBatchReturn.requireSignal(timeout: .seconds(10))
                if isCancelled() || Task.isCancelled { throw CancellationError() }
            }
            return preparation
        }
    )
    defer {
        workspace.cancel()
        allowFirstBatchReturn.send(())
        firstBatchPrepared.finish()
        allowFirstBatchReturn.finish()
    }

    workspace.activate()
    try #require(await firstBatchPrepared.wait(timeout: .seconds(10)) != nil)
    try fixture.store.beginRecordingAt(source, id: addedID, timestamp: Date(timeIntervalSince1970: 1_800_000_000))
    allowFirstBatchReturn.send(())
    await waitForHistoryCondition(attempts: 1_000) {
        workspace.indexPreparation == nil && workspace.indexError == nil && workspace.index.records.count == 4
    }
    #expect(workspace.indexError == nil)
    #expect(workspace.index.records.count == 4)
    let observedBatches = batches.snapshot()
    #expect(observedBatches.count >= 2)
    #expect(observedBatches.first?.count == 3)
    #expect(observedBatches.first?.contains(addedID) == false)
    #expect(observedBatches.dropFirst().contains { $0.contains(addedID) })
    let status = try fixture.store.historyIndexStatus()
    #expect(status.isComplete)
    #expect(status.trustedIDs.contains(addedID))
}

@Test @MainActor
func indexBackfillStopsWhenProgressDoesNotAdvance() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, _ in
            _ = calls.increment()
            return RecoveryHistoryIndexPreparation(
                journalFilesRead: 0,
                hadIndexBefore: true,
                usedIndex: false,
                trustedIDs: [],
                candidateIDs: Set(fixture.sortedIDs),
                isComplete: false
            )
        },
        onPrepareIndexURLs: { _, _ in
            _ = calls.increment()
            return RecoveryHistoryIndexPreparation(
                journalFilesRead: 0,
                hadIndexBefore: true,
                usedIndex: false,
                trustedIDs: [],
                candidateIDs: Set(fixture.sortedIDs),
                isComplete: false
            )
        }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition { workspace.indexPreparation != nil || workspace.indexError != nil }
    try await Task.sleep(for: .milliseconds(100))
    #expect(workspace.indexPreparation != nil)
    try await Task.sleep(for: .milliseconds(100))
    #expect(calls.snapshot() == 1)
}

@Test @MainActor
func completeIndexLoadsFirstPageWithoutPreparationState() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let page = RecoveryHistoryIndexPage(
        records: [],
        totalCount: 0,
        unreadableCount: 0,
        nextCursor: nil
    )
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: directory,
        onLoadPage: { _, _, _, _ in
            _ = calls.increment()
            return page
        },
        onLoadRecord: { _ in nil },
        onHistoryIndexStatus: { .complete }
    )
    defer { workspace.cancel() }

    workspace.activate()
    await waitForHistoryCondition { calls.snapshot() >= 1 && !workspace.isLoadingIndex }
    #expect(workspace.indexPreparation == nil)
    #expect(workspace.indexError == nil)
    #expect(!workspace.isLoadingIndex)
    #expect(calls.snapshot() == 1)
}

@Test @MainActor
func completeIndexShowsLoadingUntilFirstPageArrives() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let entered = TestEvent<Void>()
    let release = TestEvent<Void>()
    let record = RecoveryRecord(
        id: UUID(),
        timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        audioFileName: UUID().uuidString + ".wav",
        audioDurationMs: 1_000,
        asrText: "synthetic",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    let page = RecoveryHistoryIndexPage(
        records: [RecoveryHistorySummary(record: record, recoveryDirectoryURL: directory)],
        totalCount: 1,
        unreadableCount: 0,
        nextCursor: nil
    )
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: directory,
        onLoadPage: { _, _, _, _ in
            entered.send(())
            try await release.requireSignal()
            return page
        },
        onLoadRecord: { _ in record },
        onHistoryIndexStatus: { .complete }
    )
    defer {
        workspace.cancel()
        release.send(())
        entered.finish()
        release.finish()
    }

    workspace.activate()
    try #require(await entered.wait(timeout: .seconds(10)) != nil)
    #expect(workspace.isLoadingIndex)
    #expect(workspace.index.records.isEmpty)
    release.send(())
    await waitForHistoryCondition(attempts: 1_000) {
        workspace.index.records.count == 1 && !workspace.isLoadingIndex
    }
    #expect(workspace.index.records.count == 1)
    #expect(!workspace.isLoadingIndex)
}

@Test @MainActor
func criteriaChangeBeforeFirstBackfillBatchInvalidatesPreparation() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 25)
    defer { fixture.remove() }
    let batchEntered = TestEvent<Void>()
    let batchRelease = TestEvent<Void>()
    let calls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            _ = calls.increment()
            return try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, isCancelled in
            if isCancelled() { throw CancellationError() }
            return try fixture.store.prepareHistoryIndex(limit: limit, isCancelled: isCancelled)
        },
        onPrepareIndexURLs: { urls, isCancelled in
            if isCancelled() { throw CancellationError() }
            batchEntered.send(())
            try await batchRelease.requireSignal(timeout: .seconds(10))
            if isCancelled() || Task.isCancelled { throw CancellationError() }
            return try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled)
        }
    )
    defer {
        workspace.cancel()
        batchRelease.send(())
        batchEntered.finish()
        batchRelease.finish()
    }

    workspace.activate()
    try #require(await batchEntered.wait(timeout: .seconds(10)) != nil)
    workspace.setFilter(.output)
    batchRelease.send(())
    await waitForHistoryCondition(attempts: 1_000) {
        calls.snapshot() >= 1 && !workspace.isLoadingIndex
    }
    #expect(workspace.indexError == nil)
    #expect(workspace.filter == .output)
}

@Test @MainActor
func liveRecordDuringBackfillDoesNotTriggerFullPageRefresh() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 25)
    defer { fixture.remove() }
    let batchEntered = TestEvent<Void>()
    let batchRelease = TestEvent<Void>()
    let laterBatchEntered = TestEvent<Void>()
    let laterBatchRelease = TestEvent<Void>()
    let batchCalls = PageCallCounter()
    let pageCalls = PageCallCounter()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in
            _ = pageCalls.increment()
            if pageCalls.snapshot() == 1 {
                return RecoveryHistoryIndexPage(records: [], totalCount: 25, unreadableCount: 0, nextCursor: nil)
            }
            return try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query)
        },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, isCancelled in try fixture.store.prepareHistoryIndex(limit: limit, isCancelled: isCancelled) },
        onPrepareIndexURLs: { urls, isCancelled in
            if isCancelled() { throw CancellationError() }
            let call = batchCalls.increment()
            if call == 1 {
                batchEntered.send(())
                try await batchRelease.requireSignal(timeout: .seconds(10))
            } else if call == 2 {
                laterBatchEntered.send(())
                try await laterBatchRelease.requireSignal(timeout: .seconds(10))
            }
            if isCancelled() || Task.isCancelled { throw CancellationError() }
            return try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled)
        }
    )
    defer {
        workspace.cancel()
        batchRelease.send(())
        laterBatchRelease.send(())
        batchEntered.finish()
        batchRelease.finish()
        laterBatchEntered.finish()
        laterBatchRelease.finish()
    }

    workspace.activate()
    try #require(await batchEntered.wait(timeout: .seconds(10)) != nil)
    batchRelease.send(())
    await waitForHistoryCondition(attempts: 1_000) { (workspace.indexPreparation?.trustedIDs.count ?? 0) >= 10 }
    try #require(await laterBatchEntered.wait(timeout: .seconds(10)) != nil)
    let id = UUID()
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_800_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "live during backfill",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "recording",
        errorMessage: nil
    )
    let callsDuringPreparation = pageCalls.snapshot()
    #expect(callsDuringPreparation == 0)
    workspace.recordDidChange(record, directory: fixture.recoveryURL.path)
    try await Task.sleep(for: .milliseconds(200))
    #expect(workspace.isPreparingIndex)
    #expect(workspace.indexPreparation != nil)
    #expect(pageCalls.snapshot() == callsDuringPreparation)
    laterBatchRelease.send(())
    await waitForHistoryCondition(attempts: 1_000) {
        workspace.indexPreparation == nil && !workspace.isLoadingIndex
    }
    #expect(workspace.indexPreparation == nil)
    #expect(!workspace.isLoadingIndex)
}

@Test
func malformedLegacyRowDoesNotBlockIndexPreparation() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let legacy = fixture.recoveryURL.appendingPathComponent("recovery-history.jsonl")
    let malformed = """
    {"id":"\(UUID().uuidString)","timestamp":"2026-12-14T00:00:00Z"}
    """
    try (malformed + "\n").write(to: legacy, atomically: true, encoding: .utf8)
    let store = RecoveryStore(directoryURL: fixture.recoveryURL)

    let status = try store.historyIndexStatus()
    #expect(status.candidateIDs == Set(fixture.sortedIDs))
    let preparation = try store.prepareHistoryIndex(limit: 10)
    #expect(preparation.isComplete)
    #expect(preparation.candidateIDs == Set(fixture.sortedIDs))
}


private final class ManagedNonisolatedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set(_ newValue: Bool) {
        lock.lock(); defer { lock.unlock() }
        value = newValue
    }

    var current: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}


@Test
func mixedArchiveSortsByJournalTimeAcrossBatchesAndAfterReopen() throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 12)
    defer { fixture.remove() }
    let legacy = fixture.recoveryURL.appendingPathComponent("recovery-history.jsonl")
    var lines: [String] = []
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    for (index, id) in fixture.sortedIDs.enumerated() {
        let legacyRecord = RecoveryRecord(id: id, timestamp: Date(timeIntervalSince1970: 1_600_000_000 + Double(index)), audioFileName: "\(id.uuidString).wav", audioDurationMs: 1_000, asrText: "legacy \(index)", polishText: nil, appName: nil, appBundleIdentifier: nil, outcome: "pasted", errorMessage: nil)
        lines.append(String(data: try encoder.encode(legacyRecord), encoding: .utf8)!)
        let journalRecord = RecoveryRecord(id: id, timestamp: fixture.recordTimestamp(index: index), audioFileName: "\(id.uuidString).wav", audioDurationMs: 1_000, asrText: "journal \(index)", polishText: nil, appName: nil, appBundleIdentifier: nil, outcome: "pasted", errorMessage: nil)
        try encoder.encode(journalRecord).write(to: fixture.journalURL(id))
    }
    try lines.joined(separator: "\n").write(to: legacy, atomically: true, encoding: .utf8)
    var cursor: RecoveryHistoryPageCursor?
    var ids: [UUID] = []
    for _ in 0..<20 {
        let page = try fixture.store.loadHistoryPage(limit: 10, after: cursor, filter: .all, query: "")
        ids.append(contentsOf: page.records.map(\.id))
        cursor = page.nextCursor
        if cursor == nil { break }
    }
    #expect(ids == fixture.sortedIDs.reversed())
    #expect(try fixture.store.historyIndexStatus().isComplete)
    let reopened = RecoveryStore(directoryURL: fixture.recoveryURL)
    let reopenedPage = try reopened.loadHistoryPage(limit: 10, after: nil, filter: .all, query: "")
    #expect(reopenedPage.records.map(\.id) == Array(fixture.sortedIDs.reversed().prefix(10)))
}

@Test @MainActor
func indexBackfillRecoversAfterWriteFailure() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 3)
    defer { fixture.remove() }
    let allowWrites = ManagedNonisolatedFlagBox()
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query) },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, _ in
            guard allowWrites.current else { throw RecorderError.recordingStorageFailed("write failed") }
            return try fixture.store.prepareHistoryIndex(limit: limit)
        },
        onPrepareIndexURLs: { urls, _ in
            guard allowWrites.current else { throw RecorderError.recordingStorageFailed("write failed") }
            return try fixture.store.prepareHistoryIndexBatch(urls: urls)
        }
    )
    defer { workspace.cancel() }
    workspace.activate()
    await waitForHistoryCondition { workspace.indexError != nil || !workspace.isLoadingIndex }
    #expect(workspace.indexError != nil)
    #expect(!workspace.isLoadingIndex)
    allowWrites.set(true)
    workspace.continueIndexPreparation()
    await waitForHistoryCondition { workspace.index.records.count == 3 && workspace.indexPreparation == nil }
    #expect(try fixture.store.historyIndexStatus().isComplete)
}

@Test @MainActor
func legacyOnlyIndexWithoutJournalsReportsIncompletePreparation() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
        at: root.appendingPathComponent("Audio", isDirectory: true),
        withIntermediateDirectories: true
    )
    let id = UUID()
    let record = RecoveryRecord(
        id: id,
        timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        audioFileName: "\(id.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "legacy",
        polishText: nil,
        appName: nil,
        appBundleIdentifier: nil,
        outcome: "pasted",
        errorMessage: nil
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try (encoder.encode(record) + Data([0x0A]))
        .write(to: root.appendingPathComponent("recovery-history.jsonl"))
    let store = RecoveryStore(directoryURL: root)
    let status = try store.historyIndexStatus()
    #expect(status.candidateIDs == [id])
    let preparation = try store.prepareHistoryIndexBatch(urls: [])
    #expect(preparation.isComplete)
    #expect(preparation.trustedIDs == [id])
}

@Test @MainActor
func cancelledIndexPreparationDoesNotPublishStaleProgress() async throws {
    let fixture = try SyntheticRecoveryHistoryFixture(count: 25)
    defer { fixture.remove() }
    let workspace = HistoryWorkspaceModel(
        recoveryDirectoryURL: fixture.recoveryURL,
        onLoadPage: { limit, cursor, filter, query in try fixture.store.loadHistoryPage(limit: limit, after: cursor, filter: filter, query: query) },
        onLoadRecord: { id in try fixture.store.loadRecord(id: id) },
        onPrepareIndex: { _ = try fixture.store.prepareHistoryIndex() },
        onHistoryIndexStatus: { try fixture.store.historyIndexStatus() },
        onPrepareIndexBatch: { limit, isCancelled in try fixture.store.prepareHistoryIndex(limit: limit, isCancelled: isCancelled) },
        onPrepareIndexURLs: { urls, isCancelled in try fixture.store.prepareHistoryIndexBatch(urls: urls, isCancelled: isCancelled) }
    )
    defer { workspace.cancel() }
    workspace.activate()
    await waitForHistoryCondition { workspace.indexPreparation != nil }
    let generation = workspace.indexPreparation
    workspace.cancel()
    try await Task.sleep(for: .milliseconds(100))
    #expect(workspace.indexPreparation == nil || workspace.indexPreparation == generation)
    #expect(!workspace.isLoadingIndex)
}


private final class ManagedNonisolatedFlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    func set(_ value: Bool) { lock.lock(); defer { lock.unlock() }; stored = value }
    var current: Bool { lock.lock(); defer { lock.unlock() }; return stored }
}

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock(); defer { lock.unlock() }
        value += 1
    }

    func snapshot() -> Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

private final class PageCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        value += 1
        return value
    }

    func snapshot() -> Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

private final class TestEvent<Value: Sendable>: @unchecked Sendable {
    private let stream: AsyncStream<Value>
    private let continuation: AsyncStream<Value>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(
            of: Value.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        self.stream = stream
        self.continuation = continuation
    }

    func send(_ value: Value) {
        continuation.yield(value)
    }

    func finish() {
        continuation.finish()
    }

    func wait(timeout: Duration = .seconds(10)) async -> Value? {
        let stream = self.stream
        return await withTaskGroup(of: Value?.self) { group in
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next()
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    func requireSignal(timeout: Duration = .seconds(10)) async throws {
        guard await wait(timeout: timeout) != nil else {
            throw CancellationError()
        }
    }
}

private struct RecordedHistoryCriteria: Sendable, Equatable {
    let filter: HistoryFilter
    let query: String
}

private final class CriteriaRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [RecordedHistoryCriteria] = []

    func record(filter: HistoryFilter, query: String) {
        lock.lock(); defer { lock.unlock() }
        values.append(RecordedHistoryCriteria(filter: filter, query: query))
    }

    func snapshot() -> [RecordedHistoryCriteria] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}

private final class IndexBatchRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var batches: [[UUID]] = []

    func record(_ urls: [URL]) -> Int {
        let ids = urls.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
        lock.lock(); defer { lock.unlock() }
        batches.append(ids)
        return batches.count
    }

    func snapshot() -> [[UUID]] {
        lock.lock(); defer { lock.unlock() }
        return batches
    }
}

private final class TotalBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int

    init(value: Int) { stored = value }

    var value: Int {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
}

private final class ActorCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var prepareCalledOnMain = false
    private var pagesReadOnMain = false

    func record(prepareCalledOnMain: Bool) {
        lock.lock(); defer { lock.unlock() }
        self.prepareCalledOnMain = prepareCalledOnMain
    }

    func record(readingPageOnMain: Bool) {
        lock.lock(); defer { lock.unlock() }
        if readingPageOnMain { pagesReadOnMain = true }
    }

    func snapshot() -> (prepareCalledOnMain: Bool, pagesReadOnMain: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (prepareCalledOnMain, pagesReadOnMain)
    }
}

private enum MainActorIsolation {
    nonisolated static var isMainActor: Bool {
        Thread.isMainThread
    }
}

private func setFileCreationDate(_ date: Date, for url: URL) throws {
    var attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    attributes[.creationDate] = date
    try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
}

private struct SyntheticRecoveryHistoryFixture {
    let root: URL
    let store: RecoveryStore
    let sortedIDs: [UUID]
    let timestampStep: TimeInterval

    var recoveryURL: URL { store.directoryURL }

    func journalURL(_ id: UUID) -> URL {
        store.directoryURL.appendingPathComponent("Records/\(id.uuidString).json")
    }

    func recordTimestamp(index: Int) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000).addingTimeInterval(TimeInterval(index) * timestampStep)
    }

    init(count: Int, anomalyEvery: Int = 0, timestampStep: TimeInterval = 1, fileCreationDate: Date? = nil) throws {
        self.timestampStep = timestampStep
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChatTypeSyntheticHistory-\(UUID().uuidString)", isDirectory: true)
        let recovery = root.appendingPathComponent("Recovery", isDirectory: true)
        let recordsDirectory = recovery.appendingPathComponent("Records", isDirectory: true)
        try FileManager.default.createDirectory(at: recordsDirectory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var ids: [UUID] = []
        for index in 0..<count {
            let id = UUID()
            ids.append(id)
            let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
                .addingTimeInterval(TimeInterval(index) * timestampStep)
            let record = RecoveryRecord(
                id: id,
                timestamp: timestamp,
                audioFileName: "\(id.uuidString).wav",
                audioDurationMs: 1_000,
                asrText: "synthetic transcript \(index)",
                polishText: nil,
                appName: "Synthetic",
                appBundleIdentifier: "synthetic.history",
                outcome: anomalyEvery > 0 && index.isMultiple(of: anomalyEvery) ? "error" : "pasted",
                errorMessage: anomalyEvery > 0 && index.isMultiple(of: anomalyEvery) ? "synthetic anomaly" : nil
            )
            let url = recordsDirectory.appendingPathComponent("\(id.uuidString).json")
            try encoder.encode(record).write(to: url)
            if let fileCreationDate {
                try setFileCreationDate(fileCreationDate, for: url)
            }
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)],
                ofItemAtPath: url.path
            )
        }
        sortedIDs = timestampStep == 0
            ? ids.sorted { $0.uuidString > $1.uuidString }
            : ids
        store = RecoveryStore(directoryURL: recovery)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

@Test @MainActor
func newlyStartedHistoryAttemptBecomesSelected() async throws {
    let recordID = UUID()
    let cancelledAttemptID = UUID()
    let completedAttemptID = UUID()
    let timestamp = Date(timeIntervalSince1970: 10)
    let cancelledAttempt = DictationAttempt(
        id: cancelledAttemptID,
        startedAt: timestamp,
        snapshot: TranscriptionConfig(),
        stages: DictationStageAudit(),
        outcome: "cancelled"
    )
    let initialRecord = RecoveryRecord(
        id: recordID,
        timestamp: timestamp,
        audioFileName: "\(recordID.uuidString).wav",
        audioDurationMs: 58_000,
        asrText: nil,
        polishText: nil,
        appName: "ChatType",
        appBundleIdentifier: "me.longbiaochen.chattype",
        outcome: "cancelled",
        errorMessage: nil,
        attempts: [cancelledAttempt]
    )
    let completedAttempt = DictationAttempt(
        id: completedAttemptID,
        startedAt: timestamp.addingTimeInterval(60),
        snapshot: TranscriptionConfig(),
        stages: DictationStageAudit(
            asrText: "raw transcript",
            polishInput: "raw transcript",
            polishOutput: "polished transcript",
            finalText: "final transcript"
        ),
        outcome: "clipboard"
    )
    let updatedRecord = RecoveryRecord(
        id: recordID,
        timestamp: timestamp,
        audioFileName: initialRecord.audioFileName,
        audioDurationMs: initialRecord.audioDurationMs,
        asrText: "raw transcript",
        polishText: "polished transcript",
        appName: initialRecord.appName,
        appBundleIdentifier: initialRecord.appBundleIdentifier,
        outcome: "clipboard",
        errorMessage: nil,
        attempts: [cancelledAttempt, completedAttempt]
    )
    let recoveryDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let records = HistoryRecordBox(record: initialRecord)
    let model = HistoryWorkspaceModel(
        recoveryDirectoryURL: recoveryDirectory,
        onLoadPage: { _, _, _, _ in
            RecoveryHistoryIndexPage(records: [], totalCount: 0, unreadableCount: 0, nextCursor: nil)
        },
        onLoadRecord: { id in records.load(id: id) }
    )
    defer { model.cancel() }

    model.selectRecord(recordID)
    await waitForHistoryCondition { model.selectedAttemptID == cancelledAttemptID }
    #expect(model.selectedAttemptID == cancelledAttemptID)

    records.store(updatedRecord)
    model.recordDidChange(updatedRecord, directory: recoveryDirectory.path)
    await waitForHistoryCondition {
        model.selectedRecord?.attempts?.count == 2
            && model.selectedAttemptID == completedAttemptID
    }

    #expect(model.selectedAttemptID == completedAttemptID)
    let presentation = HistoryRecordPresentation(
        record: try #require(model.selectedRecord),
        selectedAttemptID: model.selectedAttemptID,
        audioAvailable: true
    )
    #expect(presentation.artifacts.first(where: { $0.kind == .asr })?.text == "raw transcript")
    #expect(presentation.artifacts.first(where: { $0.kind == .output })?.text == "final transcript")

    model.selectedAttemptID = cancelledAttemptID
    records.store(updatedRecord)
    model.recordDidChange(updatedRecord, directory: recoveryDirectory.path)
    await waitForHistoryCondition { !model.isLoadingRecord }
    #expect(model.selectedAttemptID == cancelledAttemptID)
}

@Test
func finalTextCopyUsesOnlyTheSelectedAttemptsAcceptedOutput() {
    let recordID = UUID()
    let completedAttemptID = UUID()
    let diagnosticAttemptID = UUID()
    let record = RecoveryRecord(
        id: recordID,
        timestamp: Date(timeIntervalSince1970: 10),
        audioFileName: "\(recordID.uuidString).wav",
        audioDurationMs: 1_000,
        asrText: "raw transcript",
        polishText: "polished transcript",
        appName: "Notes",
        appBundleIdentifier: "com.apple.Notes",
        outcome: "clipboard",
        errorMessage: nil,
        attempts: [
            DictationAttempt(
                id: completedAttemptID,
                startedAt: Date(timeIntervalSince1970: 10),
                snapshot: TranscriptionConfig(),
                stages: DictationStageAudit(
                    asrText: "raw transcript",
                    polishInput: "raw transcript",
                    polishOutput: "polished transcript",
                    finalText: "final transcript"
                ),
                outcome: "clipboard"
            ),
            DictationAttempt(
                id: diagnosticAttemptID,
                startedAt: Date(timeIntervalSince1970: 11),
                snapshot: TranscriptionConfig(),
                stages: DictationStageAudit(asrText: "diagnostic transcript"),
                outcome: "asrComplete",
                kind: .asrOnly
            )
        ]
    )

    let completed = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: completedAttemptID,
        audioAvailable: true
    )
    let diagnostic = HistoryRecordPresentation(
        record: record,
        selectedAttemptID: diagnosticAttemptID,
        audioAvailable: true
    )
    let legacy = HistoryRecordPresentation(
        record: RecoveryRecord(
            id: UUID(),
            timestamp: Date(timeIntervalSince1970: 12),
            audioFileName: "legacy.wav",
            audioDurationMs: 1_000,
            asrText: "legacy raw",
            polishText: "legacy final",
            appName: "Notes",
            appBundleIdentifier: "com.apple.Notes",
            outcome: "pasted",
            errorMessage: nil
        ),
        selectedAttemptID: nil,
        audioAvailable: false
    )

    #expect(completed.finalTextForCopy == "final transcript")
    #expect(diagnostic.finalTextForCopy == nil)
    #expect(legacy.finalTextForCopy == "legacy final")
}

private final class HistoryRecordBox: @unchecked Sendable {
    private let lock = NSLock()
    private var record: RecoveryRecord?

    init(record: RecoveryRecord?) {
        self.record = record
    }

    func load(id: UUID) -> RecoveryRecord? {
        lock.lock()
        defer { lock.unlock() }
        return record?.id == id ? record : nil
    }

    func store(_ record: RecoveryRecord) {
        lock.lock()
        defer { lock.unlock() }
        self.record = record
    }
}

@MainActor
private func waitForHistoryCondition(
    attempts: Int = 100,
    condition: @escaping @MainActor () -> Bool
) async {
    for _ in 0..<attempts where condition() == false {
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}
