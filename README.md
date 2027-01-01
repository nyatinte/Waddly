<div align="center">
  <img src="assets/waddly-app-icon-rounded.png" alt="Waddly app icon" width="192" height="192">
  <h1>Waddly</h1>
</div>

<p align="center">Put your pet on your Mac desktop and let it react to keyboard input.</p>

<p align="center"><a href="https://github.com/nyatinte/Waddly/releases/latest">Download DMG</a> · <a href="#install-with-homebrew">Homebrew</a> · macOS 14+ / Apple Silicon</p>

<p align="center"><a href="README.ja.md">日本語README</a></p>

<p align="center">
  <img src="assets/waddly-demo.gif" alt="Waddly reacting to keyboard input" width="900">
</p>

## What Waddly does

- Add your own pet images. In setup, the sample is already playing in the preview; choose **Try the sample pet first** to select it and save it with **Next**. If Input Monitoring is deferred, the final screen says the pet is ready and explains that keyboard reactions still need setup. On macOS 26 and later, setup, character import, frame editing, the permission guide, and sharing use an adaptive system window background; key actions use system Liquid Glass styles.
- Your pet reacts to keyboard input. Typed text and key codes are not stored.
- While idle, it breathes and blinks, then falls asleep after a while.
- Drag your pet anywhere on the desktop.
- The pet joins every desktop Space and stays above ordinary app windows. It returns to the front whenever you switch apps or Spaces, so another app's floating panel cannot keep covering it. It does not appear above a fullscreen app, and the menu bar and Spotlight stay in front of it.
- Right-click the pet and choose “Share Pet” to copy a video or image of your pet and paste it into X or chat apps.

## Install

### Install with Homebrew

```sh
brew tap nyatinte/waddly
brew install --cask nyatinte/waddly/waddly
```

Update with `brew upgrade --cask waddly`.

### Install from GitHub Releases

