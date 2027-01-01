import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import WaddlyCore

extension CharacterImportFailure {
    /// The one concrete inline message for each failure, so no case can fall through to a generic one.
    var messageKey: LocalizationKey {
        switch self {
        case let .sheet(reason): reason.messageKey
        case .noClipboardImage: .characterClipboardEmpty
        case .multipleFiles: .characterErrorMultipleFiles
        }
    }
}

extension PetSheetValidationFailure {
    var messageKey: LocalizationKey {
        switch self {
        case .notPNG: .characterErrorNotPNG
        case .unreadable: .characterErrorUnreadable
        case .fileTooLarge: .characterErrorFileTooLarge
        case .notSquare: .characterErrorNotSquare
        case .gridNotDivisible: .characterErrorGridNotDivisible
        case .dimensionTooLarge: .characterErrorDimensionTooLarge
        case .noTransparency: .characterErrorNoTransparency
        case .frameExtractionFailed: .characterErrorFrameExtraction
        }
    }
}

/// The shared acquisition, inspection, and apply surface. Only the primary action's label and the
/// surrounding navigation differ between the setup Pet step and Settings → Change Character.
///
/// The screen switches shape with the draft: before an import it spends the whole left column on
/// acquiring a sheet, and afterwards that column collapses into one file card with the two actions
/// that still make sense (replace, edit frames). Apply never moves out of the pinned footer, so the
/// same position always means the same thing.
@MainActor
struct CharacterImportView: View {
    typealias ReplacingState = SwiftUI.State<Bool>
    @ObservedObject var model: CharacterImportModel
    @ReplacingState var isReplacing = false
    let localization: LocalizationController
    let titleKey: LocalizationKey
    let primaryKey: LocalizationKey
    let onPrimary: () -> Void
    let onCancel: (() -> Void)?
    let onPreviewPaneCreated: (SetupPreviewPane) -> Void
    let isPreviewActive: () -> Bool
    let onPreviewHostDisappear: () -> Void
    /// Opens the native picker. Returns `nil` when the user cancels.
    let pickFile: () -> URL?
    let pasteboard: NSPasteboard
    /// Setup's Continue commits an unchanged, valid pet so the step can advance; Change Character's
    /// Apply is only offered when the draft would actually change the saved pet. Both hosts state it.
    var primaryRequiresChange: Bool
    var showsPrompt = false
    /// Which host is showing the launcher card, so Setup never mentions a current pet or Apply.
    var launcherHost: CharacterGenerationLauncherCard.Host = .changeCharacter
    /// Opens the dedicated generation screen. The card below only explains the hand-off.
    var onOpenGeneration: @MainActor () -> Void = {}
    var sampleImages: PetImageSet?
    var announce: @MainActor (String) -> Void = SetupWizardController.postAccessibilityAnnouncement

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, LayoutMetrics.contentInset)
                .padding(.top, LayoutMetrics.contentInset)
                .padding(.bottom, LayoutMetrics.sectionGap)
            workingArea
                .padding(.horizontal, LayoutMetrics.contentInset)
                .padding(.bottom, LayoutMetrics.sectionGap)
                .frame(maxHeight: .infinity)
            legacyActionDivider()
            footer
                .padding(.horizontal, LayoutMetrics.contentInset)
                .padding(.vertical, LayoutMetrics.footerInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.refreshClipboardAvailability(from: pasteboard) }
        .onDisappear(perform: onPreviewHostDisappear)
        .onChange(of: model.acquisitionRevision) { _, _ in
            isReplacing = false
        }
        .onChange(of: model.failure) { _, failure in
            if let failure {
                announce(localization.string(for: failure.messageKey))
            }
        }
        .onChange(of: model.commitFailed) { _, failed in
            if failed {
                announce(localization.string(for: .characterCommitFailed))
            }
        }
        .onChange(of: model.commitRejected) { _, rejected in
            if rejected {
                announce(localization.string(for: .characterCommitRejected))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshClipboardAvailability(from: pasteboard)
        }
        .sheet(isPresented: $model.isEditingFrames) {
            CharacterFrameEditor(importModel: model, localization: localization)
        }
    }
}

