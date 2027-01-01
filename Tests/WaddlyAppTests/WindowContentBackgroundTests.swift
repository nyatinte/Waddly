import AppKit
import SwiftUI
import Testing
@testable import WaddlyApp

@Test @MainActor func windowContentMaterialUsesSystemBehindWindowBlending() {
    let material = makeWindowContentMaterial()
    #expect(material.material == .underWindowBackground)
    #expect(material.blendingMode == .behindWindow)
    #expect(material.state == .followsWindowActiveState)
}

@Test @MainActor func eachCharacterImportHostOwnsOneWindowBackground() throws {
    let expectedCount = expectedWindowMaterialCount()
    let wizard = try SetupWizardFixture.makeWizard()
    defer { wizard.close() }
    wizard.beginCharacterImport()
    let setupRoot = try #require(wizard.window?.contentView)
    CaptureHarness.settle(setupRoot)
    #expect(windowMaterials(in: setupRoot).count == expectedCount)

    let model = CharacterImportModel(currentImages: { .init() }, commit: { _ in .committed })
    let controller = CharacterImportWindowController(
        model: model,
        localization: wizard.localization,
        presenter: .invisible,
        onClose: {}
    )
    defer { controller.close() }
    controller.focus()
    let changeRoot = try #require(controller.window?.contentView)
    CaptureHarness.settle(changeRoot)
    #expect(windowMaterials(in: changeRoot).count == expectedCount)
}

@Test @MainActor func generationWindowUsesOneWindowBackground() throws {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("WaddlyTests.window.generation.\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    let model = try CharacterGenerationModel(
        localization: CaptureHarness.localized(.english),
        resourcesURL: SetupWizardFixture.root(),
        pasteboard: pasteboard
    )
    let controller = CharacterGenerationWindowController(model: model, presenter: .invisible) {}
    defer { controller.close() }
    controller.focus()
    let root = try #require(controller.window?.contentView)
    CaptureHarness.settle(root)
    #expect(windowMaterials(in: root).count == expectedWindowMaterialCount())
}

@Test @MainActor func shareDialogPutsItsMaterialBehindTheContent() throws {
    let view = try PetShareDialogView(localization: CaptureHarness.localized(.english))
    view.frame = NSRect(x: 0, y: 0, width: 700, height: 380)
    CaptureHarness.settle(view)
    #expect(windowMaterials(in: view).count == expectedWindowMaterialCount())
    if #available(macOS 26.0, *) {
        #expect(view.subviews.first is NSVisualEffectView)
    }
}

@Test @MainActor func permissionGuideUsesOneWindowBackground() throws {
    let wizard = try SetupWizardFixture.makeWizard(isMonitoringSettings: true)
    let controller = PermissionGuidePanelController(wizard: wizard)
    defer {
        controller.stop()
        wizard.close()
    }
    let root = try #require(controller.window?.contentView)
    CaptureHarness.settle(root)
    #expect(windowMaterials(in: root).count == expectedWindowMaterialCount())
}

@Test @MainActor func frameEditorUsesOneWindowBackground() throws {
    let host = try NSHostingView(rootView: CharacterFrameEditor(
        model: makePreparedFrameEditorModel(),
        localization: makeLocalization(),
        size: FrameEditorMetrics.preferredSize
    ))
    host.frame = NSRect(origin: .zero, size: FrameEditorMetrics.preferredSize)
    CaptureHarness.settle(host)
    #expect(windowMaterials(in: host).count == expectedWindowMaterialCount())
}

@MainActor private func expectedWindowMaterialCount() -> Int {
    if #available(macOS 26.0, *) {
        return 1
    }
    return 0
}

@MainActor private func windowMaterials(in root: NSView) -> [NSVisualEffectView] {
    SetupWizardFixture.descendants(of: root).compactMap { $0 as? NSVisualEffectView }
        .filter { $0.material == .underWindowBackground && $0.blendingMode == .behindWindow }
}
