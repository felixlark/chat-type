import AppKit
import Testing
@testable import ChatType

@MainActor private final class PasteProbe: PinnedPasteTarget {
    private var storedValue: String? = "前🙂选中后"
    var onRead: (() -> Void)?
    var value: String? {
        get { onRead?(); return storedValue }
        set { storedValue = newValue }
    }
    let processIdentifier: pid_t = 12345
    var placeholderLabel: String?
    var focus = true
    var capabilitiesCurrent = true
    var checks = 0
    var onCheck: ((Int) -> Void)?
    func hasPasteFocus(selection: NSRange) -> Bool { checks += 1; onCheck?(checks); return focus }
    func hasCurrentPasteCapabilities() -> Bool { capabilitiesCurrent }
}

@MainActor private final class WebInputProbe: LiveTextTarget {
    let pin: PasteProbe
    var writes = 0
    init(_ pin: PasteProbe) { self.pin = pin }
    var value: String? { pin.value }
    var selection: NSRange? { NSRange(location: 3, length: 2) }
    var nativePasteTarget: (any PinnedPasteTarget)? { pin }
    func write(_ value: String, caret: Int) -> LiveTextWriteResult { writes += 1; return .rejected }
}

@MainActor private final class EmptyUnselectedInputProbe: LiveTextTarget {
    let pin: PasteProbe
    var writes = 0
    init(_ pin: PasteProbe) { self.pin = pin }
    var value: String? { pin.value }
    var selection: NSRange? { nil }
    var initialSpan: LiveTextSpan? { LiveTextSpan(value: "", selection: NSRange(location: 0, length: 0)) }
    var nativePasteTarget: (any PinnedPasteTarget)? { pin }
    func write(_ value: String, caret: Int) -> LiveTextWriteResult { writes += 1; return .rejected }
}

@MainActor private final class InitiallyUnreadableEmptyPasteProbe: PinnedPasteTarget {
    var storedValue: String?
    var numberOfCharacters = 0
    let processIdentifier: pid_t = 23456
    var placeholderLabel: String?
    var focus = true
    var value: String? { storedValue }
    func hasCurrentPasteCapabilities() -> Bool { true }
    func matchesOriginal(_ original: String) -> Bool {
        original.isEmpty && storedValue == nil && numberOfCharacters == 0
    }
    func hasPasteFocus(selection: NSRange) -> Bool { focus }
}

@MainActor private final class InitiallyUnreadableEmptyInputProbe: LiveTextTarget {
    let pin: InitiallyUnreadableEmptyPasteProbe
    var writes = 0
    init(_ pin: InitiallyUnreadableEmptyPasteProbe) { self.pin = pin }
    var value: String? { pin.value }
    var selection: NSRange? { nil }
    var initialSpan: LiveTextSpan? {
        AXTextInsertionAnchor.span(
            value: pin.value,
            selection: nil,
            placeholder: nil,
            numberOfCharacters: pin.numberOfCharacters
        )
    }
    var nativePasteTarget: (any PinnedPasteTarget)? { pin }
    func write(_ value: String, caret: Int) -> LiveTextWriteResult { writes += 1; return .rejected }
}

@MainActor private func makeTestInjector(
    pasteboard: NSPasteboard,
    sendPaste: @escaping @MainActor (PasteEventRoute) throws -> Void,
    settleAfterPaste: @escaping @MainActor () -> Void = {}
) -> TextInjector {
    TextInjector(
        pasteboard: pasteboard,
        sendPaste: sendPaste,
        settleAfterPaste: settleAfterPaste,
        receiptObservationBudgetNanoseconds: 30_000_000,
        receiptPollIntervalMicroseconds: 5_000
    )
}

@Test @MainActor func webTargetUsesOneVerifiedNativePasteAtCapturedSelection() async throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe(), target = WebInputProbe(pin)
    var posts: [PasteEventRoute] = []
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        posts.append(route); pin.value = "前🙂终稿后"
    })
    let input = LiveTextInput(capture: { _ in target })
    input.begin(context: nil, enabled: true)
    #expect(try await input.finish("终稿", injector: injector) == .pasted)
    #expect(posts == [.application(pin.processIdentifier)] && target.writes == 0)
}

@Test @MainActor func emptyUnselectedTargetUsesOneVerifiedNativePaste() async throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.value = ""
    let target = EmptyUnselectedInputProbe(pin)
    var posts: [PasteEventRoute] = []
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        posts.append(route)
        pin.value = "终稿"
    })
    let input = LiveTextInput(capture: { _ in target })
    input.begin(context: nil, enabled: true)
    #expect(try await input.finish("终稿", injector: injector) == .pasted)
    #expect(posts == [.application(pin.processIdentifier)])
    #expect(target.writes == 0)
}

