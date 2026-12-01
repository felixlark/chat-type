import AppKit
import ApplicationServices
import Foundation
import OSLog

struct EditableTextSnapshot: Sendable, Equatable {
    let value: String
    let selectedRange: CFRange

    static func == (lhs: EditableTextSnapshot, rhs: EditableTextSnapshot) -> Bool {
        lhs.value == rhs.value &&
            lhs.selectedRange.location == rhs.selectedRange.location &&
            lhs.selectedRange.length == rhs.selectedRange.length
    }
}

enum TextInsertionPlan: Sendable, Equatable {
    case keyPressPaste
    case clipboardFallback(reason: ClipboardFallbackReason)
}

struct LaunchAppContext: Sendable, Equatable {
    let bundleIdentifier: String?
    let localizedName: String?
    let processIdentifier: pid_t

    @MainActor
    static func current() -> LaunchAppContext? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        return LaunchAppContext(
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName,
            processIdentifier: app.processIdentifier
        )
    }
}

enum InjectionError: LocalizedError {
    case keyEventFailed
    case clipboardUnavailable
    case clipboardChanged

    var errorDescription: String? {
        switch self {
        case .clipboardUnavailable:
            return "无法写入剪贴板。"
        case .clipboardChanged:
            return "输出前剪贴板已变化，未自动粘贴；终稿仍保留在 History。"
        case .keyEventFailed:
            return "生成 Cmd+V 事件失败。"
        }
    }
}

enum ClipboardFallbackReason: Sendable, Equatable {
    case userSelected
    case accessibilityPermissionRequired
    case noEditableTarget
    case originalTargetUnavailable
    case pasteNotDelivered

    var statusDetail: String {
        switch self {
        case .userSelected: return "Copied to clipboard as selected"
        case .accessibilityPermissionRequired:
            return "Copied to clipboard. Grant Accessibility access for auto-paste."
        case .originalTargetUnavailable:
            return "原输入框已变化或不可写；终稿已复制，请核对框内临时文字。"
        case .pasteNotDelivered:
            return "Automatic paste was not delivered; the transcript remains in the clipboard."
        case .noEditableTarget:
            return "Copied to clipboard"
        }
    }

    var overlaySubtitle: String {
        switch self {
        case .userSelected: return "已按设置复制到剪贴板。"
        case .accessibilityPermissionRequired:
            return "Accessibility permission is off, so ChatType left the text in the clipboard."
        case .originalTargetUnavailable:
            return "原输入框已变化或不可写；终稿已复制，请核对框内临时文字。"
        case .pasteNotDelivered:
            return "自动粘贴没有送达；终稿仍在剪贴板，可手动粘贴。"
        case .noEditableTarget:
            return "No editable cursor was found. Paste manually."
        }
    }
}

enum InjectionOutcome: Sendable, Equatable {
    case pasted
    case copiedToClipboard(reason: ClipboardFallbackReason)
}

@MainActor
protocol PinnedPasteTarget: AnyObject {
    var value: String? { get }
    var processIdentifier: pid_t { get }
    var placeholderLabel: String? { get }
    func requestPasteFocus(selection: NSRange)
    func hasPasteFocus(selection: NSRange) -> Bool
}

enum PinnedPasteReceipt {
    static func matches(observed: String?, span: LiveTextSpan, inserted: String, placeholder: String?) -> Bool {
        if observed == span.replacing(with: inserted, current: span.original) { return true }
        // An empty web paragraph can expose either its placeholder plus LF or
        // just LF as AXValue. Codex can also expose the placeholder without a
        // LF. Inserting content removes the placeholder and any structural LF.
        // Keep this alternative confined to an empty paragraph at its start.
        guard span.selection == NSRange(location: 0, length: 0) else { return false }
        let isEmptyParagraph = span.original == "\n"
        let isPlaceholderParagraph = placeholder.map {
            !$0.isEmpty && (span.original == $0 || span.original == $0 + "\n")
        } ?? false
        guard isEmptyParagraph || isPlaceholderParagraph else { return false }
        // Chromium omits the empty paragraph separator once actual content
        // is inserted; other web editors retain it in their AXValue.
        return observed == inserted || observed == inserted + "\n"
    }
}

enum PasteEventRoute: Sendable, Equatable {
    case application(pid_t)
    case global
}

enum PinnedPasteObservation: Sendable, Equatable {
    case delivered
    case unchanged
    case ambiguous
}

