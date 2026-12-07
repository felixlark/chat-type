import AppKit
import ApplicationServices

struct LiveTextSpan: Equatable {
    let original: String
    let selection: NSRange
    init?(value: String, selection: NSRange) {
        guard selection.location >= 0, selection.length >= 0,
              selection.location <= value.utf16.count,
              selection.length <= value.utf16.count - selection.location else { return nil }
        original = value; self.selection = selection
    }
    func replacing(with text: String, current: String) -> String? {
        guard current == original else { return nil }
        return (original as NSString).replacingCharacters(in: selection, with: text)
    }
}

enum LiveTextWriteResult { case rejected, applied(observedValue: String?) }

@MainActor
protocol LiveTextTarget: AnyObject {
    var value: String? { get }
    var selection: NSRange? { get }
    var initialSpan: LiveTextSpan? { get }
    var nativePasteTarget: (any PinnedPasteTarget)? { get }
    func write(_ value: String, caret: Int) -> LiveTextWriteResult
}
extension LiveTextTarget {
    var initialSpan: LiveTextSpan? {
        guard let value, let selection else { return nil }
        return LiveTextSpan(value: value, selection: selection)
    }
    var nativePasteTarget: (any PinnedPasteTarget)? { nil }
}

enum AXTextInsertionAnchor {
    static func span(
        value: String?,
        selection: NSRange?,
        placeholder: String?,
        numberOfCharacters: Int?
    ) -> LiveTextSpan? {
        if let value, let selection {
            return LiveTextSpan(value: value, selection: selection)
        }
        guard let value else {
            guard numberOfCharacters == 0 else { return nil }
            return LiveTextSpan(value: "", selection: NSRange(location: 0, length: 0))
        }
        if value.isEmpty {
            guard numberOfCharacters == nil || numberOfCharacters == 0 else { return nil }
            return LiveTextSpan(value: value, selection: NSRange(location: 0, length: 0))
        }
        if value == "\n" {
            guard numberOfCharacters == nil || numberOfCharacters == 1 else { return nil }
            return LiveTextSpan(value: value, selection: NSRange(location: 0, length: 0))
        }
        guard let placeholder, !placeholder.isEmpty,
              value == placeholder || value == placeholder + "\n",
              numberOfCharacters == 0 else { return nil }
        return LiveTextSpan(value: value, selection: NSRange(location: 0, length: 0))
    }
}

@MainActor
protocol LiveTextInputControlling: AnyObject {
    func begin(context: LaunchAppContext?, enabled: Bool)
    func prepare() async
    func finish(_ text: String, injector: any TextInjecting, configuration: InjectionConfig) async throws -> InjectionOutcome?
    func suspend()
    func reset()
}
extension LiveTextInputControlling {
    func prepare() async {}
    func finish(_ text: String, injector: any TextInjecting) async throws -> InjectionOutcome? {
        try await finish(text, injector: injector, configuration: InjectionConfig())
    }
}

@MainActor
final class LiveTextInput: LiveTextInputControlling {
    typealias EditorFactory = @MainActor (LaunchAppContext?) -> (any PinnedEditorSession)?
    private let capture: @MainActor (LaunchAppContext?) -> (any LiveTextTarget)?
    private let editorFactory: EditorFactory
    private var target: (any LiveTextTarget)?
    private var span: LiveTextSpan?
    private var editor: (any PinnedEditorSession)?
    private var editorReady = false
    private var generation = 0
    private(set) var hasSession = false

    init(capture: @escaping @MainActor (LaunchAppContext?) -> (any LiveTextTarget)? = AXLiveTextTarget.capture,
         editorFactory: @escaping EditorFactory = { context in
             context?.bundleIdentifier == "com.sublimetext.4" ? SublimeEditorSession() : nil
         }) {
        self.capture = capture; self.editorFactory = editorFactory
    }

    func begin(context: LaunchAppContext?, enabled: Bool) {
        reset()
        guard enabled else { return }
        hasSession = true
        editor = editorFactory(context)
        if editor != nil { return }
        target = capture(context)
        span = target?.initialSpan
    }

