import AppKit
import Carbon
import Foundation
import Testing
@testable import ChatType

@Test func textReplacementDefaultsToCommandShiftGrave() {
    let shortcut = TextReplacementShortcut.default
    #expect(shortcut.keyCode == UInt32(kVK_ANSI_Grave))
    #expect(shortcut.modifiers == UInt32(cmdKey | shiftKey))
    #expect(shortcut.display == "⇧⌘`")
    #expect(shortcut.isValid)
}

@Test func textReplacementShortcutRequiresCommandOptionOrControl() {
    #expect(!TextReplacementShortcut(keyCode: 13, modifiers: 0).isValid)
    #expect(!TextReplacementShortcut(keyCode: 13, modifiers: UInt32(shiftKey)).isValid)
    #expect(!TextReplacementShortcut(keyCode: 13, modifiers: UInt32(cmdKey | shiftKey | 0x8000)).isValid)
    #expect(!TextReplacementShortcut(keyCode: UInt32(kVK_F20), modifiers: UInt32(cmdKey)).isValid)
    #expect(TextReplacementShortcut(keyCode: 13, modifiers: UInt32(cmdKey | optionKey)).isValid)
}

@Test func textReplacementConfigRoundTripsAndSanitizesInvalidShortcut() throws {
    let shortcut = TextReplacementShortcut(
        keyCode: 40,
        modifiers: UInt32(cmdKey | controlKey)
    )
    let config = TextReplacementConfig(isEnabled: false, shortcut: shortcut)
    let decoded = try JSONDecoder().decode(
        TextReplacementConfig.self,
        from: JSONEncoder().encode(config)
    )
    #expect(decoded == config)

    let invalid = Data(#"{"isEnabled":true,"shortcut":{"keyCode":13,"modifiers":0}}"#.utf8)
    let repaired = try JSONDecoder().decode(TextReplacementConfig.self, from: invalid)
    #expect(repaired.shortcut == .default)
}

@Test func dockSwitchPhraseStateMigratesOnceWithoutChangingSystemChoices() throws {
    let suite = "chattype-text-replacement-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let legacy = TextReplacementShortcut(
        keyCode: UInt32(kVK_ANSI_Grave),
        modifiers: UInt32(cmdKey | optionKey)
    )
    let encoded = try JSONEncoder().encode(
        LegacyShortcutFixture(
            keyCode: legacy.keyCode,
            modifiers: legacy.modifiers,
            keyLabel: "`"
        )
    )
    defaults.set(encoded, forKey: "customPhraseShortcut")
    defaults.set(false, forKey: "customPhraseEnabled")
    defaults.set("unrelated", forKey: "unrelatedSetting")
    defaults.set("phrase body must never migrate", forKey: "customPhraseStatus")

    let migrated = try #require(TextReplacementConfig.migratedLegacySettings(defaults: defaults))
    #expect(migrated == TextReplacementConfig(isEnabled: false, shortcut: legacy))
    #expect(defaults.string(forKey: "unrelatedSetting") == "unrelated")
    #expect(defaults.string(forKey: "customPhraseStatus") == "phrase body must never migrate")
}

@Test func existingConfigGainsMigratedTextReplacementWithoutLosingOtherFields() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("chattype-config-\(UUID().uuidString)", isDirectory: true)
    let directory = root.appendingPathComponent("Library/Application Support/ChatType", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let configURL = directory.appendingPathComponent("config.json")
    let legacyConfig = #"{"transcription":{"provider":"chatGPTManagedAuth"}}"#
    try Data(legacyConfig.utf8).write(to: configURL)

    let migrated = TextReplacementConfig(
        isEnabled: true,
        shortcut: TextReplacementShortcut(
            keyCode: UInt32(kVK_ANSI_Grave),
            modifiers: UInt32(cmdKey | controlKey)
        )
    )
    let store = ConfigStore(
        homeDirectoryURL: root,
        migratedTextReplacement: { migrated }
    )
    let config = try store.load()
    #expect(config.textReplacement == migrated)
    #expect(config.transcription.provider == .chatGPTManagedAuth)

    let saved = try JSONDecoder().decode(
        AppConfig.self,
        from: Data(contentsOf: configURL)
    )
    #expect(saved.textReplacement == migrated)
}

@Test func firstConfigAlsoMigratesLegacyTextReplacement() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("chattype-first-config-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let migrated = TextReplacementConfig(
        isEnabled: false,
        shortcut: TextReplacementShortcut(
            keyCode: UInt32(kVK_ANSI_Grave),
            modifiers: UInt32(cmdKey | controlKey)
        )
    )
    let store = ConfigStore(
        homeDirectoryURL: root,
        migratedTextReplacement: { migrated }
    )

    let config = try store.load()
    #expect(config.textReplacement == migrated)
    let persisted = try JSONDecoder().decode(
        AppConfig.self,
        from: Data(contentsOf: store.configURL)
    )
    #expect(persisted.textReplacement == migrated)
}

