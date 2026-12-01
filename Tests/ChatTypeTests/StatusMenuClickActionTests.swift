import AppKit
import Testing
@testable import ChatType

@Test @MainActor
func statusMenuPrimaryClickOpensSettingsAndRightClickUsesNativeMenu() throws {
    var settingsOpenCount = 0
    let controller = StatusMenuController(
        openSettingsHandler: { settingsOpenCount += 1 },
        openConfigHandler: {},
        quitHandler: {}
    )
    let button = try #require(controller.statusItem.button)
    let menu = try #require(button.menu)

    #expect(button.target === controller)
    #expect(button.action != nil)
    #expect(controller.statusItem.menu == nil)
    #expect(menu.items.map(\.title).contains("Models: —"))
    #expect(menu.items.map(\.title).contains("Settings…"))
    #expect(menu.items.map(\.title).contains("Open Config Folder"))
    #expect(menu.items.map(\.title).contains("Quit ChatType"))

    #expect(NSApp.sendAction(try #require(button.action), to: button.target, from: button))
    #expect(settingsOpenCount == 1)
}