@MainActor
extension CharacterImportView {
    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(localization.string(for: titleKey))
                .font(.title3.weight(.semibold))
            Text(localization.string(for: .characterSubtitle))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Import on the left, the one reaction preview on the right. Both columns share the same top
    /// and bottom edge, so the shorter one can no longer leave a stray void above the footer.
    var workingArea: some View {
        HStack(alignment: .top, spacing: LayoutMetrics.columnGap) {
            GeometryReader { geometry in
                ScrollView {
                    acquisition
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            CharacterPreviewHost(
                localization: localization,
                frames: model.stagedFrames,
                demoFrames: sampleImages,
                stageLabel: previewStageLabel,
                placeholder: localization.string(for: .characterEmptyPreview),
                onDrop: { urls in Task { await model.stageFiles(at: urls) } },
                isActive: isPreviewActive,
                onPaneCreated: onPreviewPaneCreated
            )
            .frame(width: LayoutMetrics.previewWidth)
            .frame(maxHeight: .infinity)
        }
    }

    var acquisition: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            if model.hasStagedCandidate, !isReplacing {
                stagedSheetCard
            } else {
                dropZone
                if isReplacing {
                    Button(localization.string(for: .characterKeepImage)) {
                        isReplacing = false
                    }
                    .windowActionStyle(prominent: false)
                    .controlSize(.large)
                    .accessibilityIdentifier("characterKeepImage")
                }
            }
            if model.isReading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(localization.string(for: .characterReading))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if let failure = model.failure {
                statusLine(failure.messageKey, symbol: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("characterImportError")
            }
            if model.commitFailed {
                statusLine(.characterCommitFailed, symbol: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("characterCommitError")
            }
            if model.commitRejected {
                statusLine(.characterCommitRejected, symbol: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("characterCommitRejected")
            }
            if showsPrompt {
                CharacterGenerationLauncherCard(
                    localization: localization,
                    host: launcherHost,
                    onOpen: onOpenGeneration
                )
            }
        }
    }

    /// The empty state: everything that starts an import lives inside this one zone.
    var dropZone: some View {
        VStack(spacing: DesignTokens.Spacing.sm) {
            Text(localization.string(
                for: model.isDropTargeted ? .characterDropHighlight : .characterDropInstruction
            ))
            .font(.callout)
            .foregroundStyle(model.isDropTargeted ? Color.accentColor : Color.secondary)
            Text(localization.string(for: .characterDropHint))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(action: chooseFile) {
                Text(localization.string(for: .characterChooseFile))
                    .actionLabel()
            }
            .windowActionStyle(prominent: false)
            .controlSize(.large)
            .accessibilityIdentifier("characterChooseFile")
            pasteControl
        }
        .padding(DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(dropSurfaceColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    model.isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                    style: StrokeStyle(lineWidth: model.isDropTargeted ? 2 : 1.5, dash: [6, 4])
                )
        )
        .dropDestination(for: URL.self) { urls, _ in
            Task { await model.stageFiles(at: urls) }
            return true
        } isTargeted: { targeted in
            model.setDropTargeted(targeted)
        }
    }

    /// After an import the same area becomes one compact file card: the sheet's identity, its
    /// measurements, and only the two operations that still apply. It stays a drop target, so
    /// replacing by drag never needs the empty zone back.
    var stagedSheetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: draftStatus.symbol)
                    .font(.title3)
                    .foregroundStyle(draftStatus.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(sheetName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(sheetName)
                    HStack(spacing: 4) {
                        if model.isDropTargeted {
                            Text(localization.string(for: .characterDropHighlight))
                                .foregroundStyle(Color.accentColor)
                        } else {
                            Text(localization.string(for: draftStatus.messageKey))
                                .foregroundStyle(draftStatus.color)
                                .accessibilityIdentifier("characterDraftStatus")
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                            Text(sheetSummary)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: LayoutMetrics.actionGap) {
                Button {
                    isReplacing = true
                } label: {
                    Text(localization.string(for: .characterReplace))
                        .actionLabel()
                }
                .windowActionStyle(prominent: false)
                .controlSize(.large)
                .accessibilityIdentifier("characterChooseFile")
                Button {
                    model.isEditingFrames = true
                } label: {
                    Text(localization.string(for: .characterAdjustFrames))
                        .actionLabel()
                }
                .windowActionStyle(prominent: false)
                .controlSize(.large)
                .disabled(!model.canAdjustFrames)
                .accessibilityIdentifier("characterAdjustFrames")
            }
            if !model.canAdjustFrames {
                Text(localization.string(for: .characterAdjustFramesUnavailable))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("characterAdjustFramesUnavailable")
            }
            // Replacing by clipboard has to survive the collapse, so the shortcut keeps working
            // after a sheet is staged and the empty zone is gone.
            pasteControl
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(dropSurfaceColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    model.isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: model.isDropTargeted ? 2 : 1
                )
        )
        .dropDestination(for: URL.self) { urls, _ in
            Task { await model.stageFiles(at: urls) }
            return true
        } isTargeted: { targeted in
            model.setDropTargeted(targeted)
        }
    }

    private var dropSurfaceColor: Color {
        if model.isDropTargeted {
            return DesignTokens.Selection.fill
        }
        if #available(macOS 26.0, *) {
            return .clear
        }
        return Color(nsColor: .controlBackgroundColor)
    }

    /// The clipboard import is the second way into the same zone, not a third button elsewhere.
    var pasteControl: some View {
        HStack(spacing: 6) {
            Button(localization.string(for: .characterPaste), action: paste)
                .buttonStyle(.link)
                .keyboardShortcut("v", modifiers: .command)
                .help(pasteHint)
                .foregroundStyle(model.clipboardHasImage ? Color.accentColor : Color.secondary)
                .opacity(model.clipboardHasImage ? 1 : 0.6)
                .accessibilityLabel("\(localization.string(for: .characterPaste)) — \(pasteHint)")
                .accessibilityIdentifier("characterPaste")
            Text(localization.string(for: .characterPasteShortcut))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    /// The tooltip/VoiceOver hint: what paste would do right now.
    var pasteHint: String {
        localization.string(for: model.clipboardHasImage ? .characterPasteHelp : .characterClipboardEmpty)
    }

    var sheetName: String {
        if let name = model.sourceName {
            return name
        }
        // A clipboard import has no filename but does have measurements; a saved pet has neither.
        if model.sourceDimension != nil {
            return localization.string(for: .characterClipboardSource)
        }
        return localization.string(for: .characterCurrentCharacter)
    }

    var sheetSummary: String {
        if let sourceDimension = model.sourceDimension, let cellSize = model.cellSize {
            return String(
                format: localization.string(for: .characterCellMetricsFormat),
                sourceDimension,
                cellSize
            )
        }
        let count = PetImageCategory.allCases.reduce(0) { total, category in
            total + (model.stagedFrames?[category].count ?? 0)
        }
        return String(format: localization.string(for: .characterFrameCountFormat), count)
    }

    func statusLine(_ key: LocalizationKey, symbol: String) -> some View {
        Label(localization.string(for: key), systemImage: symbol)
            .font(.callout)
            .foregroundStyle(DesignTokens.Status.critical)
            .fixedSize(horizontal: false, vertical: true)
    }

    func chooseFile() {
        guard let url = pickFile() else { return }
        Task { await model.stageFiles(at: [url]) }
    }

    func paste() {
        Task { await model.stageClipboard(from: pasteboard) }
    }
}
