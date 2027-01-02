import AppKit
import AVFoundation
import SwiftUI

enum HistoryFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case output
    case anomaly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .output: return "已出字"
        case .anomaly: return "异常"
        }
    }

    func includes(_ summary: RecoveryHistorySummary) -> Bool {
        includes(outcome: summary.outcome)
    }

    func includes(outcome: String) -> Bool {
        switch self {
        case .all:
            return true
        case .output:
            return ["pasted", "clipboard"].contains(outcome)
        case .anomaly:
            return ["error", "readyToInject", "outputUnknown", "interrupted", "cancelled"].contains(outcome)
        }
    }
}

struct HistoryDayGroup: Identifiable {
    let id: Date
    let title: String
    let records: [RecoveryHistorySummary]
}

private final class ManagedNonisolatedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false

    func set(_ newValue: Bool) {
        lock.lock(); defer { lock.unlock() }
        stored = newValue
    }

    var value: Bool {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    var current: Bool { value }
}

@MainActor
final class HistoryWorkspaceModel: ObservableObject {
    @Published private(set) var index = RecoveryHistoryIndex(records: [], unreadableCount: 0)
    @Published var selectedRecordID: UUID?
    @Published var selectedAttemptID: UUID?
    @Published private(set) var query = ""
    @Published private(set) var filter: HistoryFilter = .all
    @Published private(set) var selectedRecord: RecoveryRecord?
    @Published private(set) var isLoadingIndex = false
    @Published private(set) var isLoadingRecord = false
    @Published private(set) var isLoadingOlder = false
    @Published private(set) var totalCount = 0
    @Published private(set) var hasMore = false
    @Published private(set) var indexError: String?
    @Published private(set) var loadOlderError: String?
    @Published private(set) var recordError: String?
    @Published private(set) var indexPreparation: RecoveryHistoryIndexPreparation?
    @Published private(set) var isPreparingIndex = false

    nonisolated static let pageSize = 10

    private let recoveryDirectoryURL: URL
    private let onLoadPage: @Sendable (Int, RecoveryHistoryPageCursor?, HistoryFilter, String) async throws -> RecoveryHistoryIndexPage
    private let onPrepareIndex: @Sendable () async throws -> Void
    private let onHistoryIndexStatus: @Sendable () async throws -> RecoveryHistoryIndexStatus
    private let onPrepareIndexBatch: @Sendable (Int, @escaping @Sendable () -> Bool) async throws -> RecoveryHistoryIndexPreparation
    private let onPrepareIndexURLs: @Sendable ([URL], @escaping @Sendable () -> Bool) async throws -> RecoveryHistoryIndexPreparation
    private let onLoadRecord: @Sendable (UUID) async throws -> RecoveryRecord?
    private var indexPreparationWorker: Task<Result<RecoveryHistoryIndexPreparation?, Error>, Never>?
    private var indexWorker: Task<Result<RecoveryHistoryIndexPage, Error>, Never>?
    private var indexPreparationGeneration = UUID()
    private let indexPreparationCancelled = ManagedNonisolatedFlag()
    private var indexTask: Task<Void, Never>?
    private var olderTask: Task<Void, Never>?
    private var olderWorker: Task<Result<RecoveryHistoryIndexPage, Error>, Never>?
    private var recordTask: Task<Void, Never>?
    private var criteriaTask: Task<Void, Never>?
    private var criteriaGeneration = UUID()
    private var indexGeneration = UUID()
    private var recordGeneration = UUID()
    private var countGeneration = UUID()
    private var totalCountRevision = 0
    private var pendingRecordUpdates: [UUID: RecoveryHistorySummary] = [:]
    private var knownRecordIDs = Set<UUID>()
    private var countRefreshTask: Task<Void, Never>?
    private var authoritativeTotalCount = 0
    private var nextCursor: RecoveryHistoryPageCursor?
    private var hasActivated = false

    init(
        recoveryDirectoryURL: URL,
        onLoadPage: @escaping @Sendable (Int, RecoveryHistoryPageCursor?, HistoryFilter, String) async throws -> RecoveryHistoryIndexPage,
        onLoadRecord: @escaping @Sendable (UUID) async throws -> RecoveryRecord?,
        onPrepareIndex: @escaping @Sendable () async throws -> Void = {},
        onHistoryIndexStatus: @escaping @Sendable () async throws -> RecoveryHistoryIndexStatus = { .complete },
        onPrepareIndexBatch: @escaping @Sendable (Int, @escaping @Sendable () -> Bool) async throws -> RecoveryHistoryIndexPreparation = { _, _ in
            RecoveryHistoryIndexPreparation(journalFilesRead: 0, hadIndexBefore: true, usedIndex: true)
        },
        onPrepareIndexURLs: @escaping @Sendable ([URL], @escaping @Sendable () -> Bool) async throws -> RecoveryHistoryIndexPreparation = { _, _ in
            RecoveryHistoryIndexPreparation(journalFilesRead: 0, hadIndexBefore: true, usedIndex: true)
        }
    ) {
        self.recoveryDirectoryURL = recoveryDirectoryURL
        self.onLoadPage = onLoadPage
        self.onLoadRecord = onLoadRecord
        self.onPrepareIndex = onPrepareIndex
        self.onHistoryIndexStatus = onHistoryIndexStatus
        self.onPrepareIndexBatch = onPrepareIndexBatch
        self.onPrepareIndexURLs = onPrepareIndexURLs
    }