@Test func emptySelectionlessAXTargetCreatesCaretAnchor() throws {
    for value in ["", "\n"] {
        let span = try #require(AXTextInsertionAnchor.span(
            value: value,
            selection: nil,
            placeholder: nil,
            numberOfCharacters: value.utf16.count
        ))
        #expect(span.original == value)
        #expect(span.selection == NSRange(location: 0, length: 0))
    }
}

@Test func characterCountMustAgreeWithInferredEmptyValue() {
    #expect(AXTextInsertionAnchor.span(
        value: "",
        selection: nil,
        placeholder: nil,
        numberOfCharacters: 3
    ) == nil)
    #expect(AXTextInsertionAnchor.span(
        value: "\n",
        selection: nil,
        placeholder: nil,
        numberOfCharacters: 4
    ) == nil)
}

@Test func missingAXValueWithZeroCharactersCreatesEmptyAnchor() throws {
    let span = try #require(AXTextInsertionAnchor.span(
        value: nil,
        selection: nil,
        placeholder: "输入消息",
        numberOfCharacters: 0
    ))
    #expect(span.original.isEmpty)
    #expect(span.selection == NSRange(location: 0, length: 0))
}

@Test @MainActor func initiallyUnreadableEmptyTargetUsesPostPasteReceiptOnce() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let target = InitiallyUnreadableEmptyPasteProbe()
    let span = try #require(LiveTextSpan(value: "", selection: NSRange(location: 0, length: 0)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        posts += 1
        #expect(route == .application(target.processIdentifier))
        target.storedValue = "终稿"
    })
    #expect(try injector.injectPinned(
        text: "终稿",
        span: span,
        target: target,
        configuration: InjectionConfig()
    ) == .pasted)
    #expect(posts == 1)
}

@Test @MainActor func liveInputUsesPinnedBranchFromZeroCharacterAnchorWhenAXValueIsUnreadable() async throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = InitiallyUnreadableEmptyPasteProbe()
    let target = InitiallyUnreadableEmptyInputProbe(pin)
    #expect(pin.value == nil)
    #expect(pin.numberOfCharacters == 0)
    let initialSpan = try #require(target.initialSpan)
    #expect(initialSpan.original.isEmpty)
    #expect(initialSpan.selection == NSRange(location: 0, length: 0))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        posts += 1
        #expect(route == .application(pin.processIdentifier))
        pin.storedValue = "终稿"
        pin.numberOfCharacters = 2
    })
    let input = LiveTextInput(capture: { _ in target })
    input.begin(context: nil, enabled: true)
    #expect(try await input.finish("终稿", injector: injector) == .pasted)
    #expect(posts == 1)
    #expect(pin.value == "终稿")
    #expect(pin.focus)
    #expect(target.writes == 0)
}

@Test func placeholderOnlySelectionlessAXTargetCreatesCaretAnchor() throws {
    let span = try #require(AXTextInsertionAnchor.span(
        value: "输入消息",
        selection: nil,
        placeholder: "输入消息",
        numberOfCharacters: 0
    ))
    #expect(span.original == "输入消息")
    #expect(span.selection == NSRange(location: 0, length: 0))
}

@Test func placeholderWithoutZeroCharacterEvidenceIsNotAnEmptyAnchor() {
    #expect(AXTextInsertionAnchor.span(
        value: "输入消息",
        selection: nil,
        placeholder: "输入消息",
        numberOfCharacters: nil
    ) == nil)
    #expect(AXTextInsertionAnchor.span(
        value: "输入消息",
        selection: nil,
        placeholder: "输入消息",
        numberOfCharacters: 4
    ) == nil)
}

@Test func nonemptySelectionlessAXTargetIsRejectedAsUnanchored() {
    #expect(AXTextInsertionAnchor.span(
        value: "用户原草稿",
        selection: nil,
        placeholder: "输入消息",
        numberOfCharacters: 5
    ) == nil)
}

@Test func titleLikeTextWithoutPlaceholderValueIsNotAnEmptyAnchor() {
    #expect(AXTextInsertionAnchor.span(
        value: "同名真实草稿",
        selection: nil,
        placeholder: nil,
        numberOfCharacters: 6
    ) == nil)
}

@Test @MainActor func ambiguousNativePasteNeverPostsTwiceOrClaimsSuccess() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        posts += 1
        pin.value = "editor changed independently"
    })
    do { _ = try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: InjectionConfig()); Issue.record("Changed but unconfirmed content must remain unknown") }
    catch { #expect(error is EditorDeliveryError) }
    #expect(posts == 1)
}

