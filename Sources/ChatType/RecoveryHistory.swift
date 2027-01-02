import Foundation
import Darwin
import CryptoKit
import OSLog

extension Notification.Name {
    static let recoveryRecordDidChange = Notification.Name("ChatTypeRecoveryRecordDidChange")
}

struct RecoveryWriteStats: Codable, Sendable, Equatable {
    var recordCalls = 0
    var recordMilliseconds: Double = 0
    var journalWrites = 0
    var journalBytes = 0
    var snapshotWrites = 0
    var snapshotBytes = 0
    var snapshotLoads = 0
    var snapshotCacheHits = 0
    var snapshotActiveHits = 0
    var snapshotInvalidations = 0
    var activeSnapshotCount = 0
}

struct RecoveryRecordInput: Sendable {
    let timestamp: Date
    let sourceAudioURL: URL
    let durationMs: Int
    let asrText: String?
    let polishText: String?
    let appName: String?
    let appBundleIdentifier: String?
    let outcome: String
    let errorMessage: String?
    var snapshot: TranscriptionConfig? = nil
    var attemptID: UUID? = nil
    var stages: DictationStageAudit? = nil
    var injectionSnapshot: InjectionConfig? = nil
    var parentRecordID: UUID? = nil
    var attemptKind: DictationAttemptKind = .full
}

struct RecoveryRecord: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let timestamp: Date
    let audioFileName: String
    let audioDurationMs: Int
    let asrText: String?
    let polishText: String?
    let appName: String?
    let appBundleIdentifier: String?
    let outcome: String
    let errorMessage: String?
    var snapshot: TranscriptionConfig? = nil
    var attempts: [DictationAttempt]? = nil
    var injectionSnapshot: InjectionConfig? = nil
    var audioSHA256: String? = nil
    var parentRecordID: UUID? = nil

    func audioURL(baseDirectory: URL) -> URL {
        baseDirectory
            .appendingPathComponent("Audio", isDirectory: true)
            .appendingPathComponent(audioFileName)
    }
}

struct RecoveryRecordPage: Sendable {
    let records: [RecoveryRecord]
    let offset: Int
    let totalCount: Int
    var hasPrevious: Bool { offset > 0 }
    var hasNext: Bool { offset + records.count < totalCount }
}

struct RecoveryHistoryPageCursor: Sendable, Equatable {
    let sortDate: Date
    let id: UUID

    func sortsAfter(_ date: Date, id: UUID) -> Bool {
        date < sortDate || (date == sortDate && id.uuidString < self.id.uuidString)
    }
}

struct RecoveryHistoryIndexPage: Sendable, Equatable {
    let records: [RecoveryHistorySummary]
    let totalCount: Int
    let unreadableCount: Int
    let nextCursor: RecoveryHistoryPageCursor?

    var hasMore: Bool { nextCursor != nil }
}

struct RecoveryHistoryReadStats: Sendable, Equatable {
    var summaryRecordsRead = 0
    var journalFilesRead = 0
    var indexBuildJournalFilesRead = 0
    var indexReads = 0
    var indexDecodes = 0
    var indexWrites = 0
    var indexMilliseconds = 0
    var journalDirectoryScans = 0
    var indexBytesRead = 0
    var indexBytesWritten = 0
    var indexBytesNetGrowth = 0
}

struct RecoveryHistoryIndexIOProbe: Sendable {
    var beforeCompaction: (@Sendable () -> Void)?
    var afterCandidatesBuilt: (@Sendable () -> Void)?
    var afterBaseRead: (@Sendable () -> Void)?
    var compactionReadCount = 0
}

struct RecoveryHistoryIndexPreparation: Sendable, Equatable {
    var journalFilesRead: Int
    var hadIndexBefore: Bool
    var usedIndex: Bool
    var trustedIDs = Set<UUID>()
    var candidateIDs = Set<UUID>()
    var isComplete = true
    var indexMilliseconds = 0
    var indexBytesRead = 0
    var indexBytesWritten = 0
    var indexBytesNetGrowth = 0
    var preparedCandidateIDs = Set<UUID>()

    var candidatesPrepared: Int { max(trustedIDs.count, preparedCandidateIDs.count) }
    var pendingCandidates: Int { candidateIDs.subtracting(trustedIDs).count }
}

struct RecoveryHistoryIndexStatus: Sendable, Equatable {
    let isComplete: Bool
    let trustedRecordCount: Int
    let candidateRecordCount: Int
    var trustedIDs = Set<UUID>()
    var candidateIDs = Set<UUID>()

    static let complete = RecoveryHistoryIndexStatus(
        isComplete: true,
        trustedRecordCount: 0,
        candidateRecordCount: 0
    )

    var pendingRecordCount: Int { max(0, candidateRecordCount - trustedRecordCount) }
}

private struct HistoryIndexConflict: Hashable {
    let id: UUID
    let modificationTime: Double
}

struct RecoveryHistoryMatch: Sendable, Equatable {
    let outcome: String
    let text: String
}

func historySearchText(record: RecoveryRecord, locale: Locale = .current) -> String {
    let year = Calendar.current.component(.year, from: record.timestamp)
    let month = Calendar.current.component(.month, from: record.timestamp)
    let day = Calendar.current.component(.day, from: record.timestamp)
    let hour = Calendar.current.component(.hour, from: record.timestamp)
    let minute = Calendar.current.component(.minute, from: record.timestamp)
    let paddedMonth = String(format: "%02d", month)
    let paddedDay = String(format: "%02d", day)
    let paddedHour = String(format: "%02d", hour)
    let paddedMinute = String(format: "%02d", minute)
    let fields: [String?] = [
        record.asrText,
        record.polishText,
        SensitiveTextRedactor.redact(record.errorMessage),
        record.appName,
        record.outcome,
        record.attempts?.flatMap { attempt in
            [
                attempt.stages.asrText,
                attempt.stages.polishInput,
                attempt.stages.polishOutput,
                attempt.stages.correctionInput,
                attempt.stages.finalText
            ].compactMap { $0 }
        }.joined(separator: "\n"),
        record.timestamp.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: locale)),
        record.timestamp.formatted(.dateTime.month(.abbreviated).day().year().hour().minute().locale(locale)),
        "\(year)-\(paddedMonth)-\(paddedDay) \(paddedHour):\(paddedMinute)",
        "\(year)/\(paddedMonth)/\(paddedDay)",
        "\(year)年\(month)月\(day)日",
        "\(year)\(paddedMonth)\(paddedDay)"
    ]
    return fields.compactMap { $0 }.joined(separator: "\n").lowercased()
}

enum RecoveryHistoryKind: String, CaseIterable, Identifiable, Sendable {
    case audio
    case asr
    case polish

    var id: String { rawValue }
}

enum RecoveryCopyKind: Sendable, Equatable {
    case audioFile
    case text
}

struct RecoveryHistoryPreview: Sendable, Equatable, Identifiable {
    let id: String
    let recordID: UUID
    let kind: RecoveryHistoryKind
    let timestamp: Date
    let text: String
    let copyText: String
    let copyKind: RecoveryCopyKind
    let target: String
    let outcome: String
    let errorMessage: String?
    let audioFileName: String
    let audioDurationMs: Int

