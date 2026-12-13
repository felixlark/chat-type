import Foundation
import Testing
@testable import ChatType

@Test
func defaultConfigUsesDoubaoWithAccountRouteRetained() throws {
    let config = AppConfig()
    #expect(config.transcription.hotkeyKeyCode == 96)
    #expect(config.transcription.provider == .doubaoIME)
    #expect(config.transcription.openAITranscriptionURL == "https://api.openai.com/v1/audio/transcriptions")
    #expect(config.transcription.openAIModel == "gpt-4o-mini-transcribe")
    #expect(config.transcription.openAIAuthTokenEnv == "OPENAI_API_KEY")
    #expect(config.transcription.hintTerms.isEmpty)
    #expect(config.transcription.speechCleanupEnabled == true)
    #expect(config.transcription.feedbackSoundsEnabled == true)
    #expect(config.transcription.chatGPTURL == "https://chatgpt.com/backend-api/transcribe")
    #expect(config.injection.preserveClipboard == false)
    #expect(config.textReplacement.isEnabled)
    #expect(config.textReplacement.shortcut == .default)
}

@Test
func configDoesNotEncodeRemovedProviderFallbackMatrix() throws {
    let data = try JSONEncoder().encode(AppConfig())
    let json = String(data: data, encoding: .utf8) ?? ""

    #expect(json.contains("apiFallback") == false)
    #expect(json.contains("dictationProviders") == false)
    #expect(json.contains("polishProviders") == false)
    #expect(json.contains("keychainService") == false)
    #expect(json.contains("deepseek") == false)
    #expect(json.contains("kimi") == false)
    #expect(json.contains("gemini") == false)
    #expect(json.contains("anthropic") == false)
    #expect(json.contains("apiKey") == false)
    #expect(json.contains("sk-") == false)
}

@Test
func legacyProviderFallbackMatrixDecodesAndIsDroppedOnEncode() throws {
    let json = """
    {
      "transcription": {
        "apiFallback": {
          "mode": "automaticKeyFallback",
          "dictationProviders": [
            {
              "id": "groq-whisper",
              "title": "Groq Whisper",
              "model": "whisper-large-v3",
              "baseURL": "https://api.groq.com/openai/v1/audio/transcriptions",
              "keychainService": "chattype-groq-api-key",
              "documentationURL": "https://console.groq.com/docs/speech-to-text",
              "isEnabled": true
            }
          ],
          "polishProviders": [
            {
              "id": "deepseek-polish",
              "title": "DeepSeek",
              "model": "deepseek-v4-pro",
              "baseURL": "https://api.deepseek.com",
              "keychainService": "chattype-deepseek-api-key",
              "documentationURL": "https://api-docs.deepseek.com/api/list-models",
              "isEnabled": true
            }
          ]
        }
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)
    let encoded = try JSONEncoder().encode(decoded)
    let encodedJSON = String(data: encoded, encoding: .utf8) ?? ""

    #expect(decoded.transcription.provider == .chatGPTManagedAuth)
    #expect(encodedJSON.contains("apiFallback") == false)
    #expect(encodedJSON.contains("deepseek") == false)
    #expect(encodedJSON.contains("groq") == false)
}

@Test
func defaultConfigEncodesTerminologyDefaults() throws {
    let data = try JSONEncoder().encode(AppConfig())
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let transcription = try #require(object["transcription"] as? [String: Any])
    let terminology = try #require(transcription["terminology"] as? [String: Any])

    #expect(terminology["enabled"] == nil)
    #expect((terminology["entries"] as? [Any])?.isEmpty == true)
    #expect(terminology["importedEntries"] == nil)
    #expect(terminology["lastImportedSource"] == nil)
    #expect(terminology["lastImportedAt"] == nil)
}

@Test
func configRoundTripPreservesHiddenHintTerms() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    var config = AppConfig()
    config.transcription.hotkeyKeyCode = 79 // This Mac's physical F5 is isolated as F18.
    config.transcription.hintTerms = [
        "budget v2.xlsx",
        "ChatType",
        "review",
    ]

    let configURL = directory.appendingPathComponent("config.json")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(config).write(to: configURL)

    let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: configURL))
    #expect(decoded.transcription.hotkeyKeyCode == 79)
    #expect(decoded.transcription.hintTerms == [
        "budget v2.xlsx",
        "ChatType",
        "review",
    ])
}

@Test
func configRoundTripPreservesSpeechCleanupSetting() throws {
    var config = AppConfig()
    config.transcription.speechCleanupEnabled = false

    let data = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

    #expect(decoded.transcription.speechCleanupEnabled == false)
}

@Test
func legacyConfigWithoutSpeechCleanupSettingDefaultsToEnabled() throws {
    let json = """
    {
      "transcription": {
        "hotkeyKeyCode": 96
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)

    #expect(decoded.transcription.speechCleanupEnabled == true)
}

@Test
func configRoundTripPreservesFeedbackSoundSetting() throws {
    var config = AppConfig()
    config.transcription.feedbackSoundsEnabled = false

    let data = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

    #expect(decoded.transcription.feedbackSoundsEnabled == false)
}

@Test
func livePreviewProviderResolvesPerRecognitionRoute() {
    #expect(LivePreviewProvider.automatic.resolvedSource(
        for: .doubaoIME,
        applePreviewAvailable: true,
        openAIEndpoint: "https://api.openai.com/v1/audio/transcriptions"
    ) == .doubaoIME)
    #expect(LivePreviewProvider.automatic.resolvedSource(
        for: .chatGPTManagedAuth,
        applePreviewAvailable: true,
        openAIEndpoint: "https://api.openai.com/v1/audio/transcriptions"
    ) == .appleSpeech)
    #expect(LivePreviewProvider.doubaoIME.resolvedSource(
        for: .chatGPTManagedAuth,
        applePreviewAvailable: false,
        openAIEndpoint: "https://api.openai.com/v1/audio/transcriptions"
    ) == .doubaoIME)
    #expect(LivePreviewProvider.appleSpeech.resolvedSource(
        for: .doubaoIME,
        applePreviewAvailable: true,
        openAIEndpoint: "https://api.openai.com/v1/audio/transcriptions"
    ) == nil)
    #expect(LivePreviewProvider.automatic.resolvedSource(
        for: .openAICompatible,
        applePreviewAvailable: false,
        openAIEndpoint: "https://api.openai.com/v1/audio/transcriptions"
    ) == .openAIRealtime)
    #expect(LivePreviewProvider.automatic.resolvedSource(
        for: .openAICompatible,
        applePreviewAvailable: false,
        openAIEndpoint: "https://compatible.example/v1/audio/transcriptions"
    ) == nil)
    #expect(LivePreviewProvider.openAIRealtime.resolvedSource(
        for: .openAICompatible,
        applePreviewAvailable: true,
        openAIEndpoint: "https://compatible.example/v1/audio/transcriptions"
    ) == .openAIRealtime)
    #expect(LivePreviewProvider.openAIRealtime.resolvedSource(
        for: .chatGPTManagedAuth,
        applePreviewAvailable: true,
        openAIEndpoint: "https://api.openai.com/v1/audio/transcriptions"
    ) == nil)
}

