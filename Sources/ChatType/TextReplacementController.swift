import AppKit
import ApplicationServices
import Carbon
import OSLog

@MainActor
final class TextReplacementShortcutRegistration {
    typealias Register = (TextReplacementShortcut) throws -> AnyObject

    private let register: Register
    private var handle: AnyObject?
    private var activeShortcut: TextReplacementShortcut?

    init(register: @escaping Register) {
        self.register = register
    }

    func replace(
        with config: TextReplacementConfig,
        persist: () throws -> Void
    ) throws {
        let replacement: AnyObject?
        if config.isEnabled {
            replacement = config.shortcut == activeShortcut && handle != nil
                ? handle
                : try register(config.shortcut)
        } else {
            replacement = nil
        }
        try persist()
        handle = replacement
        activeShortcut = config.isEnabled ? config.shortcut : nil
    }

    func suspend() {
        handle = nil
    }

    func resume() throws {
        guard handle == nil, let activeShortcut else { return }
        handle = try register(activeShortcut)
    }
}

@MainActor
final class TextReplacementQuickAddController: ObservableObject {
    @Published private(set) var statusMessage = "正在检查快速添加快捷键…"
    @Published private(set) var statusIsError = false
    @Published private(set) var componentAvailable = false
    @Published private(set) var activeConfig = TextReplacementConfig()

    private let component: any TextReplacementPhraseComponent
    private let tipPresenter: TextReplacementTipPresenter
    private let logger = Logger(
        subsystem: AppIdentity.loggingSubsystem,
        category: "TextReplacement"
    )
    private lazy var registration = TextReplacementShortcutRegistration { [weak self] shortcut in
        try HotkeyMonitor(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
            Task { @MainActor in self?.addSelection() }
        }
    }
    private var busy = false

    init(
        component: any TextReplacementPhraseComponent = LocalTextReplacementPhraseComponent(),
        tipPresenter: TextReplacementTipPresenter = TextReplacementTipPresenter()
    ) {
        self.component = component
        self.tipPresenter = tipPresenter
        componentAvailable = component.isAvailable
    }

    func apply(_ config: TextReplacementConfig) {
        activeConfig = config
        do {
            try replace(with: config, persist: {})
        } catch {
            record(error: error)
        }
    }

    func replace(
        with config: TextReplacementConfig,
        persist: () throws -> Void
    ) throws {
        componentAvailable = component.isAvailable
        let effective = TextReplacementConfig(
            isEnabled: config.isEnabled && componentAvailable,
            shortcut: config.shortcut
        )
        try registration.replace(with: effective, persist: persist)
        activeConfig = config
        if !config.isEnabled {
            setStatus("快速添加已停用", error: false)
        } else if !componentAvailable {
            setStatus("本机短语组件未就绪，快捷键未启用", error: true)
        } else {
            setStatus("已启用：\(config.shortcut.display)", error: false)
        }
        logger.info(
            "Text replacement shortcut updated; enabled=\(config.isEnabled, privacy: .public), component=\(self.componentAvailable, privacy: .public)"
        )
    }

    func refresh() {
        apply(activeConfig)
    }

    func suspend() {
        registration.suspend()
    }

    func resume() {
        do {
            try registration.resume()
        } catch {
            record(error: error)
        }
    }

    func addSelection() {
        guard !busy else { return }
        componentAvailable = component.isAvailable
        guard componentAvailable else {
            finish("未添加：本机短语组件未就绪", error: true)
            return
        }
        guard AXIsProcessTrusted() else {
            finish(
                "未添加：请在系统设置 → 隐私与安全性 → 辅助功能中允许 ChatType",
                error: true
            )
            return
        }
        guard let selection = Self.focusedSelection() else {
            finish(
                "未添加：请先选中一段文本；当前应用需支持读取选中文本",
                error: true
            )
            return
        }

        busy = true
        let screen = Self.activeScreen()
        let originalInput = TextReplacementInputSource.currentID()
        let originalApplication = NSWorkspace.shared.frontmostApplication
        Task {
            await add(
                selection,
                screen: screen,
                originalInput: originalInput,
                originalApplication: originalApplication
            )
        }
    }

    var isComponentAvailable: Bool { componentAvailable }

