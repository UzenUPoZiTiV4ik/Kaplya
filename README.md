<p align="center"><strong>English</strong> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <img src="docs/kaplya-en.png" width="100%" alt="Kaplya">
</p>

<p align="center">
  <strong>Capture part of your screen, mark it up, or translate text right on the image.</strong><br>
  Press <kbd>⌘</kbd> <kbd>E</kbd> and drag to select an area. Copy the screenshot or just the words.
</p>

<p align="center">
  <a href="https://github.com/UzenUPoZiTiV4ik/Kaplya/releases/latest/download/Kaplya.dmg"><img src="docs/download-en.png" width="258" alt="Download Kaplya for macOS"></a>
  <br>
  <sub>macOS 26+ · Apple silicon (M1 or later) · <a href="https://github.com/UzenUPoZiTiV4ik/Kaplya/releases/latest">Release notes &amp; SHA-256</a></sub>
</p>

<p align="center">
  <a href="core/image_text.blood"><img src="docs/blood.png" width="32%" alt="Core written in Blood"></a>
  <a href="PROJECT.md"><img src="docs/speed.png" width="32%" alt="14-20 ms per screen capture on an Apple M5 after the first capture"></a>
</p>

**New in 1.1:** Select text right on a screenshot. Drag across the words and press **⌘C**. Opening the text panel or translating no longer changes your clipboard.

![Two lines selected directly on the original screenshot without opening a text panel.](docs/selection.png)

A local build takes about **9 MB** without language packs. The [Blood core](core/) handles [text selection](core/image_text.blood), frame geometry, and pixel-level drawing. Swift connects it to the macOS interface, screen capture, Apple Vision, Core Text, and Translation.

<details>
<summary>How fast is it?</summary>

On an Apple M5, capturing a 3420 × 2214 display took **14-20 ms** after the first capture (about 56 ms). Drawing seven shapes on a 2400 × 1500 image took **3-11 ms**. Recognizing text is a separate step: **0.25-0.4 seconds** for a 2000 × 1500 selection with the models ready. Timings vary by Mac and image.

</details>

Kaplya is a Mac menu bar app. It uses Apple Vision to recognize text and Apple Translation to translate it on your Mac. **Screenshots stay on your device.** Once you download the languages you need, translation works offline.

**The app interface is in Russian.** This guide includes the Russian button labels so you can follow along. You can change both translation languages independently of the interface.

## Install

1. [Download Kaplya.dmg](https://github.com/UzenUPoZiTiV4ik/Kaplya/releases/latest/download/Kaplya.dmg), open it, and drag **Kaplya** to **Applications**.
2. Launch Kaplya from Applications. Look for the **drop icon in the menu bar** near the clock. Kaplya doesn't appear in the Dock.
3. In **System Settings → Privacy & Security → Screen & System Audio Recording**, enable **Kaplya**. Quit and reopen the app.

> [!IMPORTANT]
> This release isn't signed with an Apple Developer ID or notarized by Apple. If macOS blocks the first launch because it can't verify the developer, open **System Settings → Privacy & Security** after trying to launch Kaplya. Find the message about Kaplya and choose **Open Anyway** only if you trust the download.

**To update**, click the drop icon and choose **Выйти** (Quit). Replace the old app in Applications, then reopen it. If macOS keeps asking for screen access even though it's enabled, remove the old Kaplya entry from the permissions list and add the new app.

## Take your first screenshot

Press **⌘E** and drag a rectangle around what you want to capture. On a multi-display setup, Kaplya captures the screen under your pointer. You can move or resize the selection before copying it.

- **Mark up the image.** Draw with the pen or highlighter, add arrows, rectangles, ellipses, or text, and adjust the color and stroke width.

![An arrow and a marker highlight a sentence next to the text panel.](docs/preview.png)

- **Copy text directly.** With no drawing tool active, drag across recognized text on the original screenshot and press **⌘C**. Double-click a word, triple-click a line, or press **⌘A** to select all recognized text. Hold **⌥ Option** to move the frame from anywhere inside it.
- **View all text.** Click the text recognition icon to open the panel. Viewing or translating text leaves your clipboard untouched until you press **⌘C** or click **Копировать** (Copy) in the panel.
- **Translate in place.** Click **Перевести** (Translate). Kaplya places the translation over the original text. Click **Оригинал** (Original) to switch back.
- **Share the result.** Press **Return** to copy the image with your edits, or **⌘S** to save a PNG.

![The same screenshot with an English passage translated into Russian, both on the image and in the text panel.](docs/translation.png)

**Kazakh → Russian (source build).** Click **Перевести** (Translate). If a short phrase is misidentified, pick **Казахский** (Kazakh) on the left. Click **Скачать язык · 217 МБ** once to download the Tesseract and KazRush models. Kaplya rereads the selection with the Kazakh alphabet and translates it locally. The [Blood core](core/kazakh.blood) translates repeated phrases once. Switching between the original and translation reuses the result for the current selection and language pair. Neither screenshots nor recognized text are uploaded.

By default, Kaplya translates Russian into English and other languages into Russian. Click the language names at the top of the panel to choose a different pair. If a language is missing, click **Скачать язык** (Download language) and follow the macOS prompt.

## Change the capture shortcut

Click the **drop icon → Сочетание клавиш…** (Keyboard Shortcut). Press the new combination, such as **⇧⌘E**, then click **Сохранить** (Save). It takes effect immediately and survives a restart.

<p align="center">
  <img src="docs/shortcut.png" width="406" alt="Capture shortcut editor showing Shift-Command-E">
</p>

- Use a key with **⌘ Command**, **⌥ Option**, or **⌃ Control**. You can also add **⇧ Shift** or use a function key (**F1-F20**) on its own.
- If macOS rejects the new shortcut, Kaplya keeps the previous one. You can always click **Сделать снимок** (Take Screenshot) in the menu.
- Press **Esc** to cancel. To restore the default, click **Вернуть ⌘E** (Restore ⌘E), then **Сохранить** (Save).

## Editor shortcuts

| Shortcut | Action |
|:---|:---|
| <kbd>⌘C</kbd> | Copy selected text, text from the open panel, or the image if neither applies |
| <kbd>Return</kbd> or double-click a blank spot inside the frame | Copy the image |
| <kbd>⌘S</kbd> | Save as PNG |
| <kbd>⌘Z</kbd> / <kbd>⇧⌘Z</kbd> | Undo / redo an edit |
| Hold <kbd>Shift</kbd> while drawing | Constrain an arrow or draw a square or circle |
| <kbd>Esc</kbd> | Close the screenshot editor |

<details>
<summary><strong>Build from source</strong></summary>

For a local build, use an Apple silicon Mac with Xcode, the macOS 26.4 SDK or later, and CMake (`brew install cmake`). You don't need developer tools to install the DMG.

```sh
git clone https://github.com/UzenUPoZiTiV4ik/Kaplya.git
cd Kaplya
./install.sh
```

The installer downloads Blood 0.0.24 and the Leptonica, Tesseract and llama.cpp sources, verifies their SHA-256 checksums, runs the core tests, builds Kaplya, and launches it from Applications. To update a local build, run `git pull --ff-only` and then `./install.sh` again.

The installer creates a local signing identity in `~/Library/Application Support/Kaplya Signing` so macOS can recognize subsequent builds. Keep this folder private.

The Swift app lives in [app/](app/) and the Blood drawing and selection engine in [core/](core/). See [PROJECT.md](PROJECT.md) (in Russian) for architecture, tests, and DMG packaging.

</details>