    var filteredRecords: [RecoveryHistorySummary] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return index.records.filter { summary in
            guard filter.includes(summary) else { return false }
            guard !needle.isEmpty else { return true }
            return summary.searchableText.contains(needle)
                || (summary.appName?.lowercased().contains(needle) ?? false)
        }
    }

    var groups: [HistoryDayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredRecords) {
            calendar.startOfDay(for: $0.timestamp)
        }
        return grouped.keys.sorted(by: >).map { day in
            let records = (grouped[day] ?? []).sorted { $0.timestamp > $1.timestamp }
            let title: String
            if calendar.isDateInToday(day) {
                title = "今天"
            } else if calendar.isDateInYesterday(day) {
                title = "昨天"
            } else {
                title = day.formatted(.dateTime.month().day())
            }
            return HistoryDayGroup(id: day, title: title, records: records)
        }
    }

    var selectedSummary: RecoveryHistorySummary? {
        index.records.first { $0.id == selectedRecordID }
    }

    func activate() {
        guard !hasActivated else { return }
        hasActivated = true
        startIndexPreparationIfNeeded()
    }

    private func startIndexPreparationIfNeeded() {
        let generation = UUID()
        indexPreparationGeneration = generation
        indexPreparationCancelled.set(false)
        isPreparingIndex = true
        criteriaTask?.cancel()
        indexTask?.cancel()
        indexPreparationWorker?.cancel()
        indexPreparationWorker = nil
        indexWorker?.cancel()
        indexWorker = nil
        olderTask?.cancel()
        olderWorker?.cancel()
        isLoadingIndex = true
        isLoadingOlder = false
        indexError = nil
        loadOlderError = nil
        nextCursor = nil
        hasMore = false
        let statusLoader = onHistoryIndexStatus
        let urlBatchPreparer = onPrepareIndexURLs
        let worker = Task.detached(priority: .utility) { () async -> Result<RecoveryHistoryIndexPreparation?, Error> in
            do {
                let status = try await statusLoader()
                if status.isComplete {
                    await MainActor.run {
                        guard self.indexPreparationGeneration == generation else { return }
                        self.isPreparingIndex = false
                    }
                    return .success(nil)
                }
                let initialStatus = status
                let root = self.recoveryDirectoryURL.appendingPathComponent("Records", isDirectory: true)
                let allURLs = (try? FileManager.default.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ))?.filter { $0.pathExtension.lowercased() == "json" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
                var lastPreparation: RecoveryHistoryIndexPreparation?
                var trustedIDs = initialStatus.trustedIDs
                var processedIDs = Set<UUID>()
                while !Task.isCancelled {
                    let pending = allURLs.filter { url in
                        guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return false }
                        return !trustedIDs.contains(id) && !processedIDs.contains(id)
                    }
                    var slice = Array(pending.prefix(Self.pageSize))
                    if slice.isEmpty {
                        let currentURLs = (try? FileManager.default.contentsOfDirectory(
                            at: root,
                            includingPropertiesForKeys: [.contentModificationDateKey],
                            options: [.skipsHiddenFiles]
                        ))?.filter { $0.pathExtension.lowercased() == "json" }
                            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
                        let added = currentURLs.filter { url in
                            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return false }
                            return !trustedIDs.contains(id) && !processedIDs.contains(id)
                        }
                        slice = Array(added.prefix(Self.pageSize))
                    }
                    if slice.isEmpty {
                        let legacyPreparation = try await urlBatchPreparer([]) {
                            Task.isCancelled || self.indexPreparationCancelled.current
                        }
                        lastPreparation = RecoveryHistoryIndexPreparation(
                            journalFilesRead: legacyPreparation.journalFilesRead,
                            hadIndexBefore: legacyPreparation.hadIndexBefore,
                            usedIndex: legacyPreparation.usedIndex,
                            trustedIDs: legacyPreparation.trustedIDs,
                            candidateIDs: legacyPreparation.candidateIDs,
                            isComplete: false,
                            indexMilliseconds: legacyPreparation.indexMilliseconds
                        )
                        await MainActor.run {
                            guard self.indexPreparationGeneration == generation else { return }
                            if Task.isCancelled || self.indexPreparationCancelled.current { return }
                            self.indexPreparation = lastPreparation
                        }
                        trustedIDs.formUnion(legacyPreparation.trustedIDs)
                        break
                    }
                    processedIDs.formUnion(slice.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
                    let batch: RecoveryHistoryIndexPreparation
                    batch = try await urlBatchPreparer(slice) {
                        Task.isCancelled || self.indexPreparationCancelled.current
                    }
                    let persisted = RecoveryHistoryIndexPreparation(
                        journalFilesRead: batch.journalFilesRead,
                        hadIndexBefore: batch.hadIndexBefore,
                        usedIndex: batch.usedIndex,
                        trustedIDs: batch.trustedIDs,
                        candidateIDs: batch.candidateIDs,
                        isComplete: batch.isComplete
                    )
                    let combined = RecoveryHistoryIndexPreparation(
                        journalFilesRead: batch.journalFilesRead,
                        hadIndexBefore: batch.hadIndexBefore,
                        usedIndex: batch.usedIndex,
                        trustedIDs: persisted.trustedIDs,
                        candidateIDs: persisted.candidateIDs,
                        isComplete: false,
                        indexMilliseconds: batch.indexMilliseconds,
                        preparedCandidateIDs: Set(slice.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
                    )
                    lastPreparation = combined
                    await MainActor.run {
                        guard self.indexPreparationGeneration == generation else { return }
                        if Task.isCancelled || self.indexPreparationCancelled.current { return }
                        self.indexPreparation = combined
                        self.isLoadingIndex = true
                        self.indexError = nil
                    }
                    let newlyTrusted = persisted.trustedIDs.subtracting(trustedIDs)
                    let progressed = !newlyTrusted.isEmpty
                    if !progressed {
                        return .success(combined)
                    }
                    trustedIDs.formUnion(persisted.trustedIDs)
                }
                let finalStatus = try await statusLoader()
                if finalStatus.isComplete { return .success(nil) }
                let statusAfterPreparation = try await statusLoader()
                if statusAfterPreparation.isComplete { return .success(nil) }
                return .success(lastPreparation ?? RecoveryHistoryIndexPreparation(
                    journalFilesRead: 0,
                    hadIndexBefore: true,
                    usedIndex: false,
                    trustedIDs: statusAfterPreparation.trustedIDs,
                    candidateIDs: statusAfterPreparation.candidateIDs,
                    isComplete: false
                ))
            } catch {
                return .failure(error)
            }
        }
        indexPreparationWorker = worker
        indexTask = Task { [weak self] in
            let result = await worker.value
            guard let self else { return }
            guard self.indexPreparationGeneration == generation else { return }
            switch result {
            case .success(let incomplete):
                self.isPreparingIndex = false
                if incomplete != nil {
                    self.indexPreparation = incomplete
                    self.isLoadingIndex = false
                    self.indexError = nil
                } else {
                    self.indexPreparation = nil
                    if !Task.isCancelled {
                        self.indexError = nil
                        self.finishIndexPreparationIfNeeded()
                    }
                }
            case .failure(let error):
                self.isPreparingIndex = false
                self.indexPreparation = RecoveryHistoryIndexPreparation(
                    journalFilesRead: 0,
                    hadIndexBefore: true,
                    usedIndex: false,
                    candidateIDs: [],
                    isComplete: false
                )
                if !Task.isCancelled {
                    self.isLoadingIndex = false
                    self.indexError = error.localizedDescription
                }
            }
        }
    }

    private func finishIndexPreparationIfNeeded() {
        guard indexPreparation?.isComplete != false else { return }
        indexPreparation = nil
        knownRecordIDs.removeAll()
        pendingRecordUpdates.removeAll()
        schedulePageLoad(delay: 0)
    }

    func continueIndexPreparation() {
        guard !isLoadingIndex else { return }
        startIndexPreparationIfNeeded()
    }

    func setFilter(_ value: HistoryFilter) {
        guard filter != value else { return }
        criteriaTask?.cancel()
        filter = value
        scheduleCriteriaLoad(delay: 0)
    }

    func setQuery(_ value: String) {
        guard query != value else { return }
        query = value
        criteriaTask?.cancel()
        scheduleCriteriaLoad(delay: 180)
    }

    private func scheduleCriteriaLoad(delay milliseconds: Int) {
        criteriaGeneration = UUID()
        let generation = criteriaGeneration
        prepareForNewIndexLoad()
        criteriaTask = Task { [weak self] in
            if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
            guard !Task.isCancelled, let self, self.criteriaGeneration == generation else { return }
            if self.indexPreparation != nil {
                self.indexPreparation = nil
                self.schedulePageLoad(delay: 0)
                return
            }
            self.schedulePageLoad(delay: 0)
        }
    }

    private func schedulePageLoad(delay milliseconds: Int) {
        indexGeneration = UUID()
        let generation = indexGeneration
        indexTask?.cancel()
        indexWorker?.cancel()
        indexTask = Task { [weak self] in
            if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
            guard !Task.isCancelled, let self, self.indexGeneration == generation else { return }
            self.loadIndex(generation: generation)
        }
    }

    private func loadIndex(generation: UUID) {
        let loader = onLoadPage
        let prepare = onPrepareIndex
        let filter = filter
        let query = query
        let countRevision = totalCountRevision
        indexTask?.cancel()
        indexWorker?.cancel()
        indexPreparationWorker?.cancel()
        indexPreparationGeneration = UUID()
        indexPreparationCancelled.set(true)
        isPreparingIndex = false
        indexPreparationWorker = nil
        indexPreparation = nil
        olderTask?.cancel()
        olderWorker?.cancel()
        olderWorker = nil
        olderTask = nil
        let worker = Task.detached(priority: .utility) { () async -> Result<RecoveryHistoryIndexPage, Error> in
            do {
                try await prepare()
                guard !Task.isCancelled else { throw CancellationError() }
                return .success(try await loader(Self.pageSize, nil, filter, query))
            } catch {
                return .failure(error)
            }
        }
        indexWorker = worker
        indexTask = Task { [weak self] in
            let result = await worker.value
            guard let self, self.indexGeneration == generation else { return }
            self.applyIndexResult(result, countRevision: countRevision)
        }
    }

    private func prepareForNewIndexLoad() {
        indexGeneration = UUID()
        knownRecordIDs.removeAll()
        pendingRecordUpdates.removeAll()
        isLoadingIndex = true
        isLoadingOlder = false
        indexError = nil
        loadOlderError = nil
        nextCursor = nil
        hasMore = false
    }

    private func applyIndexResult(
        _ result: Result<RecoveryHistoryIndexPage, Error>,
        countRevision: Int
    ) {
        isLoadingIndex = false
        switch result {
        case .success(let loaded):
            let records = mergedRecords(from: loaded.records)
            pendingRecordUpdates.removeAll()
            index = RecoveryHistoryIndex(records: records, unreadableCount: loaded.unreadableCount)
            applyTotalCount(loaded.totalCount, revision: countRevision)
            nextCursor = loaded.nextCursor
            hasMore = loaded.hasMore
            indexError = nil
            if records.isEmpty {
                recordTask?.cancel()
                recordGeneration = UUID()
                isLoadingRecord = false
                selectedRecord = nil
                selectedAttemptID = nil
                selectedRecordID = nil
                recordError = nil
            }
            reconcileSelection()
        case .failure(let error):
            indexError = error.localizedDescription
        }
    }

    func refreshIndex() {
        criteriaTask?.cancel()
        criteriaGeneration = UUID()
        indexPreparationGeneration = UUID()
        indexPreparationWorker?.cancel()
        indexPreparationWorker = nil
        indexPreparation = nil
        prepareForNewIndexLoad()
        loadIndex(generation: indexGeneration)
    }

    func loadOlder() {
        guard let nextCursor, !isLoadingIndex, !isLoadingOlder else { return }
        let generation = indexGeneration
        isLoadingOlder = true
        loadOlderError = nil
        let loader = onLoadPage
        let filter = filter
        let query = query
        let countRevision = totalCountRevision
        olderTask?.cancel()
        olderWorker?.cancel()
        olderTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { () async -> Result<RecoveryHistoryIndexPage, Error> in
                do {
                    guard !Task.isCancelled else { throw CancellationError() }
                    return .success(try await loader(Self.pageSize, nextCursor, filter, query))
                } catch {
                    return .failure(error)
                }
            }
            self?.olderWorker = worker
            let result = await worker.value
            guard let self, self.indexGeneration == generation else { return }
            self.isLoadingOlder = false
            switch result {
            case .success(let loaded):
                let appended = loaded.records.filter { !self.knownRecordIDs.contains($0.id) }
                self.knownRecordIDs.formUnion(appended.map(\.id))
                let records = (self.index.records + appended).sorted { $0.timestamp > $1.timestamp }
                self.index = RecoveryHistoryIndex(records: records, unreadableCount: loaded.unreadableCount)
                self.applyTotalCount(loaded.totalCount, revision: countRevision)
                self.nextCursor = loaded.nextCursor
                self.hasMore = loaded.hasMore
            case .failure(let error):
                self.loadOlderError = error.localizedDescription
            }
        }
    }

    func selectRecord(_ id: UUID?) {
        guard id != selectedRecordID else { return }
        selectedRecordID = id
        selectedAttemptID = nil
        selectedRecord = nil
        recordError = nil
        guard let id else {
            recordTask?.cancel()
            isLoadingRecord = false
            return
        }
        loadRecord(id: id)
    }

    func reconcileSelection() {
        let visible = filteredRecords
        guard let first = visible.first else {
            selectedRecordID = nil
            selectedAttemptID = nil
            selectedRecord = nil
            recordError = nil
            recordTask?.cancel()
            isLoadingRecord = false
            return
        }
        if let selectedRecordID, visible.contains(where: { $0.id == selectedRecordID }) {
            return
        }
        selectRecord(first.id)
    }

    func loadRecord(id: UUID) {
        recordGeneration = UUID()
        let generation = recordGeneration
        isLoadingRecord = true
        recordError = nil
        let loader = onLoadRecord
        recordTask?.cancel()
        recordTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () async -> Result<RecoveryRecord?, Error> in
                do {
                    return .success(try await loader(id))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, self.recordGeneration == generation, self.selectedRecordID == id else { return }
            self.isLoadingRecord = false
            switch result {
            case .success(let record):
                self.selectedRecord = record
                if let record, !(record.attempts ?? []).isEmpty {
                    let selectedExists = record.attempts?.contains { $0.id == self.selectedAttemptID } == true
                    if !selectedExists {
                        self.selectedAttemptID = record.attempts?.last(where: { $0.resolvedKind == .full })?.id
                            ?? record.attempts?.last?.id
                    }
                }
            case .failure(let error):
                self.recordError = error.localizedDescription
            }
        }
    }

    func recordDidChange(_ record: RecoveryRecord, directory: String) {
        guard directory == recoveryDirectoryURL.path else { return }
        let summary = RecoveryHistorySummary(record: record, recoveryDirectoryURL: recoveryDirectoryURL)
        pendingRecordUpdates[record.id] = summary
        let isKnownRecord = !knownRecordIDs.insert(record.id).inserted
        let wasLoaded = index.records.contains { $0.id == record.id }
        let matches = matches(summary)
        if wasLoaded {
            var records = index.records.filter { $0.id != record.id }
            if matches {
                records.append(summary)
            }
            records.sort { $0.timestamp > $1.timestamp }
            index = RecoveryHistoryIndex(records: records, unreadableCount: index.unreadableCount)
        } else if matches {
            var records = index.records
            records.append(summary)
            records.sort { $0.timestamp > $1.timestamp }
            index = RecoveryHistoryIndex(records: records, unreadableCount: index.unreadableCount)
        }
        if selectedRecordID == record.id {
            let knownAttemptIDs = Set(selectedRecord?.attempts?.map(\.id) ?? [])
            if let newestAttemptID = record.attempts?.last(where: { !knownAttemptIDs.contains($0.id) })?.id {
                selectedAttemptID = newestAttemptID
            }
            if matches {
                loadRecord(id: record.id)
            } else {
                reconcileSelection()
            }
        } else if selectedRecordID == nil {
            reconcileSelection()
        }
        if !isKnownRecord && hasActivated && !isPreparingIndex && indexPreparation == nil {
            refreshTotalCount()
        }
    }

    private func mergedRecords(from loaded: [RecoveryHistorySummary]) -> [RecoveryHistorySummary] {
        var byID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        for (id, summary) in pendingRecordUpdates {
            if matches(summary) {
                byID[id] = summary
            } else {
                byID.removeValue(forKey: id)
            }
        }
        knownRecordIDs.formUnion(byID.keys)
        return byID.values.sorted { $0.timestamp > $1.timestamp }
    }

    private func applyTotalCount(_ count: Int, revision: Int) {
        guard revision >= totalCountRevision else { return }
        authoritativeTotalCount = count
        totalCount = count
        totalCountRevision = revision
    }

    private func refreshTotalCount() {
        countGeneration = UUID()
        let generation = countGeneration
        totalCountRevision += 1
        let revision = totalCountRevision
        let loader = onLoadPage
        countRefreshTask?.cancel()
        countRefreshTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { () async -> Result<RecoveryHistoryIndexPage, Error> in
                do {
                    return .success(try await loader(1, nil, .all, ""))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, self.countGeneration == generation else { return }
            if case .success(let page) = result {
                self.applyTotalCount(page.totalCount, revision: revision)
            }
        }
    }

    func cancel() {
        indexGeneration = UUID()
        recordGeneration = UUID()
        criteriaGeneration = UUID()
        indexPreparationCancelled.set(true)
        indexPreparationGeneration = UUID()
        indexWorker?.cancel()
        indexWorker = nil
        indexPreparationWorker?.cancel()
        indexPreparationWorker = nil
        olderWorker?.cancel()
        olderWorker = nil
        indexTask?.cancel()
        olderTask?.cancel()
        recordTask?.cancel()
        criteriaTask?.cancel()
        countRefreshTask?.cancel()
        indexTask = nil
        olderTask = nil
        recordTask = nil
        criteriaTask = nil
        countRefreshTask = nil
        isLoadingIndex = false
        isLoadingRecord = false
        isLoadingOlder = false
        isPreparingIndex = false
    }

    private func matches(_ summary: RecoveryHistorySummary) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return filter.includes(summary)
            && (needle.isEmpty || summary.searchableText.contains(needle) || (summary.appName?.lowercased().contains(needle) ?? false))
    }
}