    private func add(
        _ selection: TextReplacementSelection,
        screen: NSScreen?,
        originalInput: String?,
        originalApplication: NSRunningApplication?
    ) async {
        do {
            let code: String
            let anyText: Bool
            if let automatic = try await wubiCode(for: selection.phrase) {
                code = automatic
                anyText = false
            } else {
                guard let manual = promptForShortcut(for: selection.phrase) else {
                    restore(originalApplication)
                    finish("未添加：已取消", error: false, screen: screen)
                    return
                }
                code = manual
                anyText = true
            }

            let checked = try await check(
                phrase: selection.phrase,
                code: code,
                anyText: anyText
            )
            switch checked {
            case .known:
                if anyText { restore(originalApplication) }
                finish(
                    "已有：\(selection.phrase) → \(code)",
                    error: false,
                    screen: screen
                )
                return
            case .collision:
                guard confirmCollision(code: code, phrase: selection.phrase) else {
                    restore(originalApplication)
                    finish("未添加：已取消", error: false, screen: screen)
                    return
                }
            case .new:
                break
            }

            let result = try await append(
                phrase: selection.phrase,
                code: code,
                anyText: anyText,
                allowCollision: checked == .collision
            )
            if anyText || checked == .collision {
                restore(originalApplication)
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard result == .added else {
                finish(
                    "已有：\(selection.phrase) → \(code)",
                    error: false,
                    screen: screen
                )
                return
            }
            let hint = await refreshInputSource(
                original: originalInput,
                sourcePID: selection.sourcePID
            )
            finish(
                "已入库：\(selection.phrase) → \(code)\n\(hint)",
                error: false,
                screen: screen
            )
        } catch {
            restore(originalApplication)
            finish(
                "未添加：\(error.localizedDescription)",
                error: true,
                screen: screen
            )
        }
    }

    private func wubiCode(for phrase: String) async throws -> String? {
        let component = component
        return try await Task.detached(priority: .userInitiated) {
            try component.wubiCode(for: phrase)
        }.value
    }

    private func check(
        phrase: String,
        code: String,
        anyText: Bool
    ) async throws -> TextReplacementCheck {
        let component = component
        return try await Task.detached(priority: .userInitiated) {
            try component.check(phrase: phrase, code: code, anyText: anyText)
        }.value
    }

    private func append(
        phrase: String,
        code: String,
        anyText: Bool,
        allowCollision: Bool
    ) async throws -> TextReplacementAppendResult {
        let component = component
        return try await Task.detached(priority: .userInitiated) {
            try component.append(
                phrase: phrase,
                code: code,
                anyText: anyText,
                allowCollision: allowCollision
            )
        }.value
    }

    private func promptForShortcut(for phrase: String, error message: String? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = "输入快捷码"
        let shown = phrase.count > 240 ? String(phrase.prefix(240)) + "…" : phrase
        alert.informativeText = "将添加到 macOS 文本替换：\n“\(shown)”\n\n快捷码不能包含空格或换行。"
            + (message.map { "\n\n\($0)" } ?? "")
        alert.addButton(withTitle: "加入短语")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "例如 ippl"
        field.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        field.isEditable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        guard let code = TextReplacementInputPolicy.normalizedShortcut(field.stringValue) else {
            return promptForShortcut(
                for: phrase,
                error: "快捷码不能为空，也不能包含空格或换行。"
            )
        }
        return code
    }

    private func confirmCollision(code: String, phrase: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "快捷码 \(code) 已有其他短语"
        alert.informativeText = "是否追加“\(phrase)”？已有短语将保留。"
        alert.addButton(withTitle: "追加")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func refreshInputSource(original: String?, sourcePID: pid_t) async -> String {
        await withCheckedContinuation { continuation in
            TextReplacementInputSource.refresh(original: original, sourcePID: sourcePID) {
                continuation.resume(returning: $0)
            }
        }
    }

    private func restore(_ application: NSRunningApplication?) {
        application?.activate(options: [.activateIgnoringOtherApps])
    }

    private func finish(
        _ message: String,
        error: Bool,
        screen: NSScreen? = nil
    ) {
        busy = false
        setStatus(message.replacingOccurrences(of: "\n", with: " · "), error: error)
        tipPresenter.show(message, screen: screen)
    }

    private func record(error: Error) {
        busy = false
        setStatus("未启用：\(error.localizedDescription)", error: true)
        logger.error("Text replacement setup failed: \(error.localizedDescription, privacy: .public)")
    }

    private func setStatus(_ message: String, error: Bool) {
        statusMessage = message
        statusIsError = error
    }

    private static func focusedSelection() -> TextReplacementSelection? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system,
            kAXFocusedUIElementAttribute as CFString,
            &focused
        ) == .success,
            let focused,
            CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement

        var subrole: CFTypeRef?
        let subroleStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSubroleAttribute as CFString,
            &subrole
        )
        guard TextReplacementSelectionPolicy.mayRead(
            subroleStatus: subroleStatus,
            subrole: subrole as? String
        ) else { return nil }

        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selected
        ) == .success,
            let phrase = selected as? String,
            !phrase.isEmpty
        else { return nil }

        var sourcePID: pid_t = 0
        AXUIElementGetPid(element, &sourcePID)
        return TextReplacementSelection(
            phrase: phrase,
            sourcePID: sourcePID,
            application: NSWorkspace.shared.frontmostApplication
        )
    }

    private static func activeScreen() -> NSScreen? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return NSScreen.main }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            application,
            kAXFocusedWindowAttribute as CFString,
            &window
        ) == .success,
            let window,
            CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return NSScreen.main }
        let element = window as! AXUIElement
        var position: CFTypeRef?
        var dimensions: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXPositionAttribute as CFString,
            &position
        ) == .success,
            AXUIElementCopyAttributeValue(
                element,
                kAXSizeAttribute as CFString,
                &dimensions
            ) == .success,
            let position,
            let dimensions,
            CFGetTypeID(position) == AXValueGetTypeID(),
            CFGetTypeID(dimensions) == AXValueGetTypeID()
        else { return NSScreen.main }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              let primary = NSScreen.screens.first
        else { return NSScreen.main }
        let frame = CGRect(
            x: point.x,
            y: primary.frame.maxY - point.y - size.height,
            width: size.width,
            height: size.height
        )
        return NSScreen.screens.filter { $0.frame.intersects(frame) }.max {
            let lhs = $0.frame.intersection(frame)
            let rhs = $1.frame.intersection(frame)
            return lhs.width * lhs.height < rhs.width * rhs.height
        } ?? NSScreen.main
    }
}

