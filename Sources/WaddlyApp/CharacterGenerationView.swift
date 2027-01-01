import AppKit
import SwiftUI

/// The dedicated generation screen: choose a style, say how to brief the generator, describe the
/// character, and copy the composed prompt. Nothing on this screen stages or applies a pet.
@MainActor
struct CharacterGenerationView: View {
    @ObservedObject var model: CharacterGenerationModel
    let onClose: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: LayoutMetrics.columnGap) {
                ScrollView {
                    leftColumn
                }
                .frame(maxWidth: .infinity)
                ScrollView {
                    rightColumn
                }
                .frame(width: LayoutMetrics.previewWidth)
            }
            .padding(.horizontal, LayoutMetrics.contentInset)
            .padding(.vertical, LayoutMetrics.sectionGap)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(
            minWidth: CharacterGenerationMetrics.contentSize.width,
            minHeight: CharacterGenerationMetrics.contentSize.height
        )
        .windowContentBackground()
        .task { model.loadSamplesIfNeeded() }
        .onExitCommand(perform: onClose)
        .onDisappear { model.stopPlayback() }
        .accessibilityIdentifier("characterGenerationView")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(model.localization.string(for: .characterGenerationTitle))
                .font(DesignTokens.Typography.display)
            Text(model.localization.string(for: .characterGenerationSubtitle))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, LayoutMetrics.contentInset)
        .padding(.top, DesignTokens.Spacing.xl)
        .padding(.bottom, DesignTokens.Spacing.lg)
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.sectionGap) {
            CharacterStyleGallery(model: model)
            CharacterGenerationInputPicker(model: model)
            CharacterDescriptionEditor(model: model)
        }
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.sectionGap) {
            CharacterStylePreview(model: model)
            GenerationPromptCard(model: model)
        }
    }
}