@Test func manualTextReplacementShortcutIsOneTokenAndPreservesText() {
    #expect(TextReplacementInputPolicy.normalizedShortcut(" ippl ") == "ippl")
    #expect(TextReplacementInputPolicy.normalizedShortcut("omw") == "omw")
    #expect(TextReplacementInputPolicy.normalizedShortcut("") == nil)
    #expect(TextReplacementInputPolicy.normalizedShortcut("   ") == nil)
    #expect(TextReplacementInputPolicy.normalizedShortcut("two words") == nil)
    #expect(TextReplacementInputPolicy.normalizedShortcut("line\nbreak") == nil)
    #expect(TextReplacementInputPolicy.normalizedShortcut("nul\0byte") == nil)
}

@Test func textReplacementSelectionPolicyFailsClosedForSecureFields() {
    #expect(!TextReplacementSelectionPolicy.mayRead(
        subroleStatus: .cannotComplete,
        subrole: nil
    ))
    #expect(!TextReplacementSelectionPolicy.mayRead(
        subroleStatus: .apiDisabled,
        subrole: nil
    ))
    #expect(!TextReplacementSelectionPolicy.mayRead(
        subroleStatus: .success,
        subrole: nil
    ))
    #expect(!TextReplacementSelectionPolicy.mayRead(
        subroleStatus: .success,
        subrole: kAXSecureTextFieldSubrole as String
    ))
    #expect(TextReplacementSelectionPolicy.mayRead(
        subroleStatus: .success,
        subrole: "AXSearchField"
    ))
    #expect(TextReplacementSelectionPolicy.mayRead(
        subroleStatus: .attributeUnsupported,
        subrole: nil
    ))
}

@Test func localPhraseComponentParsesOnlyKnownComponentResponses() {
    #expect(TextReplacementCheck(rawValue: "NEW") == .new)
    #expect(TextReplacementAppendResult(rawValue: "ADDED_SQL_ONLY") == .added)
    #expect(LocalTextReplacementPhraseComponent.jsonObject(
        from: #"{"status":"KNOWN"}"#
    )?["status"] as? String == "KNOWN")
    #expect(LocalTextReplacementPhraseComponent.jsonObject(from: "not json") == nil)
}

@Test func localPhraseComponentPassesDashPrefixedTextAfterArgumentTerminator() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("chattype-phrase-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
        at: root.appendingPathComponent("db-candidate", isDirectory: true),
        withIntermediateDirectories: true
    )
    let logURL = root.appendingPathComponent("arguments.json")
    let logPath = logURL.path
    try Data("""
        import json, pathlib, sys
        pathlib.Path(r"\(logPath)").write_text(json.dumps(sys.argv[1:]))
        print("abcd")
        """.utf8).write(to: root.appendingPathComponent("encode.py"))
    try Data("""
        import json, pathlib, sys
        pathlib.Path(r"\(logPath)").write_text(json.dumps(sys.argv[1:]))
        print(json.dumps({"status": "ADDED_SQL_ONLY" if "--apply" in sys.argv else "NEW"}))
        """.utf8).write(to: root.appendingPathComponent("db-candidate/append_phrase.py"))
    for filename in [
        "wubi86.dict.yaml",
        "known-phrases.json",
        "db-candidate/schema.json",
    ] {
        try Data().write(to: root.appendingPathComponent(filename))
    }

    let component = LocalTextReplacementPhraseComponent(root: root)
    #expect(try component.wubiCode(for: "-phrase") == "abcd")
    #expect(try JSONDecoder().decode(
        [String].self,
        from: Data(contentsOf: logURL)
    ) == ["encode", "-phrase"])

    #expect(try component.check(phrase: "-phrase", code: "-code", anyText: true) == .new)
    #expect(try JSONDecoder().decode(
        [String].self,
        from: Data(contentsOf: logURL)
    ) == ["--any-text", "--", "-phrase", "-code"])

    #expect(try component.append(
        phrase: "-phrase",
        code: "-code",
        anyText: true,
        allowCollision: true
    ) == .added)
    #expect(try JSONDecoder().decode(
        [String].self,
        from: Data(contentsOf: logURL)
    ) == ["--apply", "--any-text", "--allow-collision", "--", "-phrase", "-code"])
}

