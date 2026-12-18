# Roger

Roger fixes your writing in any app. Select text, and a small dog appears next to it. Click the
dog, and Claude rewrites the text so it is correct and sounds natural. No copying, no browser tab,
no terminal.

## Fix grammar in any app

Select text with the mouse, ⌘A or Shift+arrows, and the dog appears next to it. Click the dog, and
the text is replaced with a correct, natural-sounding version. The dog goes away when you click
elsewhere, type or scroll.

<p align="center">
  <img src="docs/demo.png" width="760" alt="Select text, click the dog, and the text is fixed">
</p>

## Install

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/bugama-labs/roger/main/install.sh)
```

Then turn on Roger in the Accessibility settings window that opens. Run the same command to update.

Needs macOS 15+ and [Claude Code](https://claude.com/claude-code).

## Use

| Do | Roger |
|---|---|
| Select text in any app | The dog appears next to it |
| Click the dog | Fix the selected text |
| Triple-click the dog | Translate the selected text to Hebrew (Claude engine) |
| Paw icon in the menu bar → Engine | Claude, or Offline: Apple Intelligence on this Mac, no internet |

## Offline, without Claude

The Offline engine fixes text on your Mac, with no internet and no Claude. It uses Apple
Intelligence, Apple's on-device model. It is weaker than Claude, so use Claude for important texts.

To set it up:

1. Use a Mac with Apple silicon (M1 or later) and macOS 26.
2. Open **System Settings → Apple Intelligence & Siri** and turn on **Apple Intelligence**.
3. Wait until the model is downloaded. The status shows under the switch. It needs several GB of free
   disk space, and macOS can wait until the Mac is on Wi-Fi and power.
4. Click the paw icon in the menu bar and choose **Engine → Offline (Apple Intelligence)**.

Without Apple Intelligence, the Offline engine only fixes spelling, with the macOS spell checker.
The same happens for languages that Apple Intelligence does not support, such as Russian. The
dog's tooltip tells you when only the spelling was fixed.

The spell checker uses the languages in **System Settings → Keyboard → Text Input → Edit… →
Spelling**. Keep **Automatic by Language**, or choose **Set Up…** to add languages.

## Uninstall

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/bugama-labs/roger/main/uninstall.sh)
```

## License

[MIT](LICENSE). The dog animation (`Resources/mascot*.json`) is "Happy Dog" by Fabio from LottieFiles,
under the [Lottie Simple License](Resources/MASCOT-LICENSE.md).