struct HistoryWorkspaceView: View {
    @ObservedObject var model: HistoryWorkspaceModel
    let recoveryDirectoryURL: URL
    let onRetryRecoveryRecord: (RecoveryRecord, UUID?) -> Void
    let onReprocessRecoveryRecord: (RecoveryRecord, UUID?) -> Void

    @State private var copiedKey: String?

    var body: some View {
        VStack(spacing: 0) {
            header

            HSplitView {
                voiceList
                detail
                    .frame(minWidth: 560, maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .settingsControlSize()
        .onAppear { model.activate() }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("History")
                    .font(SettingsTypography.pageTitle)
                Text("原声、转写、对齐、润色与校正，一屏查看。")
                    .font(SettingsTypography.pageSubtitle)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
            Spacer()
            HStack(spacing: 8) {
                if model.isLoadingIndex {
                    ProgressView().controlSize(.small)
                }
                Button {
                    model.refreshIndex()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.isLoadingIndex)
                .help("重新读取本地语音索引")
                Text("\(max(model.totalCount, model.index.records.count)) 条")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Label("本机保存", systemImage: "lock")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 30)
        .padding(.bottom, 20)
    }

    private var voiceList: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(SettingsTypography.control)
                        .foregroundStyle(.secondary)
                    TextField("搜索文字、应用或日期", text: Binding(
                        get: { model.query },
                        set: { model.setQuery($0) }
                    ))
                        .textFieldStyle(.plain)
                        .font(SettingsTypography.control)
                        .controlSize(.large)
                        .onChange(of: model.query) { _ in
                            model.reconcileSelection()
                        }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
                )

                Picker("筛选", selection: Binding(
                    get: { model.filter },
                    set: { model.setFilter($0) }
                )) {
                    ForEach(HistoryFilter.allCases) { filter in
                        Text(filter.title)
                            .font(SettingsTypography.control)
                            .tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .settingsControlSize()
                .labelsHidden()
                .onChange(of: model.filter) { _ in
                    model.reconcileSelection()
                }
            }
            .padding(16)

            Divider()

            if let error = model.indexError {
                HistoryEmptyState(title: "History 读取失败", symbol: "exclamationmark.triangle", detail: error)
            } else if let preparation = model.indexPreparation {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在补建历史时间索引")
                        .font(.system(size: 15, weight: .medium))
                    Text("已确认 \(preparation.candidatesPrepared) 条，待确认 \(preparation.pendingCandidates) 条；完成后只显示准确的最新十条。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("继续补建") { model.continueIndexPreparation() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(model.isLoadingIndex)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.index.records.isEmpty && model.isLoadingIndex {
                ProgressView("正在读取语音记录…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.index.records.isEmpty && model.totalCount == 0 {
                HistoryEmptyState(title: "还没有语音记录", symbol: "waveform", detail: "按 F5 完成一次录音后会出现在这里。")
            } else if model.filteredRecords.isEmpty {
                HistoryEmptyState(title: "没有匹配的语音", symbol: "magnifyingglass", detail: "换一个关键词或筛选条件。")
            } else {
                ScrollViewReader { proxy in
                    List(selection: recordSelection) {
                        ForEach(model.groups) { group in
                            Section(group.title) {
                                ForEach(group.records) { record in
                                    voiceRow(record)
                                        .id(record.id)
                                        .tag(record.id)
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .onChange(of: model.selectedRecordID) { id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.16)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }

            if model.hasMore || model.isLoadingOlder || model.loadOlderError != nil {
                VStack(spacing: 5) {
                    Button {
                        model.loadOlder()
                    } label: {
                        HStack(spacing: 7) {
                            if model.isLoadingOlder {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "clock.arrow.circlepath")
                            }
                            Text(model.isLoadingOlder ? "正在读取更早记录…" : "加载更早记录")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(model.isLoadingOlder)

                    if let error = model.loadOlderError {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
            }

            Divider()
            HStack(spacing: 6) {
                Label("已显示 \(model.index.records.count) 条 · 原声与阶段证据仅保存在本机", systemImage: "lock")
                Spacer()
                if model.index.unreadableCount > 0 {
                    Text("\(model.index.unreadableCount) 条不可读")
                        .foregroundStyle(.orange)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
        }
        .frame(minWidth: 320, idealWidth: SettingsLayout.historyListWidth, maxWidth: 420)
    }

    private func voiceRow(_ record: RecoveryHistorySummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle()
                    .fill(record.status.tone.color)
                    .frame(width: 7, height: 7)
                Text(record.status.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(record.status.tone.color)
                Spacer()
                Text(record.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Text(record.displayTitle)
                .font(.system(size: 15.5, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 7) {
                Text(record.appName ?? "未记录目标")
                    .lineLimit(1)
                Spacer()
                Text(record.formattedDuration)
                    .monospacedDigit()
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)

            HStack(spacing: 3) {
                ForEach(Array(record.stageStates.enumerated()), id: \.offset) { _, state in
                    Capsule()
                        .fill(state.color.opacity(state == .unavailable ? 0.18 : 0.72))
                        .frame(height: 5)
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var recordSelection: Binding<UUID?> {
        Binding(
            get: { model.selectedRecordID },
            set: { model.selectRecord($0) }
        )
    }

    @ViewBuilder
    private var detail: some View {
        if model.isLoadingRecord && model.selectedRecord == nil {
            ProgressView("正在读取完整记录…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.recordError {
            HistoryEmptyState(title: "这条语音无法读取", symbol: "exclamationmark.triangle", detail: error)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let record = model.selectedRecord {
            HistoryDetailView(
                record: record,
                recoveryDirectoryURL: recoveryDirectoryURL,
                selectedAttemptID: $model.selectedAttemptID,
                copiedKey: $copiedKey,
                onRetry: { onRetryRecoveryRecord(record, model.selectedAttemptID) },
                onReprocess: { onReprocessRecoveryRecord(record, model.selectedAttemptID) }
            )
        } else {
            HistoryEmptyState(title: "选择一条语音", symbol: "waveform", detail: "查看原声、转写、对齐、润色与校正。")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct HistoryEmptyState: View {
    let title: String
    let symbol: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 18, weight: .semibold))
            Text(detail)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }
}

private struct HistoryDetailView: View {
    let record: RecoveryRecord
    let recoveryDirectoryURL: URL
    @Binding var selectedAttemptID: UUID?
    @Binding var copiedKey: String?
    let onRetry: () -> Void
    let onReprocess: () -> Void
    @State private var selectedStage: HistoryStagePosition = .asr

    private var audioURL: URL {
        record.audioURL(baseDirectory: recoveryDirectoryURL)
    }

    private var audioAvailable: Bool {
        FileManager.default.fileExists(atPath: audioURL.path)
    }

    private var presentation: HistoryRecordPresentation {
        HistoryRecordPresentation(
            record: record,
            selectedAttemptID: selectedAttemptID,
            audioAvailable: audioAvailable
        )
    }

    var body: some View {
        let view = presentation
        VStack(alignment: .leading, spacing: 16) {
            detailHeader(view)
            stages(view)
            stageSummary(view)
            textChain(view)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: selectedAttemptID) { _ in
            selectedStage = .asr
        }
    }

    private func detailHeader(_ view: HistoryRecordPresentation) -> some View {
        let canRetryOriginal = audioAvailable && !view.selectedAttemptIsDiagnostic
        return VStack(alignment: .leading, spacing: 14) {
            audioPlayer

            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Label(view.status.label, systemImage: view.status.tone.symbol)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(view.status.tone.color)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(view.status.tone.color.opacity(0.12))
                            .clipShape(Capsule())
                            .fixedSize()
                        Text(record.timestamp.formatted(date: .numeric, time: .shortened))
                            .fixedSize()
                        Text("·")
                        Text(view.formattedDuration)
                            .fixedSize()
                        if let app = record.appName {
                            Text("·")
                            Text("目标：\(app)")
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)

                    HStack(spacing: 7) {
                        Text(view.routeSummary)
                            .lineLimit(1)
                        if view.attemptOptions.count > 1 {
                            Text("·")
                            attemptMenu(view)
                        }
                    }
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)

                    if let detail = view.status.detail,
                       view.status.tone == .attention || view.status.tone == .failure {
                        Label(detail, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 13.5))
                            .foregroundStyle(view.status.tone.color)
                            .lineLimit(1)
                            .help(detail)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 10)

                HStack(spacing: 10) {
                    Button(action: onRetry) {
                        Label("重试原路线", systemImage: "arrow.clockwise")
                            .frame(minWidth: 116)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(!canRetryOriginal)
                    .help(canRetryOriginal ? "使用所选完整流程尝试的原路线重试。" : "诊断尝试请先切换到完整流程尝试。")

                    Button(action: onReprocess) {
                        Label("按当前流程重跑", systemImage: "arrow.triangle.2.circlepath")
                            .frame(minWidth: 150)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!audioAvailable)
                    .help(audioAvailable ? "使用当前 Workflow 设置重新完成整条流程。" : "原始音频缺失，不能重跑整条流程。")
                }
                .fixedSize()
            }
        }
    }

    private func attemptMenu(_ view: HistoryRecordPresentation) -> some View {
        Menu {
            ForEach(view.attemptOptions) { option in
                Button {
                    selectedAttemptID = option.id
                } label: {
                    HStack {
                        Label(option.title, systemImage: option.id == view.selectedAttemptID ? "checkmark" : option.status.tone.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                Text(view.attemptOptions.first(where: { $0.id == view.selectedAttemptID })?.title ?? "选择尝试")
            }
            .font(.system(size: 13.5, weight: .medium))
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("切换这次录音的历史尝试")
    }

    @ViewBuilder
    private var audioPlayer: some View {
        if audioAvailable {
            HistoryAudioPlayerView(url: audioURL, durationMs: record.audioDurationMs)
                .id(record.id)
        } else {
            HStack(spacing: 9) {
                Image(systemName: "speaker.slash")
                Text("原始音频缺失；文本、状态与复制功能仍可用。")
                Spacer()
            }
            .font(.system(size: 15))
            .foregroundStyle(.orange)
            .padding(16)
            .background(Color.orange.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func stages(_ view: HistoryRecordPresentation) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("处理流程")
                        .font(SettingsTypography.rowTitle)
                    Spacer()
                    if view.legacy {
                        Text("旧记录 · 无分阶段明细")
                            .font(SettingsTypography.caption)
                            .foregroundStyle(.secondary)
                    } else if let attempt = view.selectedAttempt {
                        Text("尝试 \(attemptIndex(view, attempt) + 1) · \(attempt.resolvedKind.label)")
                            .font(SettingsTypography.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if view.legacy {
                    Text("这条记录来自旧版档案。保留原声、ASR 和旧版润色文本，不推断未保存的中间阶段。")
                        .font(SettingsTypography.detail)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Picker("处理阶段", selection: $selectedStage) {
                        ForEach(view.stages) { stage in
                            Text(stage.position.title)
                                .font(SettingsTypography.control)
                                .tag(stage.position)
                        }
                    }
                    .pickerStyle(.segmented)
                    .settingsControlSize()
                    .labelsHidden()
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func stageSummary(_ view: HistoryRecordPresentation) -> some View {
        if !view.legacy, let stage = view.stages.first(where: { $0.position == selectedStage }) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: stage.position.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(stage.state.color)
                    .frame(width: 22)
                Text(stage.position.title)
                    .font(.system(size: 15.5, weight: .semibold))
                Text(view.stageNarrative(for: stage.position))
                    .font(.system(size: 15.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .combine)
        }
    }

    private func textChain(_ view: HistoryRecordPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("文本链")
                    .font(.system(size: 18, weight: .semibold))
                Spacer(minLength: 8)
                Text("ASR 原文 → 对齐 → 输出")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                copyFinalTextButton(view)
            }

            HStack(spacing: 0) {
                ForEach(Array(view.artifacts.enumerated()), id: \.element.id) { index, artifact in
                    artifactColumn(artifact)
                    if index < view.artifacts.count - 1 {
                        Divider()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.3), lineWidth: 1)
            )
        }
        .frame(maxHeight: .infinity)
    }

    private func copyFinalTextButton(_ view: HistoryRecordPresentation) -> some View {
        let key = "final-\(record.id)-\(view.selectedAttemptID?.uuidString ?? "legacy")"
        let text = view.finalTextForCopy
        let copied = copiedKey == key
        return Button {
            guard let text else { return }
            copy(text, key: key)
        } label: {
            Label(copied ? "已复制最终文本" : "复制最终文本", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 15, weight: .semibold))
                .frame(minWidth: 176, minHeight: 40)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(text == nil)
        .help(text == nil ? "所选尝试没有可复制的最终文本。" : "复制所选尝试的最终文本。")
        .accessibilityLabel(copied ? "已复制最终文本" : "复制最终文本")
    }

    private func artifactColumn(_ artifact: HistoryTextArtifact) -> some View {
        let isSelected = selectedArtifact == artifact.kind
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(artifact.kind.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                copyButton(for: artifact)
            }

            if let note = artifact.note, !note.isEmpty {
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(artifact.isFailurePartial ? .orange : .secondary)
                    .lineLimit(1)
                    .help(note)
            }

            ScrollView(.vertical) {
                if let text = artifact.text, !text.isEmpty {
                    Text(text)
                        .font(.system(size: 15.5))
                        .foregroundStyle(artifact.isFailurePartial ? .secondary : .primary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                } else {
                    Text("未生成")
                        .font(.system(size: 14.5))
                        .foregroundStyle(.secondary)
                        .italic()
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isSelected ? Color.accentColor.opacity(0.045) : Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.accentColor.opacity(0.22) : Color.clear, lineWidth: 1)
                .padding(3)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(artifact.kind.title)\(isSelected ? "，已选中" : "")")
    }

    private func copyButton(for artifact: HistoryTextArtifact) -> some View {
        let key = "\(record.id)-\(artifact.kind.rawValue)"
        return Button {
            copy(artifact.text ?? "", key: key)
        } label: {
            Image(systemName: copiedKey == key ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(artifact.text?.isEmpty != false)
        .accessibilityLabel("复制\(artifact.kind.title)")
        .help("复制\(artifact.kind.title)")
    }

    private var selectedArtifact: HistoryTextArtifactKind? {
        switch selectedStage {
        case .asr: return .asr
        case .alignment: return .aligned
        case .polish, .correction, .output: return .output
        case .audio: return nil
        }
    }

    private func attemptIndex(_ view: HistoryRecordPresentation, _ attempt: DictationAttempt) -> Int {
        view.attemptOptions.firstIndex(where: { $0.id == attempt.id }) ?? 0
    }

    private func copy(_ text: String, key: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedKey = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedKey == key { copiedKey = nil }
        }
    }
}

private struct HistoryAudioPlayerView: View {
    let url: URL
    let durationMs: Int
    @StateObject private var model: HistoryAudioPlayerModel

    init(url: URL, durationMs: Int) {
        self.url = url
        self.durationMs = durationMs
        _model = StateObject(wrappedValue: HistoryAudioPlayerModel(url: url, fallbackDurationMs: durationMs))
    }

    var body: some View {
        HStack(spacing: 14) {
            Button {
                model.toggle()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.white)
                    .background(Color.accentColor)
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isPlaying ? "暂停" : "播放原始语音")

            HistoryWaveformView(peaks: model.peaks, progress: model.progress) { fraction in
                model.seek(to: fraction)
            }
            .frame(height: 48)

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(format(model.currentTime)) / \(format(model.duration))")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .monospacedDigit()
                Text("本机原声")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 124, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onDisappear { model.stop() }
    }

    private func format(_ time: TimeInterval) -> String {
        let seconds = max(0, Int(time))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

@MainActor
private final class HistoryAudioPlayerModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var peaks: [CGFloat] = Array(repeating: 0.08, count: 96)

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var peakTask: Task<Void, Never>?

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    init(url: URL, fallbackDurationMs: Int) {
        super.init()
        duration = Double(fallbackDurationMs) / 1_000
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            self.player = player
            duration = player.duration
        } catch {
            player = nil
        }
        peakTask = Task { [weak self] in
            let values = await Task.detached(priority: .utility) {
                HistoryAudioPeakReader.peaks(url: url, count: 96)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.peaks = values
        }
    }

    func toggle() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            timer?.invalidate()
            timer = nil
        } else {
            if player.currentTime >= max(0, player.duration - 0.05) {
                player.currentTime = 0
            }
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func seek(to fraction: Double) {
        guard let player else { return }
        let clamped = min(max(fraction, 0), 1)
        player.currentTime = duration * clamped
        currentTime = player.currentTime
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        peakTask?.cancel()
        player?.stop()
        player = nil
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.currentTime = self.duration
            self.timer?.invalidate()
            self.timer = nil
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
            }
        }
    }
}

private struct HistoryWaveformView: View {
    let peaks: [CGFloat]
    let progress: Double
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let count = max(peaks.count, 1)
                let gap: CGFloat = 2
                let barWidth = max(1, (size.width - CGFloat(count - 1) * gap) / CGFloat(count))
                let playedX = size.width * progress
                for (index, peak) in peaks.enumerated() {
                    let x = CGFloat(index) * (barWidth + gap)
                    let height = max(3, min(size.height, peak * size.height))
                    let rect = CGRect(
                        x: x,
                        y: (size.height - height) / 2,
                        width: barWidth,
                        height: height
                    )
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .color(x <= playedX ? Color.accentColor : Color(nsColor: .secondaryLabelColor).opacity(0.28))
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onSeek(value.location.x / max(geometry.size.width, 1))
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("原始语音波形")
            .accessibilityValue("已播放 \(Int(progress * 100))%")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    onSeek(min(1, progress + 0.05))
                case .decrement:
                    onSeek(max(0, progress - 0.05))
                @unknown default:
                    break
                }
            }
        }
    }
}

private enum HistoryAudioPeakReader {
    static func peaks(url: URL, count: Int) -> [CGFloat] {
        guard count > 0, let file = try? AVAudioFile(forReading: url) else {
            return Array(repeating: 0.08, count: max(count, 0))
        }
        let format = file.processingFormat
        let totalFrames = max(file.length, 1)
        let bucketSize = max(totalFrames / AVAudioFramePosition(count), 1)
        let frameCapacity: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
            return Array(repeating: 0.08, count: count)
        }
        var values = Array(repeating: Float.zero, count: count)
        file.framePosition = 0
        while file.framePosition < totalFrames {
            do {
                try file.read(into: buffer)
            } catch {
                break
            }
            guard let channel = buffer.floatChannelData?[0] else { break }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { break }
            let startFrame = file.framePosition - AVAudioFramePosition(frames)
            for index in 0..<frames {
                let frame = startFrame + AVAudioFramePosition(index)
                let bucket = min(max(Int(frame / bucketSize), 0), count - 1)
                values[bucket] = max(values[bucket], abs(channel[index]))
            }
        }
        let maximum = max(values.max() ?? 0, 0.0001)
        return values.map { CGFloat(max(0.05, min(1, $0 / maximum))) }
    }
}

private extension HistoryStatusTone {
    var color: Color {
        switch self {
        case .neutral: return Color(nsColor: .secondaryLabelColor)
        case .success: return .green
        case .attention: return .orange
        case .failure: return .red
        case .active: return .accentColor
        }
    }

    var symbol: String {
        switch self {
        case .neutral: return "circle"
        case .success: return "checkmark.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.circle.fill"
        case .active: return "waveform"
        }
    }
}

private extension HistoryStageState {
    var color: Color {
        switch self {
        case .complete: return .green
        case .skipped: return Color(nsColor: .secondaryLabelColor)
        case .failed: return .red
        case .attention: return .orange
        case .pending: return .accentColor
        case .unavailable: return Color(nsColor: .secondaryLabelColor)
        }
    }
}

private extension DictationAttemptKind {
    var label: String {
        switch self {
        case .full: return "完整流程"
        case .asrOnly: return "仅转写"
        case .polishOnly: return "仅润色"
        }
    }
}
