import AppKit

/// Composes and copies the externally generated sprite-sheet prompt.
///
/// One shared contract (`prompts/<language>.md`) describes the 3×3 sheet every style must produce;
/// one short style block (`prompts/<style>-<language>.md`) describes only the rendering style. The
/// two are joined here so the nine-pose specification can never drift between styles.
enum SpriteSheetPrompt {
    enum Feedback: Equatable {
        case copied
        case copyFailed
        case opened
        case copiedAfterOpenFailed
        case unavailable

        var messageKey: LocalizationKey {
            switch self {
            case .copied: .setupPromptCopied
            case .copyFailed: .setupCopyFailed
            case .opened: .setupChatGPTOpened
            case .copiedAfterOpenFailed: .setupOpenFailed
            case .unavailable: .characterPromptUnavailable
            }
        }

        var isError: Bool {
            switch self {
            case .copied, .opened: false
            case .copyFailed, .copiedAfterOpenFailed, .unavailable: true
            }
        }
    }

    /// The shared contract (with the character line filled in) followed by the selected style.
    ///
    /// The contract's first `{{character}}` placeholder is the character line; the contract's own
    /// empty-check instruction may mention that placeholder literally. One `character` block
    /// supplies the default line. A missing placeholder or resource fails closed, so the copy
    /// action reports `.unavailable` instead of putting a half prompt on the clipboard.
    static func load(
        for localization: LocalizationController,
        resourcesAt resourceURL: URL?,
        style: CharacterStyle = .pixelArt,
        character: String = ""
    ) -> String {
        guard let resourceURL else { return "" }
        let language = localization.activeLocalization
        let contractURL = resourceURL.appendingPathComponent("prompts/\(language).md")
        let styleURL = resourceURL.appendingPathComponent("prompts/\(style.rawValue)-\(language).md")
        guard let template = textBlock(at: contractURL),
              let defaultCharacter = textBlock(in: contractURL, kind: "character"),
              let styleGuidance = textBlock(at: styleURL),
              let slot = template.range(of: "{{character}}") else { return "" }
        // Collapse newlines and repeated spaces so multi-line editor input stays on the one-line
        // `Character to draw:` field.
        let described = character.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let line = described.isEmpty ? defaultCharacter : described
        return "\(template[..<slot.lowerBound])\(line)\(template[slot.upperBound...])\n\n\(styleGuidance)"
    }

    /// Reads the single fenced `text` block a prompt resource is allowed to carry.
    ///
    /// A second marker makes the block ambiguous, so it fails closed rather than silently cutting a
    /// document in half at the wrong fence.
    private static func textBlock(at url: URL) -> String? {
        textBlock(in: url, kind: "text")
    }

    private static func textBlock(in url: URL, kind: String) -> String? {
        guard let markdown = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return block(in: markdown, kind: kind)
    }

    private static func block(in markdown: String, kind: String) -> String? {
        let marker = "```\(kind)\n"
        guard let start = markdown.range(of: marker),
              let end = markdown[start.upperBound...].range(of: "\n```"),
              markdown.range(of: marker, range: start.upperBound ..< markdown.endIndex) == nil
        else {
            return nil
        }
        let body = String(markdown[start.upperBound ..< end.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    static func chatGPTURL(for prompt: String) -> URL? {
        guard var components = URLComponents(string: "https://chatgpt.com/") else { return nil }
        components.queryItems = [URLQueryItem(name: "q", value: prompt)]
        // `URLQueryItem` leaves `+` unescaped, and query parsers decode it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    /// ChatGPT copies the prompt from its URL query; if the browser cannot open, leave a copy instead.
    @MainActor
    static func open(
        _ prompt: String,
        to pasteboard: NSPasteboard,
        openBrowser: @MainActor (URL) -> Bool
    ) -> Feedback {
        guard !prompt.isEmpty else { return .unavailable }
        guard let url = chatGPTURL(for: prompt) else { return .copyFailed }
        guard openBrowser(url) else {
            return copy(prompt, to: pasteboard) == .copied ? .copiedAfterOpenFailed : .copyFailed
        }
        return .opened
    }

    /// A missing prompt must not erase the user's clipboard or open a browser with nothing to paste.
    @MainActor
    static func copy(_ prompt: String, to pasteboard: NSPasteboard) -> Feedback {
        guard !prompt.isEmpty else { return .unavailable }
        pasteboard.clearContents()
        return pasteboard.setString(prompt, forType: .string) ? .copied : .copyFailed
    }
}