    static func recentItems(
        from records: [RecoveryRecord],
        kind: RecoveryHistoryKind,
        limit: Int
    ) -> [RecoveryHistoryPreview] {
        records
            .sorted { $0.timestamp > $1.timestamp }
            .compactMap { record in
                makePreview(from: record, kind: kind)
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    private static func makePreview(
        from record: RecoveryRecord,
        kind: RecoveryHistoryKind
    ) -> RecoveryHistoryPreview? {
        let copyText: String
        let displayText: String
        let copyKind: RecoveryCopyKind

        switch kind {
        case .audio:
            copyText = ""
            copyKind = .audioFile
            displayText = (record.attempts?.last?.stages.partialAudio == true || record.outcome == "interrupted" ? "已保存片段 · " : "") + "\(formattedDuration(record.audioDurationMs)) WAV"
        case .asr:
            guard let text = record.asrText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            copyText = text
            copyKind = .text
            displayText = (record.attempts?.last?.stages.partialAudio == true
                || (record.outcome == "error" && record.attempts?.last?.stages.asrText == nil) ? "部分转写 · " : "") + collapsedPreview(text)
        case .polish:
            let protected = record.attempts?.last?.stages.polishProtectionReason != nil
            let stages = record.attempts?.last?.stages
            let accepted = protected ? (stages?.finalText ?? stages?.selectedPolishText) : record.polishText
            let protectionLabel = stages?.partialPolishText == nil ? "已保留原文 · " : "已局部修订 · "
            guard let text = accepted?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            copyText = text
            copyKind = .text
            displayText = (protected ? protectionLabel : (record.outcome == "error" || record.attempts?.last?.stages.partialAudio == true ? "部分整理 · " : "")) + collapsedPreview(text)
        }

        return RecoveryHistoryPreview(
            id: "\(kind.rawValue)-\(record.id.uuidString)",
            recordID: record.id,
            kind: kind,
            timestamp: record.timestamp,
            text: displayText,
            copyText: copyText,
            copyKind: copyKind,
            target: record.appName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? record.appName ?? "Unknown target"
                : "Unknown target",
            outcome: record.outcome,
            errorMessage: record.errorMessage ?? record.attempts?.last?.stages.polishProtectionReason,
            audioFileName: record.audioFileName,
            audioDurationMs: record.audioDurationMs
        )
    }

    private static func collapsedPreview(_ text: String, maxCharacters: Int = 120) -> String {
        let collapsed = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard collapsed.count > maxCharacters else {
            return collapsed
        }

        return String(collapsed.prefix(maxCharacters)) + "..."
    }

    private static func formattedDuration(_ durationMs: Int) -> String {
        let seconds = max(0, durationMs) / 1_000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

protocol RecoveryRecording: Sendable {
    var directoryURL: URL { get }
    func record(_ input: RecoveryRecordInput) throws
    @discardableResult func prepareHistoryIndex() throws -> RecoveryHistoryIndexPreparation
    func historyIndexStatus() throws -> RecoveryHistoryIndexStatus
    @discardableResult func prepareHistoryIndex(limit: Int, isCancelled: @escaping @Sendable () -> Bool) throws -> RecoveryHistoryIndexPreparation
    @discardableResult func prepareHistoryIndexBatch(
        urls: [URL],
        isCancelled: @escaping @Sendable () -> Bool
    ) throws -> RecoveryHistoryIndexPreparation
    func loadRecent(limit: Int) throws -> [RecoveryRecord]
    func loadPage(offset: Int, limit: Int) throws -> RecoveryRecordPage
    func loadHistoryIndex() throws -> RecoveryHistoryIndex
    func loadHistoryPage(
        limit: Int,
        after cursor: RecoveryHistoryPageCursor?,
        filter: HistoryFilter,
        query: String
    ) throws -> RecoveryHistoryIndexPage
    func loadRecord(id: UUID) throws -> RecoveryRecord?
}

extension RecoveryRecording {
    @discardableResult func prepareHistoryIndex() throws -> RecoveryHistoryIndexPreparation {
        RecoveryHistoryIndexPreparation(journalFilesRead: 0, hadIndexBefore: true, usedIndex: true)
    }

    func historyIndexStatus() throws -> RecoveryHistoryIndexStatus { .complete }

    @discardableResult func prepareHistoryIndex(limit: Int, isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> RecoveryHistoryIndexPreparation {
        try prepareHistoryIndex()
    }

    @discardableResult func prepareHistoryIndexBatch(
        urls: [URL],
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) throws -> RecoveryHistoryIndexPreparation {
        try prepareHistoryIndex()
    }

    func loadPage(offset: Int, limit: Int) throws -> RecoveryRecordPage {
        let records = try loadRecent(limit: offset + limit + 1)
        let total = records.count
        let end = max(0, total - offset)
        let start = max(0, end - limit)
        return RecoveryRecordPage(records: Array(records[start..<end]), offset: offset, totalCount: total)
    }

    func loadHistoryIndex() throws -> RecoveryHistoryIndex {
        let records = try loadRecent(limit: Int.max)
        return RecoveryHistoryIndex(
            records: records
                .map { RecoveryHistorySummary(record: $0, recoveryDirectoryURL: directoryURL) }
                .sorted { $0.timestamp > $1.timestamp },
            unreadableCount: 0
        )
    }

    func loadHistoryPage(
        limit: Int,
        after cursor: RecoveryHistoryPageCursor?,
        filter: HistoryFilter,
        query: String
    ) throws -> RecoveryHistoryIndexPage {
        let index = try loadHistoryIndex()
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matching = index.records.filter {
            filter.includes($0)
                && (needle.isEmpty || $0.searchableText.contains(needle) || ($0.appName?.lowercased().contains(needle) ?? false))
        }
        guard limit > 0 else {
            return RecoveryHistoryIndexPage(
                records: [],
                totalCount: index.records.count,
                unreadableCount: index.unreadableCount,
                nextCursor: nil
            )
        }
        let start = cursor.flatMap { cursor in
            matching.firstIndex { cursor.sortsAfter($0.timestamp, id: $0.id) }
        } ?? (cursor == nil ? 0 : matching.count)
        let end = min(start + limit, matching.count)
        let pageRecords = Array(matching[start..<end])
        let next = end < matching.count
            ? pageRecords.last.map { RecoveryHistoryPageCursor(sortDate: $0.timestamp, id: $0.id) }
            : nil
        return RecoveryHistoryIndexPage(
            records: pageRecords,
            totalCount: index.records.count,
            unreadableCount: index.unreadableCount,
            nextCursor: next
        )
    }

    func loadRecord(id: UUID) throws -> RecoveryRecord? {
        try loadRecent(limit: Int.max).first { $0.id == id }
    }
}

/// Audio is retained independently of the recent-history display limit.
/// A synced per-record journal exists before the microphone starts.
final class RecoveryStore: RecoveryRecording, @unchecked Sendable {
    private nonisolated static let fractionalHistoryDateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private nonisolated static let historyDateStyle = Date.ISO8601FormatStyle()

    private struct HistoryCandidate {
        let id: UUID
        var timestamp: Date
        let timestampSource: HistoryTimestampSource
        var modificationDate: Date
        var unreadable: Bool
        let sortID: String
        let journalURL: URL?
        let legacyRecord: RecoveryRecord?
        let audioAvailable: Bool
    }

    private struct HistoryCandidateCache {
        let audioDirectoryDate: Date?
        let legacyIndexDate: Date?
        var indexSignature: Set<String>
        var candidates: [HistoryCandidate]
    }

    private static let timestampPatchCompactionThreshold = 2_000

    private let fileManager: FileManager
    let directoryURL: URL
    private let lock = NSRecursiveLock()
    private let snapshots: RecoverySnapshots
    private var writeStats = RecoveryWriteStats()
    private var historyReadStats = RecoveryHistoryReadStats()
    private var unreadableJournalIDs = Set<UUID>()
    private var historyCandidateCache: HistoryCandidateCache?
    private var timestampPatchSequence = 0
    private var trustedHistoryTimestamps = Set<UUID>()
    private var preparationEntries: [UUID: HistoryTimestampEntry]?
    private var preparationJournalIDs = Set<UUID>()
    private var preparationLegacyIDs = Set<UUID>()
    private var legacySeedCompleted = false
    private var indexIOProbe = RecoveryHistoryIndexIOProbe()

    private func withRequiredPatchLock<T>(_ body: () throws -> T) throws -> T {
        guard let lock = openPatchLock() else { throw CocoaError(.fileWriteNoPermission) }
        defer { try? lock.close() }
        guard flock(lock.fileDescriptor, LOCK_EX) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: nil)
        }
        defer { _ = flock(lock.fileDescriptor, LOCK_UN) }
        return try body()
    }

    private func openPatchLock() -> FileHandle? {
        let lockURL = historyTimestampPatchURL.deletingPathExtension().appendingPathExtension("lock")
        let descriptor = lockURL.path.withCString { path in
            Darwin.open(path, O_RDWR | O_CREAT, mode_t(0o600))
        }
        guard descriptor >= 0 else { return nil }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    struct PatchTailState {
        var lastSequence: Int?
        var lastByte: UInt8?
        var reads: Int = 0
        var bytesRead: Int = 0
        var decodes: Int = 0
    }

    func patchTailStateUnlocked() -> PatchTailState {
        guard fileManager.fileExists(atPath: historyTimestampPatchURL.path) else {
            return PatchTailState(lastSequence: nil, lastByte: nil)
        }
        guard let handle = try? FileHandle(forReadingFrom: historyTimestampPatchURL) else {
            return PatchTailState(lastSequence: nil, lastByte: nil)
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return PatchTailState(lastSequence: nil, lastByte: nil) }
        var length = Int(min(size, UInt64(512)))
        var data = Data()
        var state = PatchTailState(lastSequence: nil, lastByte: nil)
        while true {
            guard (try? handle.seek(toOffset: size - UInt64(length))) != nil else { break }
            data = (try? handle.read(upToCount: length)) ?? Data()
            state.reads += 1
            state.bytesRead += data.count
            if data.contains(0x0A) || length >= Int(size) || length >= 4_096 { break }
            length = min(Int(size), length * 2)
        }
        guard let lastByte = data.last else { return state }
        state.lastByte = lastByte
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        for line in lines.reversed() where !line.isEmpty {
            state.decodes += 1
            if let patch = try? timestampIndexDecoder.decode(HistoryTimestampPatch.self, from: Data(line)) {
                state.lastSequence = patch.sequence
                return state
            }
        }
        return state
    }

    private func synchronizePatchSequenceUnlocked() {
        let tail = patchTailStateUnlocked()
        historyReadStats.indexReads += tail.reads
        historyReadStats.indexBytesRead += tail.bytesRead
        historyReadStats.indexDecodes += tail.decodes
        if let sequence = tail.lastSequence {
            timestampPatchSequence = max(timestampPatchSequence, sequence)
        }
    }

    func configureIndexIOProbe(_ probe: RecoveryHistoryIndexIOProbe) {
        lock.lock(); defer { lock.unlock() }
        indexIOProbe = probe
    }

    func indexIOProbeSnapshot() -> RecoveryHistoryIndexIOProbe {
        lock.lock(); defer { lock.unlock() }
        return indexIOProbe
    }

    private let logger = Logger(subsystem: AppIdentity.loggingSubsystem, category: "Recovery")

    private var unreadableJournals: Int { unreadableJournalIDs.count }

    private var historyTimestampIndexURL: URL {
        directoryURL.appendingPathComponent("history-timestamps.json", isDirectory: false)
    }

    private var historyTimestampPatchURL: URL {
        directoryURL.appendingPathComponent("history-timestamps.jsonl", isDirectory: false)
    }

    private struct HistoryTimestampEntry: Codable, Sendable, Equatable, Hashable {
        let id: UUID
        let timestamp: Date
        let modificationTime: Double
        var timestampIsVerified = false
        var unreadable: Bool = false

        var modificationDate: Date {
            Date(timeIntervalSinceReferenceDate: modificationTime)
        }

        init(id: UUID, timestamp: Date, modificationDate: Date, timestampIsVerified: Bool = false, unreadable: Bool = false) {
            self.id = id
            self.timestamp = timestamp
            self.modificationTime = modificationDate.timeIntervalSinceReferenceDate
            self.timestampIsVerified = timestampIsVerified
            self.unreadable = unreadable
        }
    }

    private struct HistoryTimestampPatch: Codable, Sendable, Equatable {
        let id: UUID
        let timestamp: Date
        let modificationTime: Double
        var timestampIsVerified = true
        var unreadable = false
        var sequence: Int

        var entry: HistoryTimestampEntry {
            HistoryTimestampEntry(
                id: id,
                timestamp: timestamp,
                modificationDate: Date(timeIntervalSinceReferenceDate: modificationTime),
                timestampIsVerified: timestampIsVerified,
                unreadable: unreadable
            )
        }
    }

    private enum HistoryTimestampSource: Sendable, Equatable {
        case journal
        case legacyIndex
        case audioMetadata
        case filesystem
        case indexed
    }

    init(fileManager: FileManager = .default, directoryURL: URL? = nil, retainedLimit: Int = 10,
         snapshotSynchronizer: ((URL) throws -> Void)? = nil) {
        self.fileManager = fileManager
        self.directoryURL = directoryURL ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ChatType/Recovery", isDirectory: true)
        snapshots = RecoverySnapshots(directory: self.directoryURL.appendingPathComponent("Snapshots", isDirectory: true),
                                      fileManager: fileManager, synchronizeSnapshot: snapshotSynchronizer)
        // Kept for source compatibility; retention is now independent of display limits.
        _ = retainedLimit
    }

    func beginRecording() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        try prepareDirectories()
        let id = UUID()
        let url = audioDirectoryURL.appendingPathComponent("\(id.uuidString).wav")
        guard fileManager.createFile(atPath: url.path, contents: Data(), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try Self.synchronize(url)
        try synchronizeDirectory(audioDirectoryURL)
        let record = RecoveryRecord(id: id, timestamp: Date(), audioFileName: url.lastPathComponent,
                                    audioDurationMs: 0, asrText: nil, polishText: nil, appName: nil,
                                    appBundleIdentifier: nil, outcome: "recording", errorMessage: nil)
        try writeJournal(record)
        return url
    }

    func beginRecordingAt(_ url: URL, id: UUID, timestamp: Date) throws {
        lock.lock()
        defer { lock.unlock() }
        try prepareDirectories()
        try Self.synchronize(url)
        let record = RecoveryRecord(id: id, timestamp: timestamp, audioFileName: url.lastPathComponent,
                                    audioDurationMs: 0, asrText: nil, polishText: nil, appName: nil,
                                    appBundleIdentifier: nil, outcome: "recording", errorMessage: nil)
        try writeJournal(record)
        try self.record(RecoveryRecordInput(
            timestamp: timestamp,
            sourceAudioURL: url,
            durationMs: 0,
            asrText: nil,
            polishText: nil,
            appName: nil,
            appBundleIdentifier: nil,
            outcome: "recorded",
            errorMessage: nil
        ))
    }

    func finishRecording(_ audio: RecordedAudio, outcome: String) throws {
        try Self.synchronize(audio.fileURL)
        try record(RecoveryRecordInput(timestamp: Date(), sourceAudioURL: audio.fileURL,
                                      durationMs: audio.durationMs, asrText: nil, polishText: nil,
                                      appName: nil, appBundleIdentifier: nil,
                                      outcome: outcome, errorMessage: nil))
    }

    static func synchronize(_ url: URL) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    func record(_ input: RecoveryRecordInput) throws {
        let started = ProcessingTiming.now()
        lock.lock()
        defer {
            writeStats.recordCalls += 1
            writeStats.recordMilliseconds += ProcessingTiming.milliseconds(since: started)
            lock.unlock()
        }
        try prepareDirectories()
        let ownedID = input.sourceAudioURL.deletingLastPathComponent().standardizedFileURL == audioDirectoryURL.standardizedFileURL
            ? UUID(uuidString: input.sourceAudioURL.deletingPathExtension().lastPathComponent) : nil
        let previous: RecoveryRecord?
        if let ownedID, fileManager.fileExists(atPath: journalDirectoryURL.appendingPathComponent("\(ownedID.uuidString).json").path) {
            previous = try readJournal(journalDirectoryURL.appendingPathComponent("\(ownedID.uuidString).json"), expectedID: ownedID)
        } else if let ownedID {
            previous = try legacyHistoryRecord(id: ownedID)
        } else {
            previous = nil
        }
        let id = ownedID ?? UUID()
        let audioFileName = "\(id.uuidString).wav"
        let destinationURL = audioDirectoryURL.appendingPathComponent(audioFileName)
        if input.sourceAudioURL.standardizedFileURL != destinationURL.standardizedFileURL {
            try fileManager.copyItem(at: input.sourceAudioURL, to: destinationURL)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destinationURL.path)
        }
        try Self.synchronize(destinationURL)
        var attempts = previous?.attempts ?? []
        if let attemptID = input.attemptID, let snapshot = input.snapshot {
            let position = attempts.firstIndex { $0.id == attemptID }
            let old = position.map { attempts[$0] }
            let attempt = DictationAttempt(id: attemptID, startedAt: old?.startedAt ?? input.timestamp,
                snapshot: snapshot, stages: (old?.stages ?? .init()).merging(input.stages ?? .init()), outcome: input.outcome,
                injectionSnapshot: old?.injectionSnapshot ?? input.injectionSnapshot,
                kind: input.attemptKind)
            if let position { attempts[position] = attempt } else { attempts.append(attempt) }
        }
        if input.attemptID == nil, input.outcome == "cancelled", let last = attempts.indices.last {
            attempts[last].outcome = "cancelled"
        }
        let sameAttempt = input.attemptID == nil || previous?.attempts?.last?.id == input.attemptID
        let updatesPrimaryRecord = input.attemptKind == .full
        var audioSHA = previous?.audioSHA256
        if input.outcome != "recording", audioSHA == nil || !sameAttempt {
            let actual = try Self.checksum(destinationURL)
            guard audioSHA == nil || audioSHA == actual else {
                throw RecorderError.recordingStorageFailed("音频校验值已改变；未继续处理。")
            }
            audioSHA = actual
        }
        let recordedAt = previous?.timestamp ?? input.timestamp
        try writeJournal(RecoveryRecord(
            id: id, timestamp: recordedAt,
            audioFileName: audioFileName, audioDurationMs: input.durationMs,
            asrText: updatesPrimaryRecord ? (input.asrText ?? (sameAttempt ? previous?.asrText : nil)) : previous?.asrText,
            polishText: updatesPrimaryRecord ? (input.polishText ?? (sameAttempt ? previous?.polishText : nil)) : previous?.polishText,
            appName: input.appName ?? previous?.appName,
            appBundleIdentifier: input.appBundleIdentifier ?? previous?.appBundleIdentifier,
            outcome: updatesPrimaryRecord ? input.outcome : (previous?.outcome ?? input.outcome),
            errorMessage: updatesPrimaryRecord ? input.errorMessage : (previous?.errorMessage ?? input.errorMessage),
            snapshot: updatesPrimaryRecord ? (input.snapshot ?? previous?.snapshot) : previous?.snapshot,
            attempts: attempts.isEmpty ? nil : attempts,
            injectionSnapshot: updatesPrimaryRecord ? (input.injectionSnapshot ?? previous?.injectionSnapshot) : previous?.injectionSnapshot,
            audioSHA256: audioSHA, parentRecordID: input.parentRecordID ?? previous?.parentRecordID
        ))
        indexHistoryTimestamp(id: id, timestamp: recordedAt)
    }

    /// Persist network sub-attempts while recording/processing. Preserve the
    /// current terminal outcome if cancellation races a receiver callback.
    func recordASRSessions(audioURL: URL, attemptID: UUID, sessions: [DoubaoSessionAttempt]) throws {
        lock.lock(); defer { lock.unlock() }
        let id = audioURL.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: id) != nil,
              audioURL.deletingLastPathComponent().standardizedFileURL == audioDirectoryURL.standardizedFileURL else {
            throw RecorderError.recordingStorageFailed("识别会话没有对应的原声归档。")
        }
        let url = journalDirectoryURL.appendingPathComponent("\(id).json")
        var record = try readJournal(url, expectedID: UUID(uuidString: id))
        guard let position = record.attempts?.firstIndex(where: { $0.id == attemptID }) else {
            throw RecorderError.recordingStorageFailed("识别会话没有对应的处理记录。")
        }
        record.attempts?[position].stages.asrSessions = sessions
        try writeJournal(record)
        indexHistoryTimestamp(id: UUID(uuidString: id)!, timestamp: record.timestamp)
    }

    private static func checksum(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Import external audio once, before processing, so every attempt keeps one
    /// owned audio identity. Original files are never removed.
    func adopt(_ audio: RecordedAudio) throws -> RecordedAudio {
        if audio.fileURL.deletingLastPathComponent().standardizedFileURL == audioDirectoryURL.standardizedFileURL {
            return audio
        }
        let destination = try beginRecording()
        let source = try FileHandle(forReadingFrom: audio.fileURL)
        let target = try FileHandle(forWritingTo: destination)
        defer { try? source.close(); try? target.close() }
        while let bytes = try source.read(upToCount: 65_536), !bytes.isEmpty { try target.write(contentsOf: bytes) }
        try target.synchronize()
        var owned = audio
        owned = RecordedAudio(fileURL: destination, durationMs: audio.durationMs,
            localTranscript: audio.localTranscript, previewText: audio.previewText, cloudTranscript: audio.cloudTranscript,
            isPartialReplay: audio.isPartialReplay)
        try finishRecording(owned, outcome: "recorded")
        return owned
    }

    func loadRecent(limit: Int = 10) throws -> [RecoveryRecord] {
        try loadPage(offset: 0, limit: limit).records
    }

    @discardableResult func prepareHistoryIndex() throws -> RecoveryHistoryIndexPreparation {
        try prepareHistoryIndex(limit: nil as Int?)
    }

    func historyIndexStatus() throws -> RecoveryHistoryIndexStatus {
        lock.lock(); defer { lock.unlock() }
        let indexedTimestamps = loadHistoryTimestampIndex()
        let journalIDs = Set(journalFileEntries().keys)
        let legacyIDs = legacyHistoryRecordIDs()
        let candidateIDs = journalIDs.union(legacyIDs)
        let trusted = indexedTimestamps.filter { entry in
            guard entry.value.timestampIsVerified || entry.value.unreadable else { return false }
            if journalIDs.contains(entry.key) { return true }
            return legacyIDs.contains(entry.key)
        }
        return RecoveryHistoryIndexStatus(
            isComplete: trusted.count == candidateIDs.count,
            trustedRecordCount: trusted.count,
            candidateRecordCount: candidateIDs.count,
            trustedIDs: Set(trusted.keys),
            candidateIDs: candidateIDs
        )
    }

    @discardableResult func prepareHistoryIndex(limit: Int, isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> RecoveryHistoryIndexPreparation {
        try prepareHistoryIndex(limit: Optional(max(0, limit)), isCancelled: isCancelled)
    }

    @discardableResult func prepareHistoryIndexBatch(
        urls: [URL],
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) throws -> RecoveryHistoryIndexPreparation {
        lock.lock(); defer { lock.unlock() }
        let started = ProcessingTiming.now()
        let needsPreparationState = preparationEntries == nil
        let existingEntries = preparationEntries
        let existingJournalIDs = preparationJournalIDs
        let initialEntries = needsPreparationState ? loadHistoryTimestampIndex() : (existingEntries ?? [:])
        let initialJournalIDs = needsPreparationState ? Set(journalFileEntries().keys) : existingJournalIDs
        if preparationEntries == nil {
            preparationEntries = initialEntries
            preparationJournalIDs = initialJournalIDs
        }
        _ = try prepareHistoryIndexBatchLocked(urls: urls, isCancelled: isCancelled)
        var trustedIDs = Set(preparationEntries?.filter {
            $0.value.timestampIsVerified || $0.value.unreadable
        }.map(\.key) ?? [])
        var seed: [HistoryTimestampEntry] = []
        let needsLegacySeed = !legacySeedCompleted
        if needsLegacySeed {
            let legacy = legacyHistoryRecords()
            preparationLegacyIDs = Set(legacy.keys)
            let journalIDs = preparationJournalIDs
            seed = legacy.compactMap { id, record -> HistoryTimestampEntry? in
                guard !journalIDs.contains(id) else { return nil }
                return HistoryTimestampEntry(
                    id: id,
                    timestamp: record.timestamp,
                    modificationDate: .distantPast,
                    timestampIsVerified: true,
                    unreadable: false
                )
            }
            legacySeedCompleted = true
        } else {
            if preparationLegacyIDs.isEmpty { preparationLegacyIDs = legacyHistoryRecordIDs() }
        }
        trustedIDs.formUnion(seed.map { $0.id })
        if !seed.isEmpty { try appendTimestampEntries(seed) }
        let candidateIDs = preparationLegacyIDs.union(preparationJournalIDs)
        return RecoveryHistoryIndexPreparation(
            journalFilesRead: urls.count,
            hadIndexBefore: true,
            usedIndex: false,
            trustedIDs: trustedIDs,
            candidateIDs: candidateIDs,
            isComplete: trustedIDs.isSuperset(of: candidateIDs),
            indexMilliseconds: Int(ProcessingTiming.milliseconds(since: started)),
            indexBytesRead: historyReadStats.indexBytesRead,
            indexBytesWritten: historyReadStats.indexBytesWritten,
            indexBytesNetGrowth: historyReadStats.indexBytesNetGrowth
        )
    }

    private func prepareHistoryIndex(limit: Int?, isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> RecoveryHistoryIndexPreparation {
        lock.lock(); defer { lock.unlock() }
        let hadIndexBefore = fileManager.fileExists(atPath: historyTimestampIndexURL.path)
        let before = historyReadStats.indexBuildJournalFilesRead
        let candidates = try loadHistoryCandidatesUnlocked(limit: limit, isCancelled: isCancelled)
        let persistedTrustedIDs = Set(loadHistoryTimestampIndex().filter { $0.value.timestampIsVerified }.keys)
        trustedHistoryTimestamps = persistedTrustedIDs
        let completeSet = Set(journalFileEntries().keys).union(legacyHistoryRecordIDs())
        return RecoveryHistoryIndexPreparation(
            journalFilesRead: historyReadStats.indexBuildJournalFilesRead - before,
            hadIndexBefore: hadIndexBefore,
            usedIndex: candidates.allSatisfy { $0.timestampSource == .indexed },
            trustedIDs: trustedHistoryTimestamps,
            candidateIDs: completeSet,
            isComplete: trustedHistoryTimestamps == completeSet
        )
    }

    @discardableResult
    private func prepareHistoryIndex(urls: [URL], isCancelled: @escaping @Sendable () -> Bool) throws -> [HistoryTimestampEntry] {
        lock.lock(); defer { lock.unlock() }
        return try prepareHistoryIndexBatchLocked(urls: urls, isCancelled: isCancelled)
    }

    private func prepareHistoryIndexBatchLocked(urls: [URL], isCancelled: @escaping @Sendable () -> Bool) throws -> [HistoryTimestampEntry] {
        var updated = preparationEntries ?? loadHistoryTimestampIndex()
        preparationEntries = updated
        var accepted: [HistoryTimestampEntry] = []
        var returnedEntries: [HistoryTimestampEntry] = []
        try withRequiredPatchLock {
        for url in urls {
            try Task.checkCancellation()
            if isCancelled() { throw CancellationError() }
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            let modification = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let check = historyTimestampAndReadiness(from: url)
            let entry: HistoryTimestampEntry
            if let timestamp = check.timestamp, !check.unreadable {
                entry = HistoryTimestampEntry(
                    id: id,
                    timestamp: timestamp,
                    modificationDate: modification,
                    timestampIsVerified: true,
                    unreadable: false
                )
            } else {
                entry = HistoryTimestampEntry(
                    id: id,
                    timestamp: updated[id]?.timestamp ?? .distantPast,
                    modificationDate: modification,
                    timestampIsVerified: false,
                    unreadable: true
                )
            }
            updated[id] = entry
            accepted.append(entry)
        }
        let batchEntries = accepted
        returnedEntries = batchEntries
        if !batchEntries.isEmpty {
            let stillCurrent = batchEntries.filter { entry in
                guard let url = urls.first(where: { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) == entry.id }) else { return false }
                let current = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return current == entry.modificationDate
            }
            try appendTimestampEntriesUnlocked(stillCurrent)
            for entry in batchEntries where !stillCurrent.contains(where: { $0.id == entry.id }) {
                updated.removeValue(forKey: entry.id)
            }
            for entry in stillCurrent { updated[entry.id] = entry }
            preparationEntries = updated
        }
        }
        trustedHistoryTimestamps = Set(updated.filter { $0.value.timestampIsVerified }.keys)
        return returnedEntries
    }

    private func historyIndexStatusPreparation() throws -> RecoveryHistoryIndexPreparation {
        let status = try historyIndexStatus()
        return RecoveryHistoryIndexPreparation(
            journalFilesRead: 0,
            hadIndexBefore: true,
            usedIndex: false,
            trustedIDs: status.trustedIDs,
            candidateIDs: status.candidateIDs,
            isComplete: status.isComplete
        )
    }

    func loadPage(offset: Int, limit: Int) throws -> RecoveryRecordPage {
        lock.lock()
        defer { lock.unlock() }
        guard offset >= 0, limit > 0 else {
            return RecoveryRecordPage(records: [], offset: max(0, offset), totalCount: 0)
        }
        // Select by journal metadata first. Restoring every historic vocabulary
        // snapshot merely to display ten rows caused multi-second Settings hangs.
        let candidates = try loadAllUnlocked(hydrateSnapshots: false).sorted { $0.timestamp > $1.timestamp }
        var recent: [RecoveryRecord] = []
        var skipped = 0
        for record in candidates {
            guard let restored = try? hydrate(record) else {
                unreadableJournalIDs.insert(record.id)
                continue
            }
            if skipped < offset {
                skipped += 1
                continue
            }
            recent.append(restored)
            if recent.count == limit { break }
        }
        return RecoveryRecordPage(records: recent.reversed(), offset: offset, totalCount: candidates.count)
    }

    func loadHistoryIndex() throws -> RecoveryHistoryIndex {
        lock.lock(); defer { lock.unlock() }
        let (records, unreadable) = try loadHistorySummaryRecordsUnlocked()
        unreadableJournalIDs = unreadable
        return RecoveryHistoryIndex(
            records: records
                .map { RecoveryHistorySummary(record: $0, recoveryDirectoryURL: directoryURL) }
                .sorted { $0.timestamp > $1.timestamp },
            unreadableCount: unreadable.count
        )
    }

    func loadHistoryPage(
        limit: Int,
        after cursor: RecoveryHistoryPageCursor?,
        filter: HistoryFilter,
        query: String
    ) throws -> RecoveryHistoryIndexPage {
        try Task.checkCancellation()
        lock.lock(); defer { lock.unlock() }
        guard limit > 0 else {
            return RecoveryHistoryIndexPage(records: [], totalCount: 0, unreadableCount: unreadableJournals, nextCursor: nil)
        }

        let candidates = try loadHistoryCandidatesUnlocked()
        unreadableJournalIDs = Set(candidates.filter(\.unreadable).map(\.id))
        let start: Int
        if let cursor {
            start = candidates.firstIndex {
                cursor.sortsAfter($0.timestamp, id: $0.id)
            } ?? candidates.count
        } else {
            start = 0
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var records: [RecoveryHistorySummary] = []
        var lastExamined: Int?
        if start < candidates.count {
            for index in start..<candidates.count {
                try Task.checkCancellation()
                lastExamined = index
                let candidate = candidates[index]
                if candidate.unreadable {
                    unreadableJournalIDs.insert(candidate.id)
                    continue
                }
                guard let record = try? historyRecord(for: candidate) else {
                    unreadableJournalIDs.insert(candidate.id)
                    markHistoryUnreadable(candidate.id)
                    continue
                }
                unreadableJournalIDs.remove(candidate.id)
                guard filter.includes(outcome: record.outcome),
                      needle.isEmpty || historyMatches(record: record, query: needle) else {
                    continue
                }
                let summary = RecoveryHistorySummary(
                    record: record,
                    recoveryDirectoryURL: directoryURL,
                    audioAvailable: candidate.audioAvailable
                )
                historyReadStats.summaryRecordsRead += 1
                records.append(summary)
                if records.count == limit { break }
            }
        }

        let hasMore = lastExamined.map { $0 + 1 < candidates.count } ?? false
        let next = hasMore
            ? lastExamined.map {
                let candidate = candidates[$0]
                return RecoveryHistoryPageCursor(sortDate: candidate.timestamp, id: candidate.id)
            }
            : nil
        return RecoveryHistoryIndexPage(
            records: records,
            totalCount: candidates.count,
            unreadableCount: unreadableJournals,
            nextCursor: next
        )
    }

    func historyReadStatsSnapshot() -> RecoveryHistoryReadStats {
        lock.lock(); defer { lock.unlock() }
        return historyReadStats
    }

    func loadRecord(id: UUID) throws -> RecoveryRecord? {
        lock.lock(); defer { lock.unlock() }
        let url = journalDirectoryURL.appendingPathComponent("\(id.uuidString).json")
        if fileManager.fileExists(atPath: url.path) {
            return try readJournal(url, expectedID: id)
        }
        // Legacy index-only records have no per-record journal yet were
        // readable in the previous history page. Keep opening them read-only.
        if let legacy = try loadAllUnlocked(hydrateSnapshots: false).first(where: { $0.id == id }) {
            return try hydrate(legacy)
        }
        return nil
    }

    /// Called once on normal launch, never while a recorder owns an open WAV.
    func recoverInterruptedRecordings() throws {
        lock.lock()
        defer { lock.unlock() }
        try prepareDirectories()
        let records = try loadAllUnlocked(hydrateSnapshots: false)
        // A present but damaged journal is authoritative. Never mistake its WAV
        // for an orphan or overwrite the original audit with a synthetic record.
        let journalIDs = try Set(fileManager.contentsOfDirectory(at: journalDirectoryURL, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
        let ids = Set(records.map(\.id)).union(journalIDs)
        var interrupted = records.filter { ["recording", "recorded", "processing", "readyToInject"].contains($0.outcome) }
        // A crash between file creation and journal creation must not hide the audio.
        for url in try fileManager.contentsOfDirectory(at: audioDirectoryURL, includingPropertiesForKeys: [.creationDateKey])
            where url.pathExtension == "wav" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), !ids.contains(id) else { continue }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            interrupted.append(RecoveryRecord(id: id, timestamp: date, audioFileName: url.lastPathComponent,
                audioDurationMs: 0, asrText: nil, polishText: nil, appName: nil, appBundleIdentifier: nil,
                outcome: "recording", errorMessage: nil))
        }
        for compactRecord in interrupted {
            guard let record = try? hydrate(compactRecord) else { continue }
            let url = record.audioURL(baseDirectory: directoryURL)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            let duration = try InterruptedWAVRecovery.repair(url: url) ?? record.audioDurationMs
            let unknownOutput = record.outcome == "readyToInject"
            var attempts = record.attempts
            if let last = attempts?.indices.last { attempts?[last].outcome = unknownOutput ? "outputUnknown" : "interrupted" }
            let repaired = RecoveryRecord(id: record.id, timestamp: record.timestamp,
                audioFileName: record.audioFileName, audioDurationMs: duration,
                asrText: record.asrText, polishText: record.polishText, appName: record.appName,
                appBundleIdentifier: record.appBundleIdentifier, outcome: unknownOutput ? "outputUnknown" : "interrupted",
                errorMessage: unknownOutput ? "上次输出状态未知；请先核对目标，避免重复输出。" : "录音或处理被中断；已保留原始音频，可复制或重试。",
                snapshot: record.snapshot, attempts: attempts, injectionSnapshot: record.injectionSnapshot,
                audioSHA256: try Self.checksum(url), parentRecordID: record.parentRecordID)
            try writeJournal(repaired)
            indexHistoryTimestamp(id: repaired.id, timestamp: repaired.timestamp)
        }
    }

    private func prepareDirectories() throws {
        for url in [directoryURL, audioDirectoryURL, journalDirectoryURL] {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }

    private func loadAllUnlocked(hydrateSnapshots: Bool = true) throws -> [RecoveryRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [UUID: RecoveryRecord] = [:]
        // Read the old index without pruning or rewriting the user's existing archive.
        let indexURL = directoryURL.appendingPathComponent("recovery-history.jsonl")
        if fileManager.fileExists(atPath: indexURL.path) {
            for line in try String(contentsOf: indexURL, encoding: .utf8).split(separator: "\n") {
                if let record = try? decoder.decode(RecoveryRecord.self, from: Data(line.utf8)) {
                    records[record.id] = record
                }
            }
        }
        var unreadableRecordIDs = Set<UUID>()
        if fileManager.fileExists(atPath: journalDirectoryURL.path) {
            for url in try fileManager.contentsOfDirectory(at: journalDirectoryURL, includingPropertiesForKeys: nil)
                where url.pathExtension == "json" {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
                // Suppress even a same-ID legacy index entry when the newer
                // authoritative journal cannot be decoded or hydrated.
                records.removeValue(forKey: id)
                if let record = try? readJournal(url, expectedID: id, hydrateSnapshots: hydrateSnapshots) {
                    records[record.id] = record
                } else { unreadableRecordIDs.insert(id) }
            }
        }
        if unreadableRecordIDs != unreadableJournalIDs {
            unreadableJournalIDs = unreadableRecordIDs
            if unreadableRecordIDs.count > 0 { logger.error("\(unreadableRecordIDs.count, privacy: .public) recovery journal(s) could not be read; original files retained, no fallback or orphan replacement.") }
        }
        return Array(records.values)
    }

    private func loadHistoryCandidatesUnlocked() throws -> [HistoryCandidate] {
        try loadHistoryCandidatesUnlocked(limit: nil, isCancelled: { false })
    }

    private func loadHistoryCandidatesUnlocked(limit: Int?, isCancelled: @escaping @Sendable () -> Bool) throws -> [HistoryCandidate] {
        try Task.checkCancellation()
        let audioDate = try? audioDirectoryURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let legacyIndexURL = directoryURL.appendingPathComponent("recovery-history.jsonl")
        let legacyDate = try? legacyIndexURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let journalURLs = (try? fileManager.contentsOfDirectory(
            at: journalDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ))?.filter { $0.pathExtension.lowercased() == "json" } ?? []
        let journalEntries = journalFileEntries()
        let indexSignature = Set(journalURLs.compactMap { url -> String? in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            let modification = journalEntries[id] ?? .distantPast
            return "\(url.lastPathComponent)-\(modification.timeIntervalSinceReferenceDate)"
        })
        if let historyCandidateCache,
           historyCandidateCache.audioDirectoryDate == audioDate,
           historyCandidateCache.legacyIndexDate == legacyDate,
           historyCandidateCache.indexSignature == indexSignature,
           !historyCandidateCache.candidates.contains(where: \.unreadable) {
            return historyCandidateCache.candidates
        }

        let indexedTimestamps = loadHistoryTimestampIndex()
        var updatedTimestamps = indexedTimestamps
        let trustedIDs = Set(indexedTimestamps.filter { $0.value.timestampIsVerified }.keys)
        trustedHistoryTimestamps = trustedIDs

        var legacyRecords: [UUID: RecoveryRecord] = [:]
        if fileManager.fileExists(atPath: legacyIndexURL.path),
           let contents = try? String(contentsOf: legacyIndexURL, encoding: .utf8) {
            for line in contents.split(separator: "\n") {
                guard let data = line.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let record = historySummaryRecord(from: object) else { continue }
                legacyRecords[record.id] = record
            }
        }

        for record in legacyRecords.values {
            let id = record.id
            guard journalEntries[id] == nil else { continue }
            let entry = HistoryTimestampEntry(
                id: id,
                timestamp: record.timestamp,
                modificationDate: .distantPast,
                timestampIsVerified: true,
                unreadable: false
            )
            if indexedTimestamps[id] != entry { updatedTimestamps[id] = entry }
        }
        trustedHistoryTimestamps = Set(updatedTimestamps.filter { $0.value.timestampIsVerified }.keys)

        var audioDates: [UUID: Date] = [:]
        if fileManager.fileExists(atPath: audioDirectoryURL.path) {
            let urls = try fileManager.contentsOfDirectory(
                at: audioDirectoryURL,
                includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
            for url in urls where url.pathExtension.lowercased() == "wav" {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                      let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]),
                      let date = values.creationDate ?? values.contentModificationDate else { continue }
                audioDates[id] = date
            }
        }

        var byID: [UUID: HistoryCandidate] = [:]
        for record in legacyRecords.values {
            byID[record.id] = HistoryCandidate(
                id: record.id,
                timestamp: record.timestamp,
                timestampSource: .legacyIndex,
                modificationDate: .distantPast,
                unreadable: false,
                sortID: record.id.uuidString,
                journalURL: nil,
                legacyRecord: record,
                audioAvailable: audioDates[record.id] != nil
            )
        }

        if fileManager.fileExists(atPath: journalDirectoryURL.path) {
            let urls: [URL]
            if let limit {
                let unverified = journalURLs.filter { url in
                    guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return false }
                    return !trustedIDs.contains(id)
                }
                urls = unverified.sorted { $0.lastPathComponent < $1.lastPathComponent }
                    .prefix(limit)
                    .map { $0 }
            } else {
                urls = try fileManager.contentsOfDirectory(
                    at: journalDirectoryURL,
                    includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )
            }
            for url in urls where url.pathExtension.lowercased() == "json" {
                try Task.checkCancellation()
                if isCancelled() { throw CancellationError() }
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
                let modificationDate = journalEntries[id] ?? .distantPast
                let indexedEntry = indexedTimestamps[id]
                let entryMatchesFile = indexedEntry?.modificationDate == modificationDate
                let revalidateUnreadable = indexedEntry?.unreadable == true
                let timestamp: Date
                let timestampSource: HistoryTimestampSource
                let unreadable: Bool
                if !revalidateUnreadable,
                   let indexedEntry, entryMatchesFile, indexedEntry.timestampIsVerified {
                    timestamp = indexedEntry.timestamp
                    timestampSource = .indexed
                    unreadable = indexedEntry.unreadable
                } else {
                    let timestampCheck = historyTimestampAndReadiness(from: url)
                    let journalTimestamp = timestampCheck.timestamp
                    timestamp = journalTimestamp
                        ?? legacyRecords[id]?.timestamp
                        ?? audioDates[id]
                        ?? .distantPast
                    timestampSource = journalTimestamp == nil
                        ? (legacyRecords[id] == nil ? .audioMetadata : .legacyIndex)
                        : .journal
                    unreadable = timestampCheck.unreadable
                }
                let effectiveModificationDate = modificationDate
                let entry = HistoryTimestampEntry(
                    id: id,
                    timestamp: timestamp,
                    modificationDate: effectiveModificationDate,
                    timestampIsVerified: true,
                    unreadable: unreadable
                )
                if indexedTimestamps[id] != entry {
                    updatedTimestamps[id] = entry
                }
                byID[id] = HistoryCandidate(
                    id: id,
                    timestamp: timestamp,
                    timestampSource: timestampSource,
                    modificationDate: effectiveModificationDate,
                    unreadable: unreadable,
                    sortID: id.uuidString,
                    journalURL: url,
                    legacyRecord: legacyRecords[id],
                    audioAvailable: audioDates[id] != nil
                )
            }
        }

        let candidates = byID.values.sorted {
            if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
            return $0.sortID > $1.sortID
        }
        if limit == nil {
            historyCandidateCache = HistoryCandidateCache(
                audioDirectoryDate: audioDate,
                legacyIndexDate: legacyDate,
                indexSignature: indexSignature,
                candidates: candidates
            )
        }
        if updatedTimestamps != indexedTimestamps {
            saveHistoryTimestampIndex(updatedTimestamps)
        }
        return candidates
    }

    private func journalFileEntries() -> [UUID: Date] {
        let entries = journalFileEntriesWithURLs()
        return entries.ids
    }

    private func journalFileEntriesWithURLs() -> (ids: [UUID: Date], urls: [URL]) {
        historyReadStats.journalDirectoryScans += 1
        guard let urls = try? fileManager.contentsOfDirectory(
            at: journalDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return ([:], []) }
        var entries: [UUID: Date] = [:]
        for url in urls where url.pathExtension.lowercased() == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            entries[id] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return (entries, urls)
    }

    private func legacyHistoryRecordIDs() -> Set<UUID> {
        Set(legacyHistoryRecords().keys)
    }

    private func legacyHistoryRecords() -> [UUID: RecoveryRecord] {
        let indexURL = directoryURL.appendingPathComponent("recovery-history.jsonl")
        guard let contents = try? String(contentsOf: indexURL, encoding: .utf8) else { return [:] }
        var records: [UUID: RecoveryRecord] = [:]
        for line in contents.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let record = historySummaryRecord(from: object) else { continue }
            records[record.id] = record
        }
        return records
    }

    private func legacyHistoryRecord(id: UUID) throws -> RecoveryRecord? {
        let indexURL = directoryURL.appendingPathComponent("recovery-history.jsonl")
        guard fileManager.fileExists(atPath: indexURL.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let contents = try String(contentsOf: indexURL, encoding: .utf8)
        var match: RecoveryRecord?
        for line in contents.split(separator: "\n") {
            guard let record = try? decoder.decode(RecoveryRecord.self, from: Data(line.utf8)),
                  record.id == id else { continue }
            match = record
        }
        return match
    }

    private func loadHistoryTimestampIndex() -> [UUID: HistoryTimestampEntry] {
        let data = try? Data(contentsOf: historyTimestampIndexURL)
        historyReadStats.indexReads += 1
        historyReadStats.indexBytesRead += data?.count ?? 0
        let entries: [HistoryTimestampEntry]
        if let data, let decoded = try? timestampIndexDecoder.decode([HistoryTimestampEntry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
        let knownFiles = journalFileEntries()
        let legacyIDs = legacyHistoryRecordIDs()
        var candidates: [UUID: HistoryTimestampEntry] = [:]
        var existingSequence = 0
        var unreadableByID: [UUID: HistoryTimestampEntry] = [:]
        var entriesByID: [UUID: [HistoryTimestampEntry]] = [:]
        for entry in entries {
            entriesByID[entry.id, default: []].append(entry)
            if entry.unreadable { unreadableByID[entry.id] = entry }
        }
        var conflictingIDs: Set<UUID> = []
        for (id, variants) in entriesByID {
            let validVariants = variants.filter {
                Self.timestampEntryIsValid($0, knownFiles: knownFiles, legacyIDs: legacyIDs)
            }
            if Set(validVariants.map(\.timestamp)).count > 1 { conflictingIDs.insert(id) }
            candidates[id] = variants.last
        }
        let patchData = try? Data(contentsOf: historyTimestampPatchURL)
        historyReadStats.indexReads += 1
        historyReadStats.indexBytesRead += patchData?.count ?? 0
        if patchData != nil { historyReadStats.indexDecodes += 1 }
        var patchLineCount = 0
        var patchByID: [UUID: HistoryTimestampPatch] = [:]
        if let patchData,
           let lines = String(data: patchData, encoding: .utf8)?
            .split(separator: "\n")
            .compactMap({ line -> HistoryTimestampPatch? in
                try? timestampIndexDecoder.decode(HistoryTimestampPatch.self, from: Data(line.utf8))
            }) {
            patchLineCount = lines.count
            for line in lines {
                existingSequence = max(existingSequence, line.sequence)
                if let current = patchByID[line.id], current.sequence >= line.sequence { continue }
                patchByID[line.id] = line
            }
            for patch in patchByID.values {
                let entry = patch.entry
                candidates[patch.id] = entry
                if entry.unreadable { unreadableByID[patch.id] = entry }
                else { unreadableByID.removeValue(forKey: patch.id) }
            }
        }
        for (id, patch) in patchByID where entrySequenceConflict(patch, variants: entriesByID[id] ?? []) {
            conflictingIDs.insert(id)
        }
        for id in conflictingIDs where knownFiles[id] != nil {
            let url = journalDirectoryURL.appendingPathComponent("\(id.uuidString).json")
            let check = historyTimestampAndReadiness(from: url)
            if let timestamp = check.timestamp, !check.unreadable, let current = candidates[id] {
                candidates[id] = HistoryTimestampEntry(
                    id: id,
                    timestamp: timestamp,
                    modificationDate: current.modificationDate,
                    timestampIsVerified: true,
                    unreadable: false
                )
            }
        }
        var valid: [UUID: HistoryTimestampEntry] = [:]
        for entry in candidates.values {
            let journalMatches = knownFiles[entry.id].map { $0 == entry.modificationDate } == true
            let legacyMatches = legacyIDs.contains(entry.id) && entry.modificationDate == .distantPast
            if journalMatches || legacyMatches { valid[entry.id] = entry }
        }
        if patchLineCount >= Self.timestampPatchCompactionThreshold,
           patchLineCount >= entries.count + 1 {
            var compacted = valid
            for patch in patchByID.values {
                guard Self.timestampEntryIsValid(patch.entry, knownFiles: knownFiles, legacyIDs: legacyIDs) else { continue }
                compacted[patch.id] = patch.entry
            }
            saveHistoryTimestampIndex(compacted)
        } else if valid.count != candidates.count {
            saveHistoryTimestampIndex(valid)
        }
        timestampPatchSequence = existingSequence
        if let afterCandidatesBuilt = indexIOProbe.afterCandidatesBuilt { afterCandidatesBuilt() }
        return valid
    }

    private func saveHistoryTimestampIndex(_ entries: [UUID: HistoryTimestampEntry], synchronize: Bool = true) {
        let started = ProcessingTiming.now()
        do {
            try withRequiredPatchLock {
                if let beforeCompaction = indexIOProbe.beforeCompaction {
                    indexIOProbe.compactionReadCount += 1
                    beforeCompaction()
                }

                // A missing base is a fresh index and may be created from patches.
                // An existing but unreadable base must be preserved untouched.
                let baseExists = fileManager.fileExists(atPath: historyTimestampIndexURL.path)
                let baseData: Data?
                if baseExists {
                    do {
                        baseData = try Data(contentsOf: historyTimestampIndexURL)
                    } catch {
                        return
                    }
                    historyReadStats.indexReads += 1
                    historyReadStats.indexBytesRead += baseData?.count ?? 0
                } else {
                    baseData = nil
                }
                if let afterBaseRead = indexIOProbe.afterBaseRead { afterBaseRead() }

                let patchExists = fileManager.fileExists(atPath: historyTimestampPatchURL.path)
                guard patchExists else {
                    let knownFiles = journalFileEntries()
                    let legacyIDs = legacyHistoryRecordIDs()
                    var merged = entries
                    if let baseData {
                        guard let currentBase = try? timestampIndexDecoder.decode([HistoryTimestampEntry].self, from: baseData) else { return }
                        historyReadStats.indexDecodes += 1
                        for entry in currentBase
                            where Self.timestampEntryIsValid(entry, knownFiles: knownFiles, legacyIDs: legacyIDs) {
                            if merged[entry.id] == nil || entry.timestampIsVerified { merged[entry.id] = entry }
                        }
                    }
                    for id in merged.keys where
                        !Self.timestampEntryIsValid(merged[id]!, knownFiles: knownFiles, legacyIDs: legacyIDs) {
                        merged.removeValue(forKey: id)
                    }
                    let verifiedBase = try? Data(contentsOf: historyTimestampIndexURL)
                    historyReadStats.indexReads += 1
                    historyReadStats.indexBytesRead += verifiedBase?.count ?? 0
                    guard verifiedBase == baseData else { return }
                    guard let mergedData = try? timestampIndexEncoder.encode(Array(merged.values)),
                          (try? mergedData.write(to: historyTimestampIndexURL, options: .atomic)) != nil else { return }
                    historyReadStats.indexWrites += 1
                    historyReadStats.indexBytesWritten += mergedData.count
                    try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyTimestampIndexURL.path)
                    if synchronize { try? Self.synchronize(historyTimestampIndexURL) }
                    return
                }
                guard let baseData else { return }
                guard let freshBase = try? timestampIndexDecoder.decode([HistoryTimestampEntry].self, from: baseData) else { return }
                historyReadStats.indexDecodes += 1
                let patchData: Data
                do {
                    patchData = try Data(contentsOf: historyTimestampPatchURL)
                } catch {
                    return
                }
                historyReadStats.indexReads += 1
                historyReadStats.indexBytesRead += patchData.count

                let knownFiles = journalFileEntries()
                let legacyIDs = legacyHistoryRecordIDs()
                var merged = entries
                var candidates = entries
                for entry in freshBase {
                    if candidates[entry.id] == nil || entry.timestampIsVerified {
                        candidates[entry.id] = entry
                    }
                }
                var patchByID: [UUID: HistoryTimestampPatch] = [:]
                for line in String(data: patchData, encoding: .utf8)?.split(separator: "\n") ?? [] {
                    guard let patch = try? timestampIndexDecoder.decode(HistoryTimestampPatch.self, from: Data(line.utf8)) else { continue }
                    timestampPatchSequence = max(timestampPatchSequence, patch.sequence)
                    if let current = patchByID[patch.id], current.sequence >= patch.sequence { continue }
                    patchByID[patch.id] = patch
                }
                for (id, patch) in patchByID {
                    candidates[id] = patch.entry
                }
                for (id, entry) in candidates {
                    guard Self.timestampEntryIsValid(entry, knownFiles: knownFiles, legacyIDs: legacyIDs) else {
                        merged.removeValue(forKey: id)
                        continue
                    }
                    if merged[id] == nil || patchByID[id] != nil || entry.timestampIsVerified {
                        merged[id] = entry
                    }
                }

                // Re-read both files under the lock; skip this compaction if either
                // changed instead of retrying against probe-driven snapshots.
                guard (try? Data(contentsOf: historyTimestampIndexURL)) == baseData,
                      (try? Data(contentsOf: historyTimestampPatchURL)) == patchData else { return }
                guard let mergedData = try? timestampIndexEncoder.encode(Array(merged.values)),
                      (try? mergedData.write(to: historyTimestampIndexURL, options: .atomic)) != nil else { return }
                historyReadStats.indexWrites += 1
                historyReadStats.indexBytesWritten += mergedData.count
                try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyTimestampIndexURL.path)
                if synchronize { try? Self.synchronize(historyTimestampIndexURL) }
                try? fileManager.removeItem(at: historyTimestampPatchURL)
            }
        } catch {
            return
        }
        historyReadStats.indexMilliseconds += Int(ProcessingTiming.milliseconds(since: started))
    }

    private static func timestampEntryIsValid(
        _ entry: HistoryTimestampEntry,
        knownFiles: [UUID: Date],
        legacyIDs: Set<UUID>
    ) -> Bool {
        let journalMatches = knownFiles[entry.id].map { $0 == entry.modificationDate } == true
        let legacyMatches = legacyIDs.contains(entry.id) && entry.modificationDate == .distantPast
        return journalMatches || legacyMatches
    }

    private func entrySequenceConflict(
        _ patch: HistoryTimestampPatch,
        variants: [HistoryTimestampEntry]
    ) -> Bool {
        guard patch.timestampIsVerified else { return false }
        return variants.contains { $0.timestampIsVerified && $0.timestamp != patch.timestamp }
    }

    private func appendTimestampEntries(_ entries: [HistoryTimestampEntry]) throws {
        try withRequiredPatchLock { try appendTimestampEntriesUnlocked(entries) }
    }

    private func appendTimestampEntriesUnlocked(_ entries: [HistoryTimestampEntry]) throws {
        var appended: [HistoryTimestampEntry] = []
        if !fileManager.fileExists(atPath: historyTimestampPatchURL.path) {
            guard fileManager.createFile(atPath: historyTimestampPatchURL.path, contents: Data(), attributes: [.posixPermissions: 0o600]) else {
                throw RecorderError.recordingStorageFailed("历史索引写入失败")
            }
        }
        if !fileManager.fileExists(atPath: historyTimestampIndexURL.path) {
            guard let data = try? timestampIndexEncoder.encode([HistoryTimestampEntry]()),
                  (try? data.write(to: historyTimestampIndexURL, options: .atomic)) != nil else {
                throw RecorderError.recordingStorageFailed("历史索引写入失败")
            }
            historyReadStats.indexWrites += 1
            historyReadStats.indexBytesWritten += data.count
            historyReadStats.indexBytesNetGrowth += data.count
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyTimestampIndexURL.path)
        }
        synchronizePatchSequenceUnlocked()
        let tail = patchTailStateUnlocked()
        historyReadStats.indexReads += tail.reads
        historyReadStats.indexBytesRead += tail.bytesRead
        historyReadStats.indexDecodes += tail.decodes
        guard let handle = try? FileHandle(forWritingTo: historyTimestampPatchURL) else {
            throw RecorderError.recordingStorageFailed("历史索引写入失败")
        }
        defer { try? handle.close() }
        try? handle.seek(toOffset: handle.seekToEnd())
        if let last = tail.lastByte, last != 0x0A {
            guard (try? handle.write(contentsOf: Data([0x0A]))) != nil else {
                throw RecorderError.recordingStorageFailed("历史索引写入失败")
            }
            historyReadStats.indexWrites += 1
            historyReadStats.indexBytesWritten += 1
            historyReadStats.indexBytesNetGrowth += 1
        }
        for entry in entries {
            timestampPatchSequence += 1
            let patch = HistoryTimestampPatch(
                id: entry.id,
                timestamp: entry.timestamp,
                modificationTime: entry.modificationTime,
                timestampIsVerified: entry.timestampIsVerified,
                unreadable: entry.unreadable,
                sequence: timestampPatchSequence
            )
            guard appendPatchLocked(patch, handle: handle) else {
                throw RecorderError.recordingStorageFailed("历史索引写入失败")
            }
            appended.append(entry)
        }
        preparationEntries = mergePreparedEntries(appended, into: preparationEntries)
        try? Self.synchronize(historyTimestampPatchURL)
    }

    private func mergePreparedEntries(_ entries: [HistoryTimestampEntry], into current: [UUID: HistoryTimestampEntry]?) -> [UUID: HistoryTimestampEntry] {
        var merged = current ?? [:]
        for entry in entries { merged[entry.id] = entry }
        trustedHistoryTimestamps = Set(merged.filter { $0.value.timestampIsVerified || $0.value.unreadable }.keys)
        return merged
    }

    private func nextTimestampPatchSequence() -> Int {
        timestampPatchSequence += 1
        return timestampPatchSequence
    }

    private func indexHistoryTimestamp(id: UUID, timestamp: Date) {
        let url = journalDirectoryURL.appendingPathComponent("\(id.uuidString).json")
        let modificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let patch = HistoryTimestampPatch(
            id: id,
            timestamp: timestamp,
            modificationTime: modificationDate.timeIntervalSinceReferenceDate,
            timestampIsVerified: true,
            unreadable: false,
            sequence: timestampPatchSequence + 1
        )
        unreadableJournalIDs.remove(id)
        if let position = historyCandidateCache?.candidates.firstIndex(where: { $0.id == id }) {
            historyCandidateCache?.candidates[position].timestamp = timestamp
            historyCandidateCache?.candidates[position].modificationDate = modificationDate
            historyCandidateCache?.candidates[position].unreadable = false
        }
        let signature = "\(id.uuidString)-\(modificationDate.timeIntervalSinceReferenceDate)"
        historyCandidateCache?.indexSignature.insert(signature)
        do { try withRequiredPatchLock {
            if !fileManager.fileExists(atPath: historyTimestampIndexURL.path),
               let data = try? timestampIndexEncoder.encode([HistoryTimestampEntry]()),
               (try? data.write(to: historyTimestampIndexURL, options: .atomic)) != nil {
                historyReadStats.indexWrites += 1
                historyReadStats.indexBytesWritten += data.count
                historyReadStats.indexBytesNetGrowth += data.count
                try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyTimestampIndexURL.path)
            }
            appendHistoryTimestampPatchUnlocked(patch)
        } } catch { return }
    }

    private func appendHistoryTimestampPatch(_ patch: HistoryTimestampPatch) {
        let started = ProcessingTiming.now()
        do { try withRequiredPatchLock { appendHistoryTimestampPatchUnlocked(patch) } } catch { return }
        historyReadStats.indexMilliseconds += Int(ProcessingTiming.milliseconds(since: started))
    }

    private func appendHistoryTimestampPatchUnlocked(_ patch: HistoryTimestampPatch) {
        synchronizePatchSequenceUnlocked()
        let tail = patchTailStateUnlocked()
        historyReadStats.indexReads += tail.reads
        historyReadStats.indexBytesRead += tail.bytesRead
        historyReadStats.indexDecodes += tail.decodes
        let descriptor = historyTimestampPatchURL.path.withCString { path in
            Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND, mode_t(0o600))
        }
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        if let last = tail.lastByte, last != 0x0A {
            guard (try? handle.write(contentsOf: Data([0x0A]))) != nil else { return }
            historyReadStats.indexWrites += 1
            historyReadStats.indexBytesWritten += 1
            historyReadStats.indexBytesNetGrowth += 1
        }
        var entry = patch
        timestampPatchSequence += 1
        entry.sequence = timestampPatchSequence
        _ = appendPatchLocked(entry, handle: handle)
        try? Self.synchronize(historyTimestampPatchURL)
    }

    private func appendPatchLocked(_ patch: HistoryTimestampPatch, handle: FileHandle) -> Bool {
        guard var data = try? timestampIndexEncoder.encode(patch) else { return false }
        data.append(0x0A)
        guard (try? handle.write(contentsOf: data)) != nil else { return false }
        let bytes = data.count
        historyReadStats.indexWrites += 1
        historyReadStats.indexBytesWritten += bytes
        historyReadStats.indexBytesNetGrowth += bytes
        return true
    }

    private nonisolated var timestampIndexDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private nonisolated var timestampIndexEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func markHistoryUnreadable(_ id: UUID) {
        unreadableJournalIDs.insert(id)
        guard let cache = historyCandidateCache else { return }
        var candidates = cache.candidates
        guard let position = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[position].unreadable = true
        let signature = cache.indexSignature.union([
            "\(id.uuidString)-\(candidates[position].modificationDate.timeIntervalSinceReferenceDate)"
        ])
        historyCandidateCache = HistoryCandidateCache(
            audioDirectoryDate: cache.audioDirectoryDate,
            legacyIndexDate: cache.legacyIndexDate,
            indexSignature: signature,
            candidates: candidates
        )
    }

    private func historySummaryRecord(for candidate: HistoryCandidate) throws -> RecoveryHistorySummary {
        let record = try historyRecord(for: candidate)
        historyReadStats.summaryRecordsRead += 1
        return RecoveryHistorySummary(
            record: record,
            recoveryDirectoryURL: directoryURL,
            audioAvailable: candidate.audioAvailable
        )
    }

    private func historyRecord(for candidate: HistoryCandidate) throws -> RecoveryRecord {
        if let journalURL = candidate.journalURL {
            let data = try? Data(contentsOf: journalURL)
            historyReadStats.journalFilesRead += 1
            guard let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let record = historySummaryRecord(from: object),
                  record.id == candidate.id else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return record
        }
        guard let legacyRecord = candidate.legacyRecord else {
            throw CocoaError(.fileNoSuchFile)
        }
        return legacyRecord
    }

    private nonisolated func historyMatches(record: RecoveryRecord, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return historySearchText(record: record).contains(query)
    }

    private func loadHistorySummaryRecordsUnlocked() throws -> ([RecoveryRecord], Set<UUID>) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var byID: [UUID: RecoveryRecord] = [:]

        let indexURL = directoryURL.appendingPathComponent("recovery-history.jsonl")
        if fileManager.fileExists(atPath: indexURL.path),
           let contents = try? String(contentsOf: indexURL, encoding: .utf8) {
            for line in contents.split(separator: "\n") {
                guard let data = line.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let record = historySummaryRecord(from: object) else { continue }
                byID[record.id] = record
            }
        }

        var unreadableRecordIDs = Set<UUID>()
        if fileManager.fileExists(atPath: journalDirectoryURL.path) {
            for url in try fileManager.contentsOfDirectory(at: journalDirectoryURL, includingPropertiesForKeys: nil)
                where url.pathExtension == "json" {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
                byID.removeValue(forKey: id)
                guard let data = try? Data(contentsOf: url),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let record = historySummaryRecord(from: object),
                      record.id == id else {
                    unreadableRecordIDs.insert(id)
                    continue
                }
                byID[record.id] = record
            }
        }
        return (Array(byID.values), unreadableRecordIDs)
    }