Download `Waddly-<version>-macos-arm64.dmg` from the [latest release](https://github.com/nyatinte/Waddly/releases/latest), open it, and drag Waddly into your Applications folder. Verify the download with the `.sha256` file in the same release.

The app is ad-hoc signed and not notarized, so Gatekeeper may block the first launch. If macOS blocks the first launch, open System Settings → Privacy & Security, scroll to Security, and click Open Anyway. On macOS 15 or later, Control-click → Open no longer clears the warning.

To try Waddly from source, follow the developer [build instructions](CONTRIBUTING.md).

### Turning on keyboard reactions

Choose **Start setup**. Waddly opens **System Settings → Privacy & Security → Input Monitoring** and keeps a small guide beside it. If Waddly is not listed, drag its real app icon into the list, or use **+** if drag-and-drop is unavailable. Turn on Waddly’s switch in the list. The guide’s animated example is visual only; it does not grant permission or perform a system drag. If macOS asks, choose **Quit & Reopen**.

You can move the guide out of the way, or click it and press ⌘W to close it.

![Dragging Waddly into the Input Monitoring list](assets/examples/input-monitoring-guide.gif)

## Use your own pet

### Create a character with a style

Waddly includes a dedicated **Create your character** window for choosing a style and preparing the prompt. Open it from **Open character generator…** on the Setup Guide's **Create another character** card, or, after registration, from **Change Character…** → **Open character generator…**. The window opens at 1040 × 720 and can be resized.

1. Under **1. Choose an art style**, pick one of the six styles below. **Preview** shows a bundled sample of that style. Hover a style card or the preview to play its nine-pose showcase; the nine-frame strip selects a single pose. Reduce Motion keeps both static.
2. Under **2. Create from**, choose **Text description**, **Reference image**, or **Image + text**. This only changes the guidance on screen; every style keeps the same nine poses.
3. Under **Describe your character**, write what you want in up to 500 characters.
4. Read the composed prompt under **Generation prompt**. It is the shared contract followed by the selected style's `[Art style]` block. Waddly replaces `{{character}}` with your description; if you leave the field empty, the prompt keeps its default line (`<replace this line>`).
5. Choose **Copy Prompt** (clipboard only) or **Open in ChatGPT** (opens chatgpt.com with the prompt in the page URL), then paste it into your image generation service.
6. Generate a 3×3 transparent PNG and import it into Waddly. The result goes through the same preview, frame adjustment, and Apply flow as any other sheet.

Choosing a style, writing a description, and copying the prompt never change your current pet or a staged image. Waddly does not send your text or images to the generation service.

| Style | Look | Sample | Prompt |
| --- | --- | --- | --- |
| Pixel Art | 16-bit-era pixel art with a small palette and hard edges. | [pixel-art.png](assets/character-styles/pixel-art.png) | [prompt](prompts/pixel-art-en.md) |
| Hand-Drawn | Organic, slightly wobbly lines with flat colors and a sticker-like finish. | [hand-drawn.png](assets/character-styles/hand-drawn.png) | [prompt](prompts/hand-drawn-en.md) |
| Iconic | A bold, simplified silhouette with uniform line width and flat fills. | [iconic.png](assets/character-styles/iconic.png) | [prompt](prompts/iconic-en.md) |
| Retro Cartoon | Thick ink lines, rounded features, pie-cut eyes, and a muted vintage palette. | [retro-cartoon.png](assets/character-styles/retro-cartoon.png) | [prompt](prompts/retro-cartoon-en.md) |
| Anime | Cel shading with clean tapered lines and layered eye highlights. | [anime.png](assets/character-styles/anime.png) | [prompt](prompts/anime-en.md) |
| Paper Cutout | Overlapping polygonal paper pieces with paper texture and inner edges. | [paper-cutout.png](assets/character-styles/paper-cutout.png) | [prompt](prompts/paper-cutout-en.md) |

The six samples side by side on light and dark backgrounds:

<img src="assets/character-styles/contact-sheet.png" alt="Six art styles side by side on light and dark backgrounds" width="900">

See [assets/character-styles/README.md](assets/character-styles/README.md) for the sample sources, normalization, and known limitations.

### Prepare a sprite sheet

Prepare a photo of your pet and choose **Open in ChatGPT** in Waddly. Attach the photo in ChatGPT, then return to Waddly and import the generated PNG. To use another image generator, choose **Copy prompt**. You can also view the [prompt and image-checking tips](prompts/en.md).

You can also create the sprite sheet by hand.

| Reference image | 3×3 sprite sheet |
| --- | --- |
| ![nyatinte-bot reference image](assets/examples/nyatinte-bot.png) | ![nyatinte-bot 3×3 transparent sprite sheet](assets/examples/nyatinte-bot-3x3.png) |

### Tips and local storage

- Transparent PNG with a square canvas
- Both dimensions divisible by 3
- Maximum file size: 20 MB; maximum side length: 4096 px

- If the pet does not react, choose **If it does not work** in the guide to restart Waddly or check Input Monitoring in System Settings.
- When creating a new character, choose **Change Character…** to open the generation prompt in ChatGPT in the current app language, copy it for another image generator, or import a finished PNG at any time in that window. Opening ChatGPT puts the prompt in the page URL, so it is also recorded in your browser history; **Copy prompt** leaves no trace there.
- Right-click the pet or use the menu bar icon to change pet size, behavior, language, visibility, launch at login, or Input Monitoring settings.
- Imported images and alignment edits are saved on your Mac, leaving your original files untouched. Waddly uploads nothing by itself.

## Privacy

Keystrokes are used only to animate the pet and are never stored, logged, or sent. Images and share videos or images stay on your Mac and are never uploaded automatically. “Post on X” only opens a compose window with `#ShareMyWaddly`, and only “Open in ChatGPT” sends the bundled prompt to ChatGPT.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup and contribution instructions.

## Uninstall

If you installed with Homebrew:

```sh
brew uninstall --cask waddly
```

Also remove Waddly from System Settings → Privacy & Security → Input Monitoring.

If you installed from the DMG, quit Waddly and move /Applications/Waddly.app to the Trash.

## Share and feedback

Share your pet with [#ShareMyWaddly](https://x.com/hashtag/ShareMyWaddly) on X. Report bugs or request features via [GitHub Issues](https://github.com/nyatinte/Waddly/issues). If you enjoy Waddly, a star on the repo helps a lot.

## License

The software is released under the [MIT License](LICENSE), which is also included in the app bundle.
