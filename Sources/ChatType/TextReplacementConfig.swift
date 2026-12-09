import Carbon
import ApplicationServices
import Foundation

struct TextReplacementShortcut: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let `default` = Self(
        keyCode: UInt32(kVK_ANSI_Grave),
        modifiers: UInt32(cmdKey | shiftKey)
    )

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init(_ shortcut: ActivationShortcut) {
        self.init(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
    }

    var isValid: Bool {
        let allowedModifiers = UInt32(cmdKey | shiftKey | optionKey | controlKey)
        let commandModifiers = UInt32(cmdKey | optionKey | controlKey)
        return keyCode < 128
            && keyCode != UInt32(kVK_F20)
            && modifiers & allowedModifiers == modifiers
            && modifiers & commandModifiers != 0
    }

    func conflicts(with activation: ActivationShortcut) -> Bool {
        keyCode == activation.keyCode && modifiers == activation.modifiers
    }

    var display: String {
        let names: [(Int, String)] = [
            (controlKey, "⌃"),
            (optionKey, "⌥"),
            (shiftKey, "⇧"),
            (cmdKey, "⌘"),
        ]
        return names
            .filter { modifiers & UInt32($0.0) != 0 }
            .map(\.1)
            .joined() + keyLabel
    }

    private var keyLabel: String {
        let labels: [Int: String] = [
            kVK_ANSI_Grave: "`",
            kVK_ANSI_Minus: "-",
            kVK_ANSI_Equal: "=",
            kVK_ANSI_LeftBracket: "[",
            kVK_ANSI_RightBracket: "]",
            kVK_ANSI_Backslash: "\\",
            kVK_ANSI_Semicolon: ";",
            kVK_ANSI_Quote: "'",
            kVK_ANSI_Comma: ",",
            kVK_ANSI_Period: ".",
            kVK_ANSI_Slash: "/",
            kVK_Space: "Space",
            kVK_Return: "Return",
            kVK_Tab: "Tab",
            kVK_Delete: "Delete",
            kVK_Escape: "Esc",
            kVK_LeftArrow: "Left",
            kVK_RightArrow: "Right",
            kVK_UpArrow: "Up",
            kVK_DownArrow: "Down",
            kVK_F1: "F1",
            kVK_F2: "F2",
            kVK_F3: "F3",
            kVK_F4: "F4",
            kVK_F5: "F5",
            kVK_F6: "F6",
            kVK_F7: "F7",
            kVK_F8: "F8",
            kVK_F9: "F9",
            kVK_F10: "F10",
            kVK_F11: "F11",
            kVK_F12: "F12",
            kVK_F13: "F13",
            kVK_F14: "F14",
            kVK_F15: "F15",
            kVK_F16: "F16",
            kVK_F17: "F17",
            kVK_F18: "F18",
            kVK_F19: "F19",
            kVK_F20: "F20",
        ]
        return labels[Int(keyCode)]
            ?? ActivationShortcut(keyCode: keyCode).title
                .split(separator: " + ")
                .last
                .map(String.init)
            ?? "Key \(keyCode)"
    }
}

struct TextReplacementConfig: Codable, Equatable, Sendable {
    var isEnabled = true
    var shortcut = TextReplacementShortcut.default

    init() {}

    init(isEnabled: Bool, shortcut: TextReplacementShortcut) {
        self.isEnabled = isEnabled
        self.shortcut = shortcut
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let decoded = try container.decodeIfPresent(TextReplacementShortcut.self, forKey: .shortcut)
        shortcut = decoded?.isValid == true ? decoded! : .default
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case shortcut
    }

    func resolvingActivationConflict(with activation: ActivationShortcut) -> Self {
        guard isEnabled, shortcut.conflicts(with: activation) else { return self }
        var resolved = self
        resolved.isEnabled = false
        return resolved
    }

    static func migratedLegacySettings() -> Self? {
        for suiteName in ["me.longbiaochen.dock-switch", "io.github.felixlark.dock-switch"] {
            guard let defaults = UserDefaults(suiteName: suiteName) else { continue }
            if let migrated = migratedLegacySettings(defaults: defaults) {
                return migrated
            }
        }
        return nil
    }

    static func migratedLegacySettings(defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: "customPhraseShortcut"),
              let legacy = try? JSONDecoder().decode(LegacyShortcut.self, from: data)
        else { return nil }
        let shortcut = TextReplacementShortcut(
            keyCode: legacy.keyCode,
            modifiers: legacy.modifiers
        )
        let enabled = defaults.object(forKey: "customPhraseEnabled") as? Bool ?? true
        return Self(isEnabled: enabled, shortcut: shortcut.isValid ? shortcut : .default)
    }

    private struct LegacyShortcut: Decodable {
        let keyCode: UInt32
        let modifiers: UInt32
    }
}