@MainActor
protocol TextInjecting: AnyObject {
    func copyToClipboard(text: String) throws -> InjectionOutcome
    func injectPinned(text: String, span: LiveTextSpan, target: any PinnedPasteTarget,
                      configuration: InjectionConfig) throws -> InjectionOutcome
    func inject(
        text: String,
        preserveClipboard: Bool,
        restoreDelayMilliseconds: UInt64,
        launchAppContext: LaunchAppContext?
    ) throws -> InjectionOutcome
}

extension TextInjecting {
    func copyToClipboard(text: String) throws -> InjectionOutcome { throw InjectionError.clipboardUnavailable }
    func injectPinned(text: String, span: LiveTextSpan, target: any PinnedPasteTarget,
                      configuration: InjectionConfig) throws -> InjectionOutcome { throw InjectionError.keyEventFailed }
}

@MainActor
final class TextInjector: TextInjecting {
    private static let targetUIResponseBudgetNanoseconds: UInt64 = 1_000_000_000
    private static let eventSpacingMicroseconds: useconds_t = 8_000
    private let pasteboard: NSPasteboard
    private let sendPaste: @MainActor (PasteEventRoute) throws -> Void
    private let settleAfterPaste: @MainActor () -> Void
    private let receiptObservationBudgetNanoseconds: UInt64
    private let receiptPollIntervalMicroseconds: useconds_t

    init(pasteboard: NSPasteboard = .general,
         sendPaste: @escaping @MainActor (PasteEventRoute) throws -> Void = TextInjector.postPaste,
         settleAfterPaste: @escaping @MainActor () -> Void = { usleep(150_000) },
         receiptObservationBudgetNanoseconds: UInt64 = TextInjector.targetUIResponseBudgetNanoseconds,
         receiptPollIntervalMicroseconds: useconds_t = 25_000) {
        self.pasteboard = pasteboard
        self.sendPaste = sendPaste
        self.settleAfterPaste = settleAfterPaste
        self.receiptObservationBudgetNanoseconds = receiptObservationBudgetNanoseconds
        self.receiptPollIntervalMicroseconds = receiptPollIntervalMicroseconds
    }

    func copyToClipboard(text: String) throws -> InjectionOutcome {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { throw InjectionError.clipboardUnavailable }
        return .copiedToClipboard(reason: .userSelected)
    }