    func prepare() async {
        guard let editor else { return }
        let current = generation
        let ready = (try? await editor.prepare()) != nil
        if generation == current { editorReady = ready }
    }

    func finish(_ text: String, injector: any TextInjecting, configuration: InjectionConfig) async throws -> InjectionOutcome? {
        guard hasSession else { return nil }
        let current = generation
        if let editor {
            if editorReady {
                let applied = try await editor.commit(text)
                try Task.checkCancellation()
                guard generation == current else { throw CancellationError() }
                if applied { reset(); return .pasted }
            }
        } else if let target, let span {
            if let pinned = target.nativePasteTarget {
                let outcome = try injector.injectPinned(text: text, span: span, target: pinned, configuration: configuration)
                reset(); return outcome
            }
            guard let value = target.value, let final = span.replacing(with: text, current: value) else {
                return try fallBackToClipboard(text, injector: injector, generation: current)
            }
            if final == value { reset(); return .pasted }
            switch target.write(final, caret: span.selection.location + text.utf16.count) {
            case .rejected: break
            case .applied(let observed):
                guard observed == final else { throw EditorDeliveryError.outputUnknown }
                reset(); return .pasted
            }
        }
        return try fallBackToClipboard(text, injector: injector, generation: current)
    }

    func suspend() { editor?.cancelPending() }
    func reset() {
        generation += 1
        editor?.close()
        target = nil; span = nil; editor = nil; editorReady = false; hasSession = false
    }

    private func fallBackToClipboard(
        _ text: String,
        injector: any TextInjecting,
        generation: Int
    ) throws -> InjectionOutcome? {
        try Task.checkCancellation()
        guard self.generation == generation else { throw CancellationError() }
        let result = try injector.copyToClipboard(text: text)
        reset()
        if case .copiedToClipboard = result { return .copiedToClipboard(reason: .originalTargetUnavailable) }
        return result
    }
}

@MainActor
final class InputWindowAnchor {
    let window: AXUIElement
    let pid: pid_t
    init(window: AXUIElement, pid: pid_t) { self.window = window; self.pid = pid }
    static func capture(_ context: LaunchAppContext?) -> InputWindowAnchor? {
        guard let context, AXIsProcessTrusted(),
              let window = axElement(AXUIElementCreateApplication(context.processIdentifier), kAXFocusedWindowAttribute) else { return nil }
        return InputWindowAnchor(window: window, pid: context.processIdentifier)
    }
    var visible: Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              (axAttribute(window, kAXMinimizedAttribute) as? Bool) != true,
              let focused = axElement(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute) else { return false }
        return CFEqual(focused, window)
    }
}