@Test @MainActor func textReplacementRegistrationKeepsPreviousBindingOnFailure() throws {
    var registrations: [TextReplacementShortcut] = []
    var reject = false
    let binding = TextReplacementShortcutRegistration { shortcut in
        if reject { throw CocoaError(.validationMissingMandatoryProperty) }
        registrations.append(shortcut)
        return NSObject()
    }
    let original = TextReplacementConfig(isEnabled: true, shortcut: .default)
    let candidate = TextReplacementConfig(
        isEnabled: true,
        shortcut: TextReplacementShortcut(keyCode: 40, modifiers: UInt32(cmdKey))
    )
    try binding.replace(with: original, persist: {})
    try binding.replace(with: original, persist: {})
    #expect(registrations == [original.shortcut])

    reject = true
    var wrote = false
    #expect(throws: (any Error).self) {
        try binding.replace(with: candidate, persist: { wrote = true })
    }
    #expect(!wrote)

    reject = false
    #expect(throws: (any Error).self) {
        try binding.replace(with: candidate, persist: {
            throw CocoaError(.fileWriteUnknown)
        })
    }
    binding.suspend()
    try binding.resume()
    #expect(registrations.last == original.shortcut)
}

@Test func textReplacementInputRefreshRestoresOriginalAndPreservesUserChanges() {
    var current = "wubi"
    var selected: [String] = []
    var result: TextReplacementInputRefresh.Result?
    TextReplacementInputRefresh.run(
        original: "wubi",
        alternate: "english",
        sourcePID: 42,
        current: { current },
        foreground: { 42 },
        select: {
            selected.append($0)
            current = $0
            return true
        },
        afterSwitch: { $0() },
        completion: { result = $0 }
    )
    #expect(result == .refreshed)
    #expect(selected == ["english", "wubi"])

    current = "wubi"
    selected = []
    TextReplacementInputRefresh.run(
        original: "wubi",
        alternate: "english",
        sourcePID: 42,
        current: { current },
        foreground: { 99 },
        select: {
            selected.append($0)
            return true
        },
        afterSwitch: { $0() },
        completion: { result = $0 }
    )
    #expect(result == .contextChanged)
    #expect(selected.isEmpty)
}

@Test @MainActor func textReplacementCaptureDoesNotCommitWithAStartedRecording() {
    let original = AppConfig()
    let draft = PreferencesDraft(config: original)
    let candidate = TextReplacementShortcut(keyCode: 40, modifiers: UInt32(cmdKey | optionKey))
    draft.beginTextReplacementShortcutCapture()
    draft.endTextReplacementShortcutCapture(candidate)
    #expect(draft.config.textReplacement.shortcut == candidate)

    var saved: AppConfig?
    let result = draft.apply(includeShortcut: false) {
        saved = $0
        return .success(())
    }
    if case .failure = result { Issue.record("Starting a recording should not commit pending shortcuts") }
    #expect(saved == nil)
    #expect(draft.config.textReplacement.shortcut == candidate)
}

@Test @MainActor func textReplacementShortcutCannotConflictWithActivation() {
    var original = AppConfig()
    original.transcription.hotkeyKeyCode = 40
    original.transcription.hotkeyModifiers = UInt32(cmdKey | optionKey)
    let draft = PreferencesDraft(config: original)
    draft.config.textReplacement.shortcut = TextReplacementShortcut(
        keyCode: 40,
        modifiers: UInt32(cmdKey | optionKey)
    )
    var saved = false
    let result = draft.apply(using: { _ in
        saved = true
        return .success(())
    })
    #expect(!saved)
    if case .failure(let error) = result {
        #expect(error.localizedDescription.contains("F5"))
    } else {
        Issue.record("Conflicting shortcuts must not be saved")
    }
}

@Test func textReplacementDisablesItselfWhenActivationAlreadyOwnsTheShortcut() {
    let activation = ActivationShortcut(keyCode: 50, modifiers: UInt32(cmdKey | shiftKey))
    let conflicting = TextReplacementConfig(
        isEnabled: true,
        shortcut: TextReplacementShortcut(activation)
    )
    #expect(conflicting.resolvingActivationConflict(with: activation) == TextReplacementConfig(
        isEnabled: false,
        shortcut: conflicting.shortcut
    ))
}

@Test @MainActor func unchangedRuntimeResolvedConfigDoesNotBlockRecording() {
    var config = AppConfig()
    let conflicting = TextReplacementShortcut(
        keyCode: config.transcription.hotkeyKeyCode,
        modifiers: config.transcription.hotkeyModifiers
    )
    config.textReplacement = TextReplacementConfig(isEnabled: true, shortcut: conflicting)
    let draft = PreferencesDraft(config: config)
    var saveCalled = false

    let result = draft.apply(using: { _ in
        saveCalled = true
        return .success(())
    })

    if case .failure(let error) = result {
        Issue.record("Unchanged runtime-resolved config must not block recording: \(error)")
    }
    #expect(!saveCalled)
}

private struct LegacyShortcutFixture: Encodable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String
}
