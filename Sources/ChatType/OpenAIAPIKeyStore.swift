import Foundation
import Security

protocol OpenAIAPIKeyStoring: Sendable {
    func load() throws -> String?
    func save(_ key: String) throws
    func contains() -> Bool
}

struct KeychainOpenAIAPIKeyStore: OpenAIAPIKeyStoring {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: AppIdentity.current.openAIAPIKeyService,
         kSecAttrAccount as String: "default"]
    }

    func contains() -> Bool {
        SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func load() throws -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else {
            throw OpenAIAPIKeyStoreError.status(status)
        }
        return key
    }

    func save(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIAPIKeyStoreError.emptyKey }

        let values = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw OpenAIAPIKeyStoreError.status(status) }
    }
}

private enum OpenAIAPIKeyStoreError: LocalizedError {
    case emptyKey
    case status(OSStatus)

    var errorDescription: String? {
        switch self {
        case .emptyKey:
            return "请先填写 OpenAI API Key。"
        case .status(let code):
            return "OpenAI Keychain 操作失败（\(code)）。"
        }
    }
}

struct OpenAICompatibleCredentials: Sendable {
    let keyStore: any OpenAIAPIKeyStoring
    let environment: [String: String]

    init(
        keyStore: any OpenAIAPIKeyStoring = KeychainOpenAIAPIKeyStore(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.keyStore = keyStore
        self.environment = environment
    }

    func load(config: TranscriptionConfig) throws -> String? {
        if let stored = normalized(try keyStore.load()) {
            return stored
        }
        return normalized(environment[Self.environmentName(for: config)])
    }

    func isAvailable(config: TranscriptionConfig) -> Bool {
        if keyStore.contains() {
            return true
        }
        return normalized(environment[Self.environmentName(for: config)]) != nil
    }

    private func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func environmentName(for config: TranscriptionConfig) -> String {
        let trimmed = config.openAIAuthTokenEnv.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "OPENAI_API_KEY" : trimmed
    }
}

enum LegacyOpenAIAPIKeyMigration {
    static func looksLikeSecret(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("sk-") { return true }
        if trimmed.contains("-") || trimmed.contains(".") { return true }
        if trimmed.count > 96 { return true }
        return trimmed.range(
            of: #"^[A-Za-z_][A-Za-z0-9_]*$"#,
            options: .regularExpression
        ) == nil
    }

    @discardableResult
    static func migrate(
        config: inout TranscriptionConfig,
        keyStore: any OpenAIAPIKeyStoring
    ) throws -> Bool {
        let candidate = config.openAIAuthTokenEnv.trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeSecret(candidate) else { return false }
        try keyStore.save(candidate)
        config.openAIAuthTokenEnv = "OPENAI_API_KEY"
        return true
    }
}

enum SensitiveTextRedactor {
    private static let openAIKeyExpression = try! NSRegularExpression(
        pattern: #"\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{20,}\b"#
    )

    static func redact(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return openAIKeyExpression.stringByReplacingMatches(
            in: text,
            range: range,
            withTemplate: "sk-…［已隐藏］"
        )
    }
}