enum TextReplacementInputPolicy {
    static func normalizedShortcut(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: {
                  $0.value == 0 || CharacterSet.whitespacesAndNewlines.contains($0)
              })
        else { return nil }
        return trimmed
    }

    static func isWubiTextRejection(_ output: String) -> Bool {
        output.contains("请选择一个连续中文词组")
            || output.contains("五笔 86 码表中没有这些字")
    }

    static func componentNeedsAnyTextUpgrade(_ output: String) -> Bool {
        output.contains("unrecognized arguments: --any-text")
    }
}

enum TextReplacementSelectionPolicy {
    static func mayRead(subroleStatus: AXError, subrole: String?) -> Bool {
        switch subroleStatus {
        case .attributeUnsupported, .noValue:
            return true
        case .success:
            return subrole != nil && subrole != kAXSecureTextFieldSubrole as String
        default:
            return false
        }
    }
}

enum TextReplacementCheck: String, Sendable {
    case new = "NEW"
    case known = "KNOWN"
    case collision = "COLLISION"
}

enum TextReplacementAppendResult: String, Sendable {
    case added = "ADDED_SQL_ONLY"
    case known = "KNOWN"
}

protocol TextReplacementPhraseComponent: Sendable {
    var isAvailable: Bool { get }
    func wubiCode(for phrase: String) throws -> String?
    func check(phrase: String, code: String, anyText: Bool) throws -> TextReplacementCheck
    func append(
        phrase: String,
        code: String,
        anyText: Bool,
        allowCollision: Bool
    ) throws -> TextReplacementAppendResult
}

struct LocalTextReplacementPhraseComponent: TextReplacementPhraseComponent {
    static let requiredFiles = [
        "encode.py",
        "wubi86.dict.yaml",
        "known-phrases.json",
        "db-candidate/append_phrase.py",
        "db-candidate/schema.json",
    ]

    let root: URL

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/wubi-phrase", isDirectory: true)) {
        self.root = root
    }

    var isAvailable: Bool {
        Self.requiredFiles.allSatisfy {
            FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
        }
    }

    func wubiCode(for phrase: String) throws -> String? {
        let result = try execute("encode.py", arguments: ["encode", phrase])
        guard result.status != 0 else {
            let code = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else {
                throw TextReplacementComponentError("五笔编码结果为空，未写入。")
            }
            return code
        }
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if TextReplacementInputPolicy.isWubiTextRejection(output) { return nil }
        throw TextReplacementComponentError(output.isEmpty ? "无法计算五笔码" : output)
    }

    func check(phrase: String, code: String, anyText: Bool) throws -> TextReplacementCheck {
        var arguments: [String] = []
        if anyText { arguments.append("--any-text") }
        arguments.append(contentsOf: ["--", phrase, code])
        let output = try run("db-candidate/append_phrase.py", arguments: arguments)
        guard let value = Self.jsonObject(from: output),
              let rawStatus = value["status"] as? String,
              let status = TextReplacementCheck(rawValue: rawStatus)
        else {
            throw TextReplacementComponentError("词库检查结果无法识别，未写入。")
        }
        return status
    }

    func append(
        phrase: String,
        code: String,
        anyText: Bool,
        allowCollision: Bool
    ) throws -> TextReplacementAppendResult {
        var arguments = ["--apply"]
        if anyText { arguments.append("--any-text") }
        if allowCollision { arguments.append("--allow-collision") }
        arguments.append(contentsOf: ["--", phrase, code])
        let output = try run("db-candidate/append_phrase.py", arguments: arguments)
        guard let value = Self.jsonObject(from: output),
              let rawStatus = value["status"] as? String,
              let result = TextReplacementAppendResult(rawValue: rawStatus)
        else {
            throw TextReplacementComponentError("入库结果未知，请勿重复添加，先核查词库。")
        }
        return result
    }

    static func jsonObject(from output: String) -> [String: Any]? {
        guard let data = output.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func run(_ script: String, arguments: [String]) throws -> String {
        let result = try execute(script, arguments: arguments)
        guard result.status == 0 else {
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if TextReplacementInputPolicy.componentNeedsAnyTextUpgrade(output) {
                throw TextReplacementComponentError(
                    "本机短语组件不支持任意文本，请更新 append_phrase.py 的 --any-text 支持。"
                )
            }
            throw TextReplacementComponentError(output)
        }
        return result.output
    }

    private func execute(
        _ script: String,
        arguments: [String]
    ) throws -> (status: Int32, output: String) {
        let url = root.appendingPathComponent(script)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TextReplacementComponentError("本机短语组件未安装，快捷键未启用。")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [url.path] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(
            data: pipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}

struct TextReplacementComponentError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