    private func historyTimestamp(from url: URL) -> Date? {
        historyTimestampAndReadiness(from: url).timestamp
    }

    private func historyTimestampAndReadiness(from url: URL) -> (timestamp: Date?, unreadable: Bool) {
        guard let data = try? Data(contentsOf: url) else {
            return (nil, true)
        }
        historyReadStats.indexBuildJournalFilesRead += 1
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let timestamp = historyDate(object["timestamp"]),
              let idString = object["id"] as? String,
              idString.caseInsensitiveCompare(url.deletingPathExtension().lastPathComponent) == .orderedSame,
              UUID(uuidString: idString) != nil,
              object["audioFileName"] is String else {
            return (nil, true)
        }
        return (timestamp, false)
    }

    private func historySummaryRecord(from object: [String: Any]) -> RecoveryRecord? {
        guard let idString = object["id"] as? String,
              let id = UUID(uuidString: idString),
              let audioFileName = object["audioFileName"] as? String else { return nil }
        let timestamp = historyDate(object["timestamp"]) ?? Date(timeIntervalSince1970: 0)
        let attempts = (object["attempts"] as? [[String: Any]] ?? []).compactMap(historySummaryAttempt)
        let snapshot = (object["snapshot"] as? [String: Any]).map(historySummaryConfig)
            ?? attempts.last?.snapshot
        return RecoveryRecord(
            id: id,
            timestamp: timestamp,
            audioFileName: audioFileName,
            audioDurationMs: object["audioDurationMs"] as? Int ?? 0,
            asrText: object["asrText"] as? String,
            polishText: object["polishText"] as? String,
            appName: object["appName"] as? String,
            appBundleIdentifier: object["appBundleIdentifier"] as? String,
            outcome: object["outcome"] as? String ?? "unknown",
            errorMessage: object["errorMessage"] as? String,
            snapshot: snapshot,
            attempts: attempts.isEmpty ? nil : attempts,
            injectionSnapshot: nil,
            audioSHA256: object["audioSHA256"] as? String,
            parentRecordID: (object["parentRecordID"] as? String).flatMap(UUID.init(uuidString:))
        )
    }

