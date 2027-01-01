import AppKit
import Testing
@testable import WaddlyApp
import WaddlyCore

/// Clipboard behaviour of the prompt hand-off. The composition itself is covered by
/// `CharacterStylePromptTests`; this suite keeps the copy action honest about failures.
@Suite(.serialized) @MainActor struct CharacterPromptTests {
    @Test func copyUsesTheCurrentLanguageWithoutOpeningABrowser() throws {
        let localization = try CaptureHarness.localized(.japanese)
        let pasteboard = namedPasteboard()
        defer { pasteboard.releaseGlobally() }
        let resources = SetupWizardFixture.root()
        let japanese = SpriteSheetPrompt.load(for: localization, resourcesAt: resources)
        #expect(!japanese.isEmpty)
        #expect(SpriteSheetPrompt.copy(japanese, to: pasteboard) == .copied)
        #expect(pasteboard.string(forType: .string) == japanese)

        localization.changeLanguage(.english)
        let english = SpriteSheetPrompt.load(for: localization, resourcesAt: resources)
        #expect(!english.isEmpty)
        #expect(english != japanese)
        #expect(SpriteSheetPrompt.copy(english, to: pasteboard) == .copied)
        #expect(pasteboard.string(forType: .string) == english)
        #expect(!english.contains("```"))
    }

    @Test func theChatGPTLinkCarriesTheCurrentLanguagePrompt() throws {
        let localization = try CaptureHarness.localized(.japanese)
        let resources = SetupWizardFixture.root()
        let japanese = SpriteSheetPrompt.load(for: localization, resourcesAt: resources)
        #expect(!japanese.isEmpty)
        let japaneseURL = try #require(SpriteSheetPrompt.chatGPTURL(for: japanese))
        #expect(japaneseURL.host() == "chatgpt.com")
        // The round trip matters for the Japanese prompt: the link has to survive percent-encoding.
        #expect(queryItem(named: "q", in: japaneseURL) == japanese)

        localization.changeLanguage(.english)
        let english = SpriteSheetPrompt.load(for: localization, resourcesAt: resources)
        #expect(english != japanese)
        let englishURL = try #require(SpriteSheetPrompt.chatGPTURL(for: english))
        #expect(queryItem(named: "q", in: englishURL) == english)
    }