@Test @MainActor func unchangedNativePasteFallsBackToClipboardAfterOneEvent() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var routes: [PasteEventRoute] = []
    let injector = makeTestInjector(pasteboard: board, sendPaste: { routes.append($0) })
    let outcome = try injector.injectPinned(
        text: "终稿",
        span: span,
        target: pin,
        configuration: InjectionConfig()
    )
    #expect(outcome == .copiedToClipboard(reason: .pasteNotDelivered))
    #expect(routes == [.application(pin.processIdentifier)])
    #expect(board.string(forType: .string) == "终稿")
}

@Test @MainActor func focusLossAfterUnchangedPasteRemainsUnknownWithoutPostingAgain() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var routes: [PasteEventRoute] = []
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        routes.append(route)
        pin.focus = false
    })
    do {
        _ = try injector.injectPinned(
            text: "终稿",
            span: span,
            target: pin,
            configuration: InjectionConfig()
        )
        Issue.record("Focus loss must remain ambiguous")
    } catch {
        #expect(error is EditorDeliveryError)
    }
    #expect(routes == [.application(pin.processIdentifier)])
}

@Test @MainActor func clipboardChangeAfterUnchangedPasteRemainsAnExplicitFailure() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var routes: [PasteEventRoute] = []
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        routes.append(route)
        if route == .application(pin.processIdentifier) {
            board.clearContents()
            board.setString("later user copy", forType: .string)
        }
    })
    do {
        _ = try injector.injectPinned(
            text: "终稿",
            span: span,
            target: pin,
            configuration: InjectionConfig()
        )
        Issue.record("Changed clipboard must not be presented as a usable clipboard fallback")
    } catch {
        #expect(error as? InjectionError == .clipboardChanged)
    }
    #expect(routes == [.application(pin.processIdentifier)])
    #expect(board.string(forType: .string) == "later user copy")
}

@Test @MainActor func delayedExactNativeReceiptIsObservedWithoutPostingAgain() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0, postReads = 0
    pin.onRead = {
        if posts == 1 {
            postReads += 1
            if postReads == 2 { pin.value = "前🙂终稿后" }
        }
    }
    let injector = makeTestInjector(pasteboard: board, sendPaste: { route in
        #expect(route == .application(pin.processIdentifier))
        posts += 1
    })
    #expect(try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: InjectionConfig()) == .pasted)
    #expect(posts == 1 && postReads == 2)
}

@Test @MainActor func unknownReceiptNeverRestoresClipboardBeforePossibleDelayedConsumption() async throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    board.setString("original clipboard", forType: .string)
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        posts += 1
        pin.value = "unrelated editor content"
    })
    var config = InjectionConfig(); config.preserveClipboard = true; config.restoreDelayMilliseconds = 0
    do { _ = try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: config); Issue.record("Missing receipt must remain unknown") }
    catch { #expect(error is EditorDeliveryError) }
    for _ in 0..<10 { await Task.yield() }
    #expect(posts == 1 && board.string(forType: .string) == "终稿")
}

@Test @MainActor func changedPinnedSelectionCannotPasteIntoAnotherFocusedInput() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.onCheck = { count in if count == 2 { pin.focus = false } }
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in posts += 1 })
    #expect(try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: InjectionConfig()) == .copiedToClipboard(reason: .originalTargetUnavailable))
    #expect(posts == 0 && pin.value == span.original)
}

@Test @MainActor func preSendCapabilityLossFallsBackWithoutPosting() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.onCheck = { count in if count == 2 { pin.capabilitiesCurrent = false } }
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in posts += 1 })
    #expect(try injector.injectPinned(
        text: "终稿",
        span: span,
        target: pin,
        configuration: InjectionConfig()
    ) == .copiedToClipboard(reason: .originalTargetUnavailable))
    #expect(posts == 0)
    #expect(pin.value == span.original)
    #expect(board.string(forType: .string) == "终稿")
}

@Test @MainActor func unsafeCapabilitiesFallBackBeforeAnyPost() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.capabilitiesCurrent = false
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in posts += 1 })
    #expect(try injector.injectPinned(
        text: "终稿",
        span: span,
        target: pin,
        configuration: InjectionConfig()
    ) == .copiedToClipboard(reason: .originalTargetUnavailable))
    #expect(posts == 0)
    #expect(board.string(forType: .string) == "终稿")
}

@Test @MainActor func unfocusedTargetStaysUnfocusedAndCopiesWithoutPosting() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.focus = false
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in posts += 1 })
    #expect(try injector.injectPinned(
        text: "终稿",
        span: span,
        target: pin,
        configuration: InjectionConfig()
    ) == .copiedToClipboard(reason: .originalTargetUnavailable))
    #expect(posts == 0)
    #expect(pin.focus == false)
    #expect(board.string(forType: .string) == "终稿")
}