    private func historySummaryAttempt(from object: [String: Any]) -> DictationAttempt? {
        guard let idString = object["id"] as? String,
              let id = UUID(uuidString: idString),
              let snapshotObject = object["snapshot"] as? [String: Any],
              let stagesObject = object["stages"] as? [String: Any] else { return nil }
        return DictationAttempt(
            id: id,
            startedAt: historyDate(object["startedAt"]) ?? Date(timeIntervalSince1970: 0),
            snapshot: historySummaryConfig(snapshotObject),
            stages: historySummaryStages(stagesObject),
            outcome: object["outcome"] as? String ?? "unknown",
            injectionSnapshot: nil,
            schemaVersion: object["schemaVersion"] as? Int,
            kind: (object["kind"] as? String).flatMap(DictationAttemptKind.init(rawValue:))
        )
    }

    private func historySummaryConfig(_ object: [String: Any]) -> TranscriptionConfig {
        var config = TranscriptionConfig()
        if let raw = object["provider"] as? String,
           let provider = TranscriptionProvider(rawValue: raw) {
            config.provider = provider
        }
        config.terminologyAlignmentEnabled = object["terminologyAlignmentEnabled"] as? Bool ?? true
        config.correctionRulesEnabled = object["correctionRulesEnabled"] as? Bool ?? true
        if let polish = object["textPolish"] as? [String: Any] {
            if let raw = polish["provider"] as? String,
               let provider = TextPolishProviderID(rawValue: raw) {
                config.textPolish.provider = provider
            }
            if let raw = polish["mode"] as? String,
               let mode = TextPolishMode(rawValue: raw) {
                config.textPolish.mode = mode
            }
            config.textPolish.chatGPTAuthEnabled = polish["chatGPTAuthEnabled"] as? Bool ?? true
        }
        return config
    }

