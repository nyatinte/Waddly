import AppKit
import SwiftUI

/// Points at the dedicated generation screen from Setup and Change Character. The screen owns the
/// style, the description, and the prompt copy, so this card only explains the hand-off and opens
/// it. Each host supplies its own copy: Setup has no current pet or Apply step yet.
@MainActor
struct CharacterGenerationLauncherCard: View {
    enum Host {
        case setup
        case changeCharacter

        var titleKey: LocalizationKey {
            switch self {
            case .setup: .characterGenerationSetupPromptTitle
            case .changeCharacter: .characterPromptTitle
            }
        }

        var bodyKey: LocalizationKey {
            switch self {
            case .setup: .characterGenerationSetupPromptBody
            case .changeCharacter: .characterPromptBody
            }
        }
    }

    let localization: LocalizationController
    var host: Host = .changeCharacter
    var onOpen: @MainActor () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(localization.string(for: host.titleKey))
                .font(DesignTokens.Typography.heading)
            Text(localization.string(for: host.bodyKey))
                .font(DesignTokens.Typography.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onOpen) {
                Label(
                    localization.string(for: .characterGenerationLauncherButton),
                    systemImage: "sparkles"
                )
                .actionLabel()
            }
            .windowActionStyle(prominent: false)
            .controlSize(.large)
            .accessibilityIdentifier("openCharacterGeneration")
        }
        .padding(DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .promptCardSurface()
        .accessibilityIdentifier("characterGenerationLauncher")
    }
}
