import Foundation
import Testing

@Test
func settingsEditableFieldsUseANativeTextFieldStyle() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let files = [
        "Sources/ChatType/PreferencesWorkflow.swift",
        "Sources/ChatType/PreferencesAccount.swift",
        "Sources/ChatType/TerminologyEditor.swift",
        "Sources/ChatType/HistoryWorkspace.swift",
    ]

    for relativePath in files {
        let source = try String(
            contentsOf: root.appendingPathComponent(relativePath),
            encoding: .utf8
        )
        let lines = source.components(separatedBy: .newlines)

        for (index, line) in lines.enumerated()
        where line.contains("TextField(") || line.contains("SecureField(") {
            let chainEnd = min(index + 6, lines.count)
            let chain = lines[index..<chainEnd].joined(separator: "\n")
            #expect(
                chain.contains(".textFieldStyle(.roundedBorder)")
                    || chain.contains(".textFieldStyle(.plain)"),
                "\(relativePath):\(index + 1) must use a native text field style"
            )
        }
    }
}

@Test
func textReplacementShortcutPromptUsesAnEditableStandardTextField() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let relativePath = "Sources/ChatType/TextReplacementController.swift"
    let url = root.appendingPathComponent(relativePath)
    guard FileManager.default.fileExists(atPath: url.path) else { return }

    let source = try String(contentsOf: url, encoding: .utf8)
    let lines = source.components(separatedBy: .newlines)
    let fieldIndex = try #require(lines.firstIndex(where: { $0.contains("NSTextField(frame:") }))
    let chainEnd = min(fieldIndex + 10, lines.count)
    let chain = lines[fieldIndex..<chainEnd].joined(separator: "\n")

    #expect(chain.contains("isEditable = true"))
    #expect(chain.contains("isBezeled = true"))
    #expect(chain.contains("bezelStyle = .roundedBezel"))
}