    private func historySummaryStages(_ object: [String: Any]) -> DictationStageAudit {
        DictationStageAudit(
            asrText: object["asrText"] as? String,
            polishInput: object["polishInput"] as? String,
            polishOutput: object["polishOutput"] as? String,
            correctionInput: object["correctionInput"] as? String,
            finalText: object["finalText"] as? String,
            error: object["error"] as? String,
            polishOutputs: object["polishOutputs"] as? [String],
            asrRequestID: object["asrRequestID"] as? String,
            protocolVersion: object["protocolVersion"] as? String,
            partialAudio: object["partialAudio"] as? Bool,
            asrPartialText: object["asrPartialText"] as? String,
            asrSessions: nil,
            polishProtectionReason: object["polishProtectionReason"] as? String,
            partialPolishText: object["partialPolishText"] as? String,
            explicitNoRewrite: object["explicitNoRewrite"] as? Bool
        )
    }

    private nonisolated func historyDate(_ value: Any?) -> Date? {
        guard let string = value as? String else { return nil }
        if let date = try? Self.fractionalHistoryDateStyle.parse(string) { return date }
        return try? Self.historyDateStyle.parse(string)
    }

    private func readJournal(_ url: URL, expectedID: UUID?, hydrateSnapshots: Bool = true) throws -> RecoveryRecord {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(RecoveryRecord.self, from: Data(contentsOf: url))
        guard record.id == expectedID else { throw RecoverySnapshotError.invalidReference }
        return hydrateSnapshots ? try hydrate(record) : record
    }