private struct TextReplacementSelection {
    let phrase: String
    let sourcePID: pid_t
    let application: NSRunningApplication?
}

@MainActor
final class TextReplacementTipPresenter {
    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?

    func show(_ message: String, screen: NSScreen?) {
        dismiss?.cancel()
        panel?.close()

        let lines = message.components(separatedBy: "\n")
        let title = lines.first ?? message
        let detail = lines.dropFirst().joined(separator: " ")
        let failed = title.hasPrefix("未添加")
        let added = title.hasPrefix("已入库")
        let symbol = failed
            ? "exclamationmark.circle.fill"
            : added ? "checkmark.circle.fill" : "info.circle"
        let tint = failed
            ? NSColor.systemOrange
            : added ? NSColor.systemGreen : NSColor.secondaryLabelColor

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = tint
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let titleField = NSTextField(wrappingLabelWithString: title)
        titleField.font = .systemFont(ofSize: 14, weight: .semibold)
        titleField.maximumNumberOfLines = 3
        titleField.preferredMaxLayoutWidth = 296

        let detailField = NSTextField(wrappingLabelWithString: detail)
        detailField.font = .systemFont(ofSize: 12)
        detailField.textColor = .secondaryLabelColor
        detailField.maximumNumberOfLines = 4
        detailField.preferredMaxLayoutWidth = 296
        detailField.isHidden = detail.isEmpty

        let textStack = NSStackView(views: [titleField, detailField])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 5
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSVisualEffectView()
        content.material = .popover
        content.blendingMode = .behindWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 14
        content.layer?.masksToBounds = true
        content.addSubview(icon)
        content.addSubview(textStack)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            icon.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
            textStack.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            textStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            textStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
        let fitting = textStack.fittingSize
        let size = CGSize(width: 360, height: max(72, fitting.height + 28))
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(origin: .zero, size: size)
        let frame = CGRect(
            x: area.midX - size.width / 2,
            y: area.minY + 24,
            width: size.width,
            height: size.height
        )

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = content
        panel.setAccessibilityLabel(message)
        panel.orderFrontRegardless()
        self.panel = panel

        let dismiss = DispatchWorkItem { [weak self, weak panel] in
            panel?.close()
            if self?.panel === panel { self?.panel = nil }
        }
        self.dismiss = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: dismiss)
    }
}