@Test
func doubaoPreviewUsesSixteenKilohertzRecording() {
    #expect(LivePreviewProvider.doubaoIME.recorderSampleRate(
        for: .chatGPTManagedAuth,
        previewEnabled: true,
        configuredSampleRate: 24_000
    ) == 16_000)
    #expect(LivePreviewProvider.doubaoIME.recorderSampleRate(
        for: .chatGPTManagedAuth,
        previewEnabled: false,
        configuredSampleRate: 24_000
    ) == 24_000)
    #expect(LivePreviewProvider.automatic.recorderSampleRate(
        for: .doubaoIME,
        previewEnabled: true,
        configuredSampleRate: 24_000
    ) == 16_000)
    #expect(LivePreviewProvider.appleSpeech.recorderSampleRate(
        for: .chatGPTManagedAuth,
        previewEnabled: true,
        configuredSampleRate: 24_000
    ) == 24_000)
}

@Test
func configRoundTripPreservesLivePreviewProvider() throws {
    var config = AppConfig()
    config.transcription.livePreviewProvider = .doubaoIME

    let data = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

    #expect(decoded.transcription.livePreviewProvider == .doubaoIME)
}

@Test
func legacyConfigWithoutLivePreviewProviderDefaultsToAutomatic() throws {
    let json = """
    {
      "transcription": {
        "hotkeyKeyCode": 96
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)

    #expect(decoded.transcription.livePreviewProvider == .automatic)
}

@Test
func legacyConfigWithoutFeedbackSoundSettingDefaultsToEnabled() throws {
    let json = """
    {
      "transcription": {
        "hotkeyKeyCode": 96
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)

    #expect(decoded.transcription.feedbackSoundsEnabled == true)
}

@Test
func configRoundTripPreservesTerminologyEntries() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    var config = AppConfig()
    config.transcription.terminology.entries = [
        TerminologyEntry(
            canonical: "ChatType",
            aliases: ["Chat Type"]
        ),
        TerminologyEntry(
            canonical: "OpenAI Compatible",
            aliases: ["Open AI Compatible"]
        ),
    ]
    config.transcription.terminology.lastImportedSource = "/Users/test/terms.csv"
    config.transcription.terminology.lastImportedAt = "2026-04-19T10:00:00Z"

    let configURL = directory.appendingPathComponent("config.json")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(config).write(to: configURL)

    let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: configURL))
    #expect(decoded.transcription.terminology.entries.count == 2)
    #expect(decoded.transcription.terminology.entries[0].canonical == "ChatType")
    #expect(decoded.transcription.terminology.entries[0].aliases == ["Chat Type"])
    #expect(decoded.transcription.terminology.lastImportedSource == "/Users/test/terms.csv")
    #expect(decoded.transcription.terminology.lastImportedAt == "2026-04-19T10:00:00Z")
}