@MainActor
final class AXLiveTextTarget: LiveTextTarget, PinnedPasteTarget {
    let element: AXUIElement
    let window: InputWindowAnchor?
    let selected: NSRange?
    let processIdentifier: pid_t
    init(_ element: AXUIElement, window: InputWindowAnchor?, pid: pid_t) {
        self.element = element; self.window = window; self.processIdentifier = pid
        if let raw = axAttribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() {
            var r = CFRange()
            selected = AXValueGetValue(raw as! AXValue, .cfRange, &r) ? NSRange(location: r.location, length: r.length) : nil
        } else { selected = nil }
    }
    static func capture(_ context: LaunchAppContext?) -> AXLiveTextTarget? {
        guard let context, AXIsProcessTrusted(),
              let element = axElement(AXUIElementCreateApplication(context.processIdentifier), kAXFocusedUIElementAttribute)
        else { return nil }
        let capabilities = AXTextInputCapabilities(
            role: axAttribute(element, kAXRoleAttribute) as? String,
            enabled: (axAttribute(element, kAXEnabledAttribute) as? Bool) ?? true,
            secure: (axAttribute(element, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole as String,
            isEditable: axAttribute(element, "AXIsEditable") as? Bool,
            valueIsSettable: axAttributeIsSettable(element, kAXValueAttribute),
            selectionIsSettable: axAttributeIsSettable(element, kAXSelectedTextRangeAttribute)
        )
        guard capabilities.acceptsTextInsertion else { return nil }
        return AXLiveTextTarget(element, window: InputWindowAnchor.capture(context), pid: context.processIdentifier)
    }
    var value: String? { axAttribute(element, kAXValueAttribute) as? String }
    var selection: NSRange? { selected }
    var initialSpan: LiveTextSpan? {
        AXTextInsertionAnchor.span(
            value: value,
            selection: selected,
            placeholder: placeholderLabel,
            numberOfCharacters: (axAttribute(element, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
        )
    }
    var nativePasteTarget: (any PinnedPasteTarget)? { self }
    var placeholderLabel: String? {
        // AXTitle can be a real controller/document title, so it must never be
        // interpreted as an empty-field placeholder.
        axAttribute(element, kAXPlaceholderValueAttribute) as? String
    }
    func matchesOriginal(_ original: String) -> Bool {
        if let current = value { return current == original }
        guard original.isEmpty else { return false }
        return (axAttribute(element, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue == 0
    }
    private var currentSelection: NSRange? {
        guard let raw = axAttribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
    func requestPasteFocus(selection _: NSRange) {
        guard let window else { return }
        let app = AXUIElementCreateApplication(processIdentifier)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != processIdentifier {
            NSRunningApplication(processIdentifier: processIdentifier)?.activate(options: [])
        }
        if axElement(app, kAXFocusedWindowAttribute).map({ CFEqual($0, window.window) }) != true {
            AXUIElementPerformAction(window.window, kAXRaiseAction as CFString)
        }
        // Activating the app may restore its key responder. Never rewrite the
        // focused control or selection: the user may have moved them already.
    }
    func hasPasteFocus(selection: NSRange) -> Bool {
        // Some editable controls do not expose AXSelectedTextRange until after
        // insertion. Element and window identity remain mandatory; the value
        // check in injectPinned separately guards the captured content.
        guard window?.visible == true,
              PasteSelectionGuard.accepts(frozen: selected, current: currentSelection, anchor: selection),
              let focused = axElement(AXUIElementCreateApplication(processIdentifier), kAXFocusedUIElementAttribute),
              (axAttribute(element, kAXEnabledAttribute) as? Bool) != false else { return false }
        return CFEqual(focused, element)
    }
    func canRestorePasteFocus(selection: NSRange) -> Bool {
        guard let window,
              let runningApp = NSRunningApplication(processIdentifier: processIdentifier),
              let focusedWindow = axElement(AXUIElementCreateApplication(processIdentifier), kAXFocusedWindowAttribute),
              let focusedElement = axElement(AXUIElementCreateApplication(processIdentifier), kAXFocusedUIElementAttribute)
        else { return false }
        return PasteFocusRestorePolicy.permits(
            frontmostProcessIdentifier: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            ownerProcessIdentifier: ProcessInfo.processInfo.processIdentifier,
            targetRunning: !runningApp.isTerminated,
            targetHidden: runningApp.isHidden,
            targetMinimized: (axAttribute(window.window, kAXMinimizedAttribute) as? Bool) == true,
            targetWindowIsFocused: CFEqual(focusedWindow, window.window),
            targetControlIsFocused: CFEqual(focusedElement, element),
            selectionUnchanged: PasteSelectionGuard.accepts(
                frozen: selected,
                current: currentSelection,
                anchor: selection
            )
        )
    }
    func write(_ value: String, caret: Int) -> LiveTextWriteResult {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
              settable.boolValue, AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value as CFString) == .success else { return .rejected }
        let observed = self.value
        if observed == value {
            var range = CFRange(location: caret, length: 0)
            if let raw = AXValueCreate(.cfRange, &range) { AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, raw) }
        }
        return .applied(observedValue: observed)
    }
}

@MainActor private func axAttribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}
@MainActor private func axElement(_ element: AXUIElement, _ key: String) -> AXUIElement? {
    guard let value = axAttribute(element, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}
@MainActor private func axAttributeIsSettable(_ element: AXUIElement, _ key: String) -> Bool {
    var settable = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, key as CFString, &settable) == .success && settable.boolValue
}
@MainActor private func axRect(_ element: AXUIElement) -> CGRect? {
    guard let p = axAttribute(element, kAXPositionAttribute), let s = axAttribute(element, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero; var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
    return CGRect(origin: point, size: size)
}