    @Test func openingChatGPTDoesNotTouchTheClipboard() throws {
        let pasteboard = namedPasteboard()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.setString("keep this", forType: .string))
        var opened: [URL] = []
        let feedback = SpriteSheetPrompt.open("prompt", to: pasteboard) { url in
            opened.append(url)
            return true
        }
        #expect(feedback == .opened)
        #expect(!feedback.isError)
        #expect(feedback.messageKey == .setupChatGPTOpened)
        #expect(opened.count == 1)
        #expect(try queryItem(named: "q", in: #require(opened.first)) == "prompt")
        #expect(pasteboard.string(forType: .string) == "keep this")
    }

    @Test func browserFailureKeepsTheCopiedPromptAndOffersManualRecovery() {
        let pasteboard = namedPasteboard()
        defer { pasteboard.releaseGlobally() }
        var opened: [URL] = []
        let feedback = SpriteSheetPrompt.open("prompt", to: pasteboard) { url in
            opened.append(url)
            return false
        }
        #expect(opened.count == 1)
        #expect(pasteboard.string(forType: .string) == "prompt")
        #expect(feedback == .copiedAfterOpenFailed)
        #expect(feedback.isError)
        #expect(feedback.messageKey == .setupOpenFailed)
    }

    @Test func missingResourcesPreserveTheClipboardAndNeverOpenTheBrowser() throws {
        let pasteboard = namedPasteboard()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.setString("keep this", forType: .string))
        let localization = try CaptureHarness.localized(.english)
        let prompt = SpriteSheetPrompt.load(for: localization, resourcesAt: nil)
        var didOpen = false
        let feedback = SpriteSheetPrompt.open(prompt, to: pasteboard) { _ in
            didOpen = true
            return true
        }
        #expect(feedback == .unavailable)
        #expect(feedback.messageKey == .characterPromptUnavailable)
        #expect(feedback.isError)
        #expect(!didOpen)
        #expect(pasteboard.string(forType: .string) == "keep this")
    }

    @Test func changeCharacterPresentsOneGenerationWindowAndRefreshesClipboard() throws {
        let stored = try SetupWizardFixture.sheetImages()
        var commitCount = 0
        let model = CharacterImportModel(currentImages: { stored }, commit: { _ in
            commitCount += 1
            return .committed
        })
        let localization = try CaptureHarness.localized(.english)
        let pasteboard = try CaptureHarness.pasteboard(holdsSheet: true)
        defer { pasteboard.releaseGlobally() }
        let controller = CharacterImportWindowController(
            model: model,
            localization: localization,
            presenter: .invisible,
            pasteboard: pasteboard,
            promptResourcesURL: SetupWizardFixture.root(),
            onClose: {}
        )
        controller.focus()
        defer {
            model.discard()
            controller.close()
        }
        model.refreshClipboardAvailability(from: pasteboard)
        #expect(model.clipboardHasImage)
        let staged = try #require(model.stagedFrames)

        controller.presentCharacterGeneration()
        let generation = try #require(controller.generationWindow)
        #expect(controller.generationWindow === generation)

        controller.presentCharacterGeneration()
        #expect(controller.generationWindow === generation)

        generation.model.copyPrompt()
        let prompt = SpriteSheetPrompt.load(for: localization, resourcesAt: SetupWizardFixture.root())
        #expect(pasteboard.string(forType: .string) == prompt)
        #expect(!model.clipboardHasImage)
        #expect(try CharacterImportModel.sameFrames(#require(model.stagedFrames), staged))
        #expect(!model.isDirty)
        #expect(commitCount == 0)

        controller.close()
        #expect(controller.generationWindow == nil)
    }

    @Test func setupPresentsOneGenerationWindowAndRefreshesClipboardWithoutStaging() async throws {
        let state = SetupWizardFixture.State()
        let wizard = try SetupWizardFixture.makeWizard(state: state)
        defer { wizard.close() }
        wizard.beginCharacterImport()
        try await wizard.characterImportModel.stageFiles(at: [SetupWizardFixture.sheetURL()])
        let staged = try #require(wizard.characterImportModel.stagedFrames)
        let frame = try #require(staged[.idle].first)
        let pasteboard = wizard.pasteboard
        let pngData = try #require(PetSpriteSheetImporter.pngData(for: frame))
        #expect(pasteboard.setData(pngData, forType: .png))
        wizard.characterImportModel.refreshClipboardAvailability(from: pasteboard)
        #expect(wizard.characterImportModel.clipboardHasImage)

        wizard.presentCharacterGeneration()
        let generation = try #require(wizard.generationWindow)
        #expect(generation.model.style == .pixelArt)
        wizard.presentCharacterGeneration()
        #expect(wizard.generationWindow === generation)

        generation.model.copyPrompt()
        let prompt = SpriteSheetPrompt.load(
            for: wizard.localization,
            resourcesAt: SetupWizardFixture.root()
        )
        #expect(pasteboard.string(forType: .string) == prompt)
        #expect(!wizard.characterImportModel.clipboardHasImage)
        #expect(try CharacterImportModel.sameFrames(#require(wizard.characterImportModel.stagedFrames), staged))
        #expect(state.confirmCount == 0)
        #expect(state.commitCharacterCount == 0)

        wizard.close()
        #expect(wizard.generationWindow == nil)
    }

    private func queryItem(named name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == name }?
            .value
    }

    private func namedPasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("WaddlyTests.prompt.\(UUID().uuidString)"))
    }
}