    private func hydrate(_ input: RecoveryRecord) throws -> RecoveryRecord {
        var record = input
        let storedAttempts = record.attempts ?? []
        if let top = record.snapshot, RecoverySnapshots.hasReference(top) {
            guard let owner = storedAttempts.last(where: { $0.snapshot.terminology.lastImportedSource == top.terminology.lastImportedSource }) else {
                throw RecoverySnapshotError.invalidReference
            }
            record.snapshot = try snapshots.restore(top, attemptID: owner.id)
        }
        record.attempts = try record.attempts?.map { attempt in
            var a = attempt
            if a.injectionSnapshot == nil { a.injectionSnapshot = try snapshots.restoreInjection(a.snapshot, attemptID: a.id) }
            a.snapshot = try snapshots.restore(a.snapshot, attemptID: a.id)
            return a
        }
        return record
    }

    private func writeJournal(_ record: RecoveryRecord) throws {
        var compact = record
        let active = ["recording", "recorded", "processing", "readyToInject"].contains(record.outcome)
        compact.attempts = try record.attempts?.map { attempt in
            var a = attempt; a.snapshot = try snapshots.compact(a.snapshot, attemptID: a.id, injection: a.injectionSnapshot, retainUntilTerminal: true); return a
        }
        if let top = record.snapshot, let owner = record.attempts?.lastIndex(where: { $0.snapshot == top }) {
            compact.snapshot = compact.attempts?[owner].snapshot
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let url = journalDirectoryURL.appendingPathComponent("\(record.id.uuidString).json")
        let data = try encoder.encode(compact)
        try data.write(to: url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try Self.synchronize(url)
        try synchronizeDirectory(journalDirectoryURL)
        writeStats.journalWrites += 1; writeStats.journalBytes += data.count
        if !active { snapshots.release(record.attempts?.map(\.id) ?? []) }
        let directory = directoryURL.path
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .recoveryRecordDidChange, object: record, userInfo: ["directory": directory])
        }
    }

    func persistenceStats() -> RecoveryWriteStats {
        lock.lock(); defer { lock.unlock() }
        var s = writeStats; s.snapshotWrites = snapshots.writes; s.snapshotBytes = snapshots.bytesWritten
        s.snapshotLoads = snapshots.loads; s.snapshotCacheHits = snapshots.cacheHits
        s.snapshotActiveHits = snapshots.activeHits; s.snapshotInvalidations = snapshots.invalidations
        s.activeSnapshotCount = snapshots.activeCount
        return s
    }

    func discardEvictableSnapshotCache() {
        lock.lock(); defer { lock.unlock() }; snapshots.discardEvictableCache()
    }

    var unreadableJournalCount: Int { lock.lock(); defer { lock.unlock() }; return unreadableJournals }

    private func synchronizeDirectory(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private var audioDirectoryURL: URL { directoryURL.appendingPathComponent("Audio", isDirectory: true) }
    private var journalDirectoryURL: URL { directoryURL.appendingPathComponent("Records", isDirectory: true) }
}