@Test
func legacyImportedTerminologyEntriesMigrateIntoUserDictionaryEntries() throws {
    let json = """
    {
      "transcription": {
        "terminology": {
          "enabled": true,
          "importedEntries": [
            {
              "canonical": "TypeWhisper",
              "aliases": ["Type Whisper", "Takwiisper"],
              "caseSensitive": true,
              "source": "typewhisper-import"
            }
          ]
        }
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)
    let migrated = try #require(decoded.transcription.terminology.entries.first)

    #expect(migrated.type == .term)
    #expect(migrated.original == "TypeWhisper")
    #expect(migrated.aliases == ["Type Whisper", "Takwiisper"])
    #expect(migrated.source == "dictionary-import")
}

@Test
func configDecodeRemovesRetiredBulkSourcesAndCleansContactPositions() throws {
    let json = """
    {
      "transcription": {
        "terminology": {
          "entries": [
            {
              "type": "term",
              "original": "发展",
              "aliases": [],
              "source": "THUOCL: https://example.com/THUOCL_caijing.txt",
              "usageCount": 0,
              "createdAt": "2026-08-27T00:00:00Z"
            },
            {
              "type": "term",
              "original": "周明轩 云城示例组织部 部长",
              "aliases": [],
              "source": "smart-shadow-weixin-remark",
              "usageCount": 0,
              "createdAt": "2026-08-27T00:00:00Z"
            },
            {
              "type": "term",
              "original": "ChatType",
              "aliases": [],
              "source": "user",
              "usageCount": 0,
              "createdAt": "2026-08-27T00:00:00Z"
            }
          ]
        }
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)

    #expect(decoded.transcription.terminology.entries.map(\.original) == [
        "周明轩",
        "云城示例组织部",
        "ChatType",
    ])
}

