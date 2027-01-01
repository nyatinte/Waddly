import Testing
@testable import WaddlyApp
import WaddlyCore

@Suite(.serialized) @MainActor struct SetupWizardSampleGuardTests {
    @Test func stagedSampleCannotReplaceAPetSavedByAnotherWindow() async throws {
        let state = Fixture.State()
        let wizard = try Fixture.makeWizard(state: state, demoURL: Fixture.sheetURL(), confirmResult: true)
        defer { wizard.close() }
        let sample = try #require(wizard.demoImages)
        wizard.characterImportModel.stageSample(sample, name: "Sample")

        let savedPet = try Fixture.sheetImages()
        state.images = savedPet
        await wizard.commitCharacterImportAndContinue().value

        #expect(state.confirmCount == 0)
        #expect(state.images[.idle].first === savedPet[.idle].first)
        #expect(wizard.currentStep == .pet)
        #expect(wizard.characterImportModel.isSampleCandidate)
    }

    /// Editing the sample in the frame editor does not turn it into a user file: it is still the
    /// sample for the overwrite guard, so it cannot replace a pet another window already saved.
    @Test func editedSampleStillCannotReplaceAPetSavedByAnotherWindow() async throws {
        let state = Fixture.State()
        let wizard = try Fixture.makeWizard(state: state, demoURL: Fixture.sheetURL(), confirmResult: true)
        defer { wizard.close() }
        let sample = try #require(wizard.demoImages)
        let model = wizard.characterImportModel
        model.stageSample(sample, name: "Sample")
        var edited = try #require(model.stagedFrames)
        edited[.idle][0] = try #require(edited[.typing].first)
        model.stageFrameEdited(edited)
        #expect(model.isSampleEdited)

        let savedPet = try Fixture.sheetImages()
        state.images = savedPet
        await wizard.commitCharacterImportAndContinue().value

        #expect(state.confirmCount == 0)
        #expect(state.images[.idle].first === savedPet[.idle].first)
        #expect(wizard.currentStep == .pet)
        #expect(model.isSampleCandidate)
        #expect(model.isSampleEdited)
    }
}