@Test @MainActor func clipboardChangeBeforeEventPreventsPasteOfSomeoneElsesCopy() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.onCheck = { count in if count == 2 { board.clearContents(); board.setString("later user copy", forType: .string) } }
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in posts += 1 })
    do { _ = try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: InjectionConfig()); Issue.record("Changed clipboard must stop output") }
    catch { #expect(error as? InjectionError == .clipboardChanged) }
    #expect(posts == 0 && board.string(forType: .string) == "later user copy")
}

@Test @MainActor func targetAndClipboardTakeoverBeforeSendIsVisibleFailureWithoutPost() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.onCheck = { count in
        if count == 2 {
            pin.capabilitiesCurrent = false
            board.clearContents()
            board.setString("later user copy", forType: .string)
        }
    }
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in posts += 1 })
    do {
        _ = try injector.injectPinned(
            text: "终稿",
            span: span,
            target: pin,
            configuration: InjectionConfig()
        )
        Issue.record("Clipboard takeover must not be reported as a usable copied fallback")
    } catch {
        #expect(error as? InjectionError == .clipboardChanged)
        #expect(error.localizedDescription.contains("剪贴板已变化"))
    }
    #expect(posts == 0)
    #expect(board.string(forType: .string) == "later user copy")
}

@Test(arguments: [false, true]) @MainActor
func clipboardRestoresOnlyAfterReceiptAndOnlyWhileStillOwned(newCopy: Bool) async throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    board.setString("original clipboard", forType: .string)
    let pin = PasteProbe()
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 3, length: 2)))
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        #expect(board.string(forType: .string) == "终稿")
    }, settleAfterPaste: {
        #expect(board.string(forType: .string) == "终稿")
        pin.value = "前🙂终稿后"
        if newCopy { board.clearContents(); board.setString("later user copy", forType: .string) }
    })
    var config = InjectionConfig(); config.preserveClipboard = true; config.restoreDelayMilliseconds = 0
    #expect(try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: config) == .pasted)
    for _ in 0..<10 { await Task.yield() }
    #expect(board.string(forType: .string) == (newCopy ? "later user copy" : "original clipboard"))
}

@Test func emptyChromiumPlaceholderReceiptRequiresExactWholeContent() throws {
    let span = try #require(LiveTextSpan(value: "Work with Codex\n", selection: NSRange(location: 0, length: 0)))
    #expect(PinnedPasteReceipt.matches(observed: "终稿", span: span, inserted: "终稿", placeholder: "Work with Codex"))
    #expect(PinnedPasteReceipt.matches(observed: "终稿\n", span: span, inserted: "终稿", placeholder: "Work with Codex"))
    #expect(PinnedPasteReceipt.matches(observed: "终稿Work with Codex\n", span: span, inserted: "终稿", placeholder: "Work with Codex"))
    #expect(!PinnedPasteReceipt.matches(observed: "别的终稿\n", span: span, inserted: "终稿", placeholder: "Work with Codex"))
    #expect(!PinnedPasteReceipt.matches(observed: "终稿\n\n", span: span, inserted: "终稿", placeholder: "Work with Codex"))
    #expect(!PinnedPasteReceipt.matches(observed: "终稿\n", span: span, inserted: "终稿", placeholder: "different"))
    #expect(!PinnedPasteReceipt.matches(observed: nil, span: span, inserted: "终稿", placeholder: "Work with Codex"))
}

@Test func emptyWebParagraphReceiptRequiresExactWholeContent() throws {
    let span = try #require(LiveTextSpan(value: "\n", selection: NSRange(location: 0, length: 0)))
    for final in ["终稿。", "第一行。\n第二行。", "保留末尾换行。\n"] {
        #expect(PinnedPasteReceipt.matches(observed: final, span: span, inserted: final, placeholder: nil))
        #expect(PinnedPasteReceipt.matches(observed: final + "\n", span: span, inserted: final, placeholder: nil))
        #expect(!PinnedPasteReceipt.matches(observed: final + "\n\n", span: span, inserted: final, placeholder: nil))
        #expect(!PinnedPasteReceipt.matches(observed: "别的" + final, span: span, inserted: final, placeholder: nil))
    }
    #expect(!PinnedPasteReceipt.matches(observed: nil, span: span, inserted: "终稿。", placeholder: nil))
    let nonempty = try #require(LiveTextSpan(value: "原文\n", selection: NSRange(location: 0, length: 0)))
    #expect(!PinnedPasteReceipt.matches(observed: "终稿。", span: nonempty, inserted: "终稿。", placeholder: nil))
    let afterParagraph = try #require(LiveTextSpan(value: "\n", selection: NSRange(location: 1, length: 0)))
    #expect(!PinnedPasteReceipt.matches(observed: "终稿。", span: afterParagraph, inserted: "终稿。", placeholder: nil))
}