@Test
func legacyTypeWhisperTerminologyMetadataIsNormalized() throws {
    let json = """
    {
      "transcription": {
        "terminology": {
          "enabled": true,
          "lastImportedSource": "/Users/test/Library/Application Support/TypeWhisper/dictionary.store",
          "lastImportedAt": "2026-04-19T10:00:00Z",
          "entries": [
            {
              "type": "term",
              "original": "ChatType",
              "aliases": [],
              "isEnabled": true,
              "source": "typewhisper-import",
              "usageCount": 0,
              "createdAt": "2026-04-19T10:00:00Z"
            }
          ]
        }
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)
    let migrated = try #require(decoded.transcription.terminology.entries.first)

    #expect(decoded.transcription.terminology.lastImportedSource == nil)
    #expect(decoded.transcription.terminology.lastImportedAt == "2026-04-19T10:00:00Z")
    #expect(migrated.source == "dictionary-import")
}

@Test
func configRoundTripPreservesUserDictionaryEntryFields() throws {
    var config = AppConfig()
    config.transcription.terminology.entries = [
        TerminologyEntry(
            type: .correction,
            original: "opencloud",
            replacement: "OpenClaw",
            aliases: [],
            source: "user",
            usageCount: 3,
            createdAt: "2026-05-07T10:00:00Z"
        ),
        TerminologyEntry(
            type: .term,
            original: "TypeWhisper",
            replacement: nil,
            aliases: [],
            source: "user",
            usageCount: 4,
            createdAt: "2026-05-07T10:01:00Z"
        ),
    ]

    let data = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let transcription = try #require(object["transcription"] as? [String: Any])
    let terminology = try #require(transcription["terminology"] as? [String: Any])
    let entries = try #require(terminology["entries"] as? [[String: Any]])

    #expect(decoded.transcription.terminology.entries == config.transcription.terminology.entries)
    #expect(entries.allSatisfy { $0["caseSensitive"] == nil })
    #expect(entries.allSatisfy { $0["isEnabled"] == nil })
    #expect(entries.allSatisfy { ($0["type"] as? String) != "suggestion" })
}

@Test
func legacySuggestionDictionaryEntryDecodesAsTerm() throws {
    let json = """
    {
      "type": "suggestion",
      "original": "TypeWhisper",
      "replacement": null,
      "aliases": [],
      "isEnabled": false,
      "source": "auto-suggestion",
      "usageCount": 4,
      "createdAt": "2026-05-07T10:01:00Z"
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(TerminologyEntry.self, from: json)
    let encoded = try JSONEncoder().encode(decoded)
    let encodedJSON = String(data: encoded, encoding: .utf8) ?? ""

    #expect(decoded.type == .term)
    #expect(decoded.original == "TypeWhisper")
    #expect(decoded.source == "legacy-import")
    #expect(encodedJSON.contains("suggestion") == false)
    #expect(encodedJSON.contains("isEnabled") == false)
}

@Test
func legacyCaseSensitiveDictionaryEntryDecodesButIsIgnored() throws {
    let json = """
    {
      "type": "correction",
      "original": "opencloud",
      "replacement": "OpenClaw",
      "aliases": [],
      "caseSensitive": true,
      "isEnabled": true,
      "source": "user",
      "usageCount": 0,
      "createdAt": "2026-05-07T10:00:00Z"
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(TerminologyEntry.self, from: json)

    #expect(decoded.original == "opencloud")
    #expect(decoded.replacement == "OpenClaw")
}

@Test
func legacyCleanupConfigStillDecodesWithoutCrash() throws {
    let json = """
    {
      "cleanup": {
        "enabled": true,
        "endpoint": "https://example.com/v1/chat/completions",
        "model": "legacy-cleanup-model",
        "systemPrompt": "Legacy prompt",
        "authTokenEnv": "LEGACY_KEY",
        "authHeaderPrefix": "Bearer"
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)
    #expect(decoded.transcription.provider == .chatGPTManagedAuth)
    #expect(decoded.transcription.hintTerms.isEmpty)
    #expect(decoded.injection.preserveClipboard == false)
}

@Test
func legacyConfigWithoutTerminologyReencodesWithTerminologyDefaults() throws {
    let json = """
    {
      "transcription": {
        "hintTerms": ["ChatType"]
      }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(AppConfig.self, from: json)
    let reencoded = try JSONEncoder().encode(decoded)
    let object = try #require(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
    let transcription = try #require(object["transcription"] as? [String: Any])
    let terminology = try #require(transcription["terminology"] as? [String: Any])

    #expect(terminology["enabled"] == nil)
    #expect(terminology["importedEntries"] == nil)
}

@Test
func configStoreUsesOnlyChatTypeApplicationSupportPath() {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = ConfigStore(
        fileManager: FileManager.default,
        homeDirectoryURL: root
    )

    #expect(store.directoryURL.path == root.appendingPathComponent("Library/Application Support/ChatType", isDirectory: true).path)
}

@Test
func configStoreDoesNotImportPreChatTypeLegacyConfig() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

    let firstLegacyComponent = ["Voice", "Dex"].joined()
    let legacyDirectory = root.appendingPathComponent("Library/Application Support/\(firstLegacyComponent)", isDirectory: true)
    try fileManager.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
    let legacyConfigURL = legacyDirectory.appendingPathComponent("config.json")
    try Data("""
    {
      "transcription": {
        "hintTerms": ["legacy-term"]
      }
    }
    """.utf8).write(to: legacyConfigURL)

    let store = ConfigStore(
        fileManager: fileManager,
        homeDirectoryURL: root
    )
    let loaded = try store.load()

    #expect(loaded.transcription.hintTerms.isEmpty)
    #expect(fileManager.fileExists(atPath: store.configURL.path))
    let storedData = try Data(contentsOf: store.configURL)
    let stored = try JSONDecoder().decode(AppConfig.self, from: storedData)
    #expect(stored.transcription.hintTerms.isEmpty)
}

@Test
func removedBrowserSettingsDoNotPreventLegacyConfigRoundTrip() throws {
    let old = Data(#"{"auth":{"preferredLoginSurface":"embedded","allowEmbeddedFallback":true,"persistCapturedSession":false},"transcription":{"provider":"doubaoIME","hotkeyKeyCode":79},"injection":{"preserveClipboard":true}}"#.utf8)
    let decoded = try JSONDecoder().decode(AppConfig.self, from: old)
    #expect(decoded.transcription.provider == .doubaoIME)
    #expect(decoded.transcription.hotkeyKeyCode == 79)
    #expect(decoded.injection.preserveClipboard)
    let saved = try JSONEncoder().encode(decoded)
    #expect(try JSONDecoder().decode(AppConfig.self, from: saved) == decoded)
    let object = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
    #expect(object["auth"] == nil)
}