    func injectPinned(text: String, span: LiveTextSpan, target: any PinnedPasteTarget,
                      configuration: InjectionConfig) throws -> InjectionOutcome {
        target.requestPasteFocus(selection: span.selection)
        guard waitForPasteTarget(launchAppContext: nil, pinned: target, selection: span.selection),
              target.value == span.original else {
            _ = try copyToClipboard(text: text)
            return .copiedToClipboard(reason: .originalTargetUnavailable)
        }
        let snapshot = configuration.preserveClipboard ? PasteboardSnapshot.capture(from: pasteboard) : nil
        let placeholder = target.placeholderLabel
        _ = try copyToClipboard(text: text)
        let ownedChangeCount = pasteboard.changeCount
        // The existing pre-paste settle also applies to the pinned path.
        usleep(60_000)
        let targetReady = target.hasPasteFocus(selection: span.selection) && target.value == span.original
        guard pasteboard.changeCount == ownedChangeCount else { throw InjectionError.clipboardChanged }
        guard targetReady else {
            return .copiedToClipboard(reason: .originalTargetUnavailable)
        }
        // Keep post -> receipt synchronous on MainActor. Cancellation cannot
        // interleave a cancelled journal between the event and its receipt.
        try sendPaste(.application(target.processIdentifier))
        settleAfterPaste()
        let observation = observePinnedPaste(
            text: text,
            span: span,
            target: target,
            placeholder: placeholder
        )

        if observation == .unchanged {
            guard pasteboard.changeCount == ownedChangeCount else {
                throw InjectionError.clipboardChanged
            }
        }

        switch observation {
        case .delivered:
            break
        case .unchanged:
            return .copiedToClipboard(reason: .pasteNotDelivered)
        case .ambiguous:
            throw EditorDeliveryError.outputUnknown
        }
        if let snapshot {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: configuration.restoreDelayMilliseconds * 1_000_000)
                guard self.pasteboard.changeCount == ownedChangeCount else { return }
                snapshot.restore(to: self.pasteboard)
            }
        }
        return .pasted
    }

    private func observePinnedPaste(
        text: String,
        span: LiveTextSpan,
        target: any PinnedPasteTarget,
        placeholder: String?
    ) -> PinnedPasteObservation {
        let deadline = DispatchTime.now().uptimeNanoseconds + receiptObservationBudgetNanoseconds
        var observed = target.value
        var changed = observed != span.original
        var focusLost = !target.hasPasteFocus(selection: span.selection)

        while true {
            if PinnedPasteReceipt.matches(
                observed: observed,
                span: span,
                inserted: text,
                placeholder: placeholder
            ) {
                return .delivered
            }
            guard DispatchTime.now().uptimeNanoseconds < deadline else { break }
            usleep(receiptPollIntervalMicroseconds)
            observed = target.value
            changed = changed || observed != span.original
            focusLost = focusLost || !target.hasPasteFocus(selection: span.selection)
        }

        let observedLength = observed?.utf16.count ?? -1
        let breaks = observed?.filter { $0 == "\n" }.count ?? -1
        logger.error("Pinned paste receipt unavailable: originalUTF16=\(span.original.utf16.count, privacy: .public), insertedUTF16=\(text.utf16.count, privacy: .public), observedUTF16=\(observedLength, privacy: .public), observedParagraphBreaks=\(breaks, privacy: .public), changed=\(changed, privacy: .public), focusLost=\(focusLost, privacy: .public)")
        return changed || focusLost ? .ambiguous : .unchanged
    }
    private let logger = Logger(
        subsystem: AppIdentity.loggingSubsystem,
        category: "TextInjector"
    )

    nonisolated static func injectionOutcome(
        hasEditableTextFocus: Bool,
        accessibilityTrusted: Bool
    ) -> InjectionOutcome {
        guard accessibilityTrusted else {
            return .copiedToClipboard(reason: .accessibilityPermissionRequired)
        }
        guard hasEditableTextFocus else {
            return .copiedToClipboard(reason: .noEditableTarget)
        }
        return .pasted
    }

    nonisolated static func injectionPlan(
        text _: String,
        accessibilityTrusted: Bool,
        editableTextSnapshot _: EditableTextSnapshot?,
        fallbackEditableTextSnapshot _: EditableTextSnapshot?,
        hasEditableTextFocus: Bool,
        hasFallbackEditableTextFocus: Bool
    ) -> TextInsertionPlan {
        guard accessibilityTrusted else {
            return .clipboardFallback(reason: .accessibilityPermissionRequired)
        }

        guard hasEditableTextFocus || hasFallbackEditableTextFocus else {
            return .clipboardFallback(reason: .noEditableTarget)
        }

        return .keyPressPaste
    }

    func inject(
        text: String,
        preserveClipboard: Bool,
        restoreDelayMilliseconds: UInt64,
        launchAppContext: LaunchAppContext?
    ) throws -> InjectionOutcome {
        let accessibilityTrusted = AccessibilityPermission.isTrusted()
        if !accessibilityTrusted {
            AccessibilityPermission.requestTrustIfNeeded()
        }

        let hasEditableTextFocus = accessibilityTrusted && FocusedElementInspector.hasEditableTextFocus()
        let hasFallbackEditableTextFocus = accessibilityTrusted &&
            FocusedElementInspector.hasEditableTextFocus(in: launchAppContext)
        let plan = Self.injectionPlan(
            text: text,
            accessibilityTrusted: accessibilityTrusted,
            editableTextSnapshot: nil,
            fallbackEditableTextSnapshot: nil,
            hasEditableTextFocus: hasEditableTextFocus,
            hasFallbackEditableTextFocus: hasFallbackEditableTextFocus
        )

        logger.info(
            "Injection plan resolved to \(String(describing: plan), privacy: .public); currentEditableFocus=\(hasEditableTextFocus, privacy: .public); fallbackEditableFocus=\(hasFallbackEditableTextFocus, privacy: .public); hasLaunchAppContext=\(launchAppContext != nil, privacy: .public)"
        )

        switch plan {
        case .clipboardFallback(let reason):
            copyToPasteboard(text)
            return .copiedToClipboard(reason: reason)
        case .keyPressPaste:
            if let context = launchAppContext ?? LaunchAppContext.current(),
               let target = AXLiveTextTarget.capture(context),
               let value = target.value,
               let selection = target.selection,
               let span = LiveTextSpan(value: value, selection: selection) {
                var configuration = InjectionConfig()
                configuration.preserveClipboard = preserveClipboard
                configuration.restoreDelayMilliseconds = restoreDelayMilliseconds
                return try injectPinned(
                    text: text,
                    span: span,
                    target: target,
                    configuration: configuration
                )
            }
            return try pasteUsingClipboard(
                text: text,
                preserveClipboard: preserveClipboard,
                restoreDelayMilliseconds: restoreDelayMilliseconds,
                launchAppContext: launchAppContext
            )
        }
    }

    private func pasteUsingClipboard(
        text: String,
        preserveClipboard: Bool,
        restoreDelayMilliseconds: UInt64,
        launchAppContext: LaunchAppContext?
    ) throws -> InjectionOutcome {
        let snapshot = preserveClipboard ? PasteboardSnapshot.capture(from: pasteboard) : nil

        restoreLaunchAppIfNeeded(launchAppContext)
        guard waitForPasteTarget(launchAppContext: launchAppContext) else {
            logger.error("Paste target did not become frontmost before timeout; leaving transcript in clipboard")
            copyToPasteboard(text)
            return .copiedToClipboard(reason: .noEditableTarget)
        }

        copyToPasteboard(text)
        usleep(60_000)

        guard isPasteTargetReady(launchAppContext: launchAppContext) else {
            return .copiedToClipboard(reason: .noEditableTarget)
        }

        try sendPaste(.global)
        let ownedChangeCount = pasteboard.changeCount
        if let snapshot {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: restoreDelayMilliseconds * 1_000_000)
                guard self.pasteboard.changeCount == ownedChangeCount else { return }
                snapshot.restore(to: self.pasteboard)
            }
        }

        return .pasted
    }

    private static func postPaste(on route: PasteEventRoute) throws {
        guard
            let source = CGEventSource(stateID: .privateState),
            let commandDown = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: true),
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false),
            let commandUp = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: false)
        else {
            throw InjectionError.keyEventFailed
        }

        commandDown.flags = .maskCommand
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        for event in [commandDown, keyDown, keyUp, commandUp] {
            switch route {
            case .application(let processIdentifier):
                event.postToPid(processIdentifier)
            case .global:
                event.post(tap: .cghidEventTap)
            }
            usleep(Self.eventSpacingMicroseconds)
        }
    }

    private func waitForPasteTarget(launchAppContext: LaunchAppContext?, pinned: (any PinnedPasteTarget)? = nil,
                                    selection: NSRange = NSRange(location: 0, length: 0)) -> Bool {
        func ready() -> Bool { pinned?.hasPasteFocus(selection: selection) ?? isPasteTargetReady(launchAppContext: launchAppContext) }
        let deadline = DispatchTime.now().uptimeNanoseconds + Self.targetUIResponseBudgetNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if ready() {
                return true
            }
            if let pinned { pinned.requestPasteFocus(selection: selection) }
            else { restoreLaunchAppIfNeeded(launchAppContext) }
            usleep(25_000)
        }

        return ready()
    }

    private func isPasteTargetReady(launchAppContext: LaunchAppContext?) -> Bool {
        Self.isPasteTargetReady(
            launchAppProcessIdentifier: launchAppContext?.processIdentifier,
            frontmostProcessIdentifier: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            hasEditableTextFocus: FocusedElementInspector.hasEditableTextFocus()
        )
    }

    nonisolated static func isPasteTargetReady(
        launchAppProcessIdentifier: pid_t?,
        frontmostProcessIdentifier: pid_t?,
        hasEditableTextFocus: Bool
    ) -> Bool {
        guard hasEditableTextFocus else { return false }
        guard let launchAppProcessIdentifier else { return true }
        return frontmostProcessIdentifier == launchAppProcessIdentifier
    }

    private func restoreLaunchAppIfNeeded(_ launchAppContext: LaunchAppContext?) {
        guard
            let launchAppContext,
            let currentFrontmostApp = NSWorkspace.shared.frontmostApplication,
            currentFrontmostApp.processIdentifier != launchAppContext.processIdentifier,
            let app = NSRunningApplication(processIdentifier: launchAppContext.processIdentifier)
        else {
            return
        }

        let bundleIdentifier = launchAppContext.bundleIdentifier ?? "unknown"
        logger.info(
            "Reactivating launch app before paste: pid=\(launchAppContext.processIdentifier, privacy: .public) bundleID=\(bundleIdentifier, privacy: .public)"
        )
        app.activate(options: [.activateIgnoringOtherApps])
        usleep(120_000)
    }

    private func copyToPasteboard(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

private struct PasteboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let snapshot = pasteboard.pasteboardItems?.map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        } ?? []
        return PasteboardSnapshot(items: snapshot)
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        for item in items {
            let pasteboardItem = NSPasteboardItem()
            for (type, data) in item {
                pasteboardItem.setData(data, forType: type)
            }
            pasteboard.writeObjects([pasteboardItem])
        }
    }
}