@Test func emptyNativeValueReceiptRequiresExactWholeContent() throws {
    let span = try #require(LiveTextSpan(value: "", selection: NSRange(location: 0, length: 0)))
    for final in ["终稿。", "第一行。\n第二行。"] {
        #expect(PinnedPasteReceipt.matches(observed: final, span: span, inserted: final, placeholder: nil))
        #expect(PinnedPasteReceipt.matches(observed: final + "\n", span: span, inserted: final, placeholder: nil))
        #expect(!PinnedPasteReceipt.matches(observed: final + "\n\n", span: span, inserted: final, placeholder: nil))
        #expect(!PinnedPasteReceipt.matches(observed: "别的" + final, span: span, inserted: final, placeholder: nil))
    }
}

@Test @MainActor func emptyWebParagraphNativePasteIsAcknowledgedWithoutAnotherEvent() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe(); pin.value = "\n"
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 0, length: 0)))
    var posts = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        posts += 1; pin.value = "原输入框收到终稿。"
    })
    #expect(try injector.injectPinned(text: "原输入框收到终稿。", span: span, target: pin, configuration: InjectionConfig()) == .pasted)
    #expect(posts == 1)
}

@Test(arguments: ["终稿", "终稿\n"]) @MainActor
func nativePasteUsesCapturedPlaceholderLabelForReceipt(observed: String) throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe(); pin.value = "Work with Codex\n"; pin.placeholderLabel = "Work with Codex"
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 0, length: 0)))
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        pin.placeholderLabel = nil; pin.value = observed
    })
    #expect(try injector.injectPinned(text: "终稿", span: span, target: pin, configuration: InjectionConfig()) == .pasted)
}

@Test @MainActor func codexPlaceholderWithoutParagraphBreakIsNotTreatedAsUserText() throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.value = "Ask for follow-up changes"
    pin.placeholderLabel = "Ask for follow-up changes"
    let span = try #require(LiveTextSpan(value: pin.value!, selection: NSRange(location: 0, length: 0)))
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        pin.placeholderLabel = nil
        pin.value = "把它做成一个 Skill 吧。"
    })
    #expect(try injector.injectPinned(
        text: "把它做成一个 Skill 吧。",
        span: span,
        target: pin,
        configuration: InjectionConfig()
    ) == .pasted)
}

@Test(arguments: [true, false]) @MainActor
func placeholderLostDuringRecordingStillRequiresExactReceipt(readableSelection: Bool) throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    pin.value = "Ask for follow-up changes"
    let span = try #require(AXTextInsertionAnchor.span(value: pin.value,
        selection: readableSelection ? NSRange(location: 0, length: 0) : nil,
        placeholder: pin.value, numberOfCharacters: 0))
    let final = "正文🙂\n第二行"
    var sends = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        sends += 1
        pin.value = final
        pin.focus = false // Insertion moves the caret away from its original position.
    })
    #expect(try injector.injectPinned(text: final, span: span, target: pin, configuration: InjectionConfig()) == .pasted)
    #expect(sends == 1)
    #expect(!PinnedPasteReceipt.matches(observed: "别文🙂\n第二行", span: span, inserted: final, placeholder: span.capturedPlaceholder))
}

@Test(arguments: [0, 25, -1]) @MainActor
func disappearingHintOnlyAllowsPasteWithProofOfEmptyField(count: Int) throws {
    let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
    let pin = PasteProbe()
    let hint = "Ask for follow-up changes"
    let span = try #require(AXTextInsertionAnchor.span(value: hint,
        selection: NSRange(location: 0, length: 0), placeholder: hint,
        numberOfCharacters: count < 0 ? nil : count))
    pin.value = ""
    var sends = 0
    let injector = makeTestInjector(pasteboard: board, sendPaste: { _ in
        sends += 1
        pin.value = "完整终稿"
    })
    let result = try injector.injectPinned(text: "完整终稿", span: span, target: pin, configuration: InjectionConfig())
    #expect(sends == (count == 0 ? 1 : 0))
    #expect(result == (count == 0 ? .pasted : .copiedToClipboard(reason: .originalTargetUnavailable)))
    pin.value = "新草稿"
    #expect(!pin.matchesAnchor(span))
}
