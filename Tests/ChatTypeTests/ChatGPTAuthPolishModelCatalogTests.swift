import Foundation
import Testing
@testable import ChatType

@Test
func chatGPTAuthPolishModelChoicesUseBackendVerifiedModels() {
    let choices = ChatGPTAuthPolishModelCatalog.choices(
        appliedModel: "gpt-6.1-terra",
        currentModel: "gpt-6.1-terra"
    )

    #expect(choices == ["gpt-5.6-terra", "gpt-6.1-terra", "gpt-6-luna"])
}

@Test
func chatGPTAuthPolishModelChoicesPreserveUnknownAppliedModel() {
    let choices = ChatGPTAuthPolishModelCatalog.choices(
        appliedModel: "gpt-6.2-terra",
        currentModel: "gpt-6.1-terra"
    )

    #expect(choices == ["gpt-5.6-terra", "gpt-6.1-terra", "gpt-6-luna", "gpt-6.2-terra"])
}

@Test
func chatGPTAuthPolishModelChoicesPreserveCurrentDraftAndAvoidDuplicates() {
    let choices = ChatGPTAuthPolishModelCatalog.choices(
        appliedModel: "saved-model",
        currentModel: "saved-model"
    )

    #expect(choices == ["gpt-5.6-terra", "gpt-6.1-terra", "gpt-6-luna", "saved-model"])
}

@Test @MainActor
func chatGPTAuthPolishModelChoicesKeepAppliedModelAfterPendingChange() {
    var appliedConfig = AppConfig()
    appliedConfig.transcription.textPolish.chatGPTResponseModel = "gpt-6.2-terra"
    let draft = PreferencesDraft(config: appliedConfig)

    draft.config.transcription.textPolish.chatGPTResponseModel = "gpt-6.1-terra"
    let choices = ChatGPTAuthPolishModelCatalog.choices(
        appliedModel: draft.appliedChatGPTAuthPolishModel,
        currentModel: draft.config.transcription.textPolish.chatGPTResponseModel
    )

    #expect(draft.appliedChatGPTAuthPolishModel == "gpt-6.2-terra")
    #expect(choices.contains("gpt-6.2-terra"))
}

@Test @MainActor
func chatGPTAuthPolishModelAppliedSnapshotTracksExplicitApply() {
    var appliedConfig = AppConfig()
    appliedConfig.transcription.textPolish.chatGPTResponseModel = "gpt-6.1-terra"
    let draft = PreferencesDraft(config: appliedConfig)

    draft.config.transcription.textPolish.chatGPTResponseModel = "gpt-6-luna"
    _ = draft.apply { _ in .success(()) }

    #expect(draft.appliedChatGPTAuthPolishModel == "gpt-6-luna")
}

@Test
func chatGPTAuthPolishModelSelectionPersistsThroughConfigRoundTrip() throws {
    var config = AppConfig()
    config.transcription.textPolish.chatGPTResponseModel = "saved-model"

    let data = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

    #expect(decoded.transcription.textPolish.chatGPTResponseModel == "saved-model")
}
