import Foundation
import Testing
@testable import ChatType

final class TestOpenAIAPIKeyStore: OpenAIAPIKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    private(set) var saveCount = 0

    init(_ value: String? = nil) {
        self.value = value
    }

    func contains() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value?.isEmpty == false
    }

    func load() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func save(_ key: String) throws {
        lock.lock()
        value = key
        saveCount += 1
        lock.unlock()
    }
}

@Test
func legacyOpenAIKeyMovesFromConfigFieldToAppOwnedStore() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    let secret = "sk-proj-synthetic-test-key-1234567890"
    let configURL = root
        .appendingPathComponent("Library/Application Support/ChatType", isDirectory: true)
        .appendingPathComponent("config.json")
    try FileManager.default.createDirectory(
        at: configURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let legacy = """
    {
      "transcription": {
        "provider": "openAICompatible",
        "openAITranscriptionURL": "https://api.openai.com/v1/audio/transcriptions",
        "openAIModel": "gpt-4o-mini-transcribe",
        "openAIAuthTokenEnv": "\(secret)"
      }
    }
    """
    try Data(legacy.utf8).write(to: configURL)

    let store = TestOpenAIAPIKeyStore()
    let configStore = ConfigStore(
        homeDirectoryURL: root,
        migrateLegacyOpenAIKey: { config in
            try LegacyOpenAIAPIKeyMigration.migrate(config: &config, keyStore: store)
        }
    )
    let loaded = try configStore.load()
    let persisted = try String(contentsOf: configStore.configURL, encoding: .utf8)

    #expect(loaded.transcription.provider == .openAICompatible)
    #expect(loaded.transcription.openAIAuthTokenEnv == "OPENAI_API_KEY")
    #expect(try store.load() == secret)
    #expect(store.saveCount == 1)
    #expect(!persisted.contains(secret))
    #expect(persisted.contains("OPENAI_API_KEY"))
}

@Test
func openAICompatibleCredentialsPreferKeychainAndFallBackToEnvironment() throws {
    var config = TranscriptionConfig()
    config.openAIAuthTokenEnv = "CHATTYPE_TEST_OPENAI_KEY"

    let stored = OpenAICompatibleCredentials(
        keyStore: TestOpenAIAPIKeyStore("keychain-key"),
        environment: ["CHATTYPE_TEST_OPENAI_KEY": "environment-key"]
    )
    #expect(try stored.load(config: config) == "keychain-key")
    #expect(stored.isAvailable(config: config))

    let environmentOnly = OpenAICompatibleCredentials(
        keyStore: TestOpenAIAPIKeyStore(),
        environment: ["CHATTYPE_TEST_OPENAI_KEY": "environment-key"]
    )
    #expect(try environmentOnly.load(config: config) == "environment-key")
    #expect(environmentOnly.isAvailable(config: config))

    let missing = OpenAICompatibleCredentials(
        keyStore: TestOpenAIAPIKeyStore(),
        environment: [:]
    )
    #expect(try missing.load(config: config) == nil)
    #expect(!missing.isAvailable(config: config))
}

@Test
func legacyKeyDetectionDoesNotMistakeEnvironmentNamesForSecrets() {
    #expect(!LegacyOpenAIAPIKeyMigration.looksLikeSecret("OPENAI_API_KEY"))
    #expect(!LegacyOpenAIAPIKeyMigration.looksLikeSecret("CHATTYPE_OPENAI_API_KEY"))
    #expect(LegacyOpenAIAPIKeyMigration.looksLikeSecret("sk-proj-synthetic-test-key-1234567890"))
    #expect(LegacyOpenAIAPIKeyMigration.looksLikeSecret("header.payload.signature"))
}

@Test
func historyPresentationRedactsLegacyAPIKeys() {
    let text = "Set environment variable sk-proj-synthetic-test-key-1234567890 before recording."
    let redacted = SensitiveTextRedactor.redact(text)
    #expect(redacted?.contains("synthetic-test-key") == false)
    #expect(redacted?.contains("已隐藏") == true)
    let status = HistoryStatusPresentation.make(outcome: "error", error: text)
    #expect(status.detail?.contains("synthetic-test-key") == false)
    #expect(status.detail?.contains("已隐藏") == true)
}

@Test
func legacyMigrationLeavesOrdinaryEnvironmentNamesAlone() throws {
    var config = TranscriptionConfig()
    config.openAIAuthTokenEnv = "CHATTYPE_OPENAI_API_KEY"
    let store = TestOpenAIAPIKeyStore()

    let migrated = try LegacyOpenAIAPIKeyMigration.migrate(config: &config, keyStore: store)

    #expect(!migrated)
    #expect(config.openAIAuthTokenEnv == "CHATTYPE_OPENAI_API_KEY")
    #expect(store.saveCount == 0)
}

@Test
func openAIKeyUsesDerivedOwnService() {
    let identity = try? AppIdentity(info: [:])
    #expect(identity?.openAIAPIKeyService == AppIdentity.defaultBundleID + ".chatgpt-session.openai")
}
