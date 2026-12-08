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

Needs macOS 15+ and [Claude Code](https://claude.com/claude-code). The Offline engine uses Apple
Intelligence (macOS 26) and is weaker than Claude; without Apple Intelligence it only fixes spelling.

## Use

| Do | Roger |
|---|---|
| Select text in any app | The dog appears next to it |
| Click the dog | Fix the selected text |
| Orange R in the menu bar → Engine | Claude, or Offline: Apple Intelligence on this Mac, no internet |

## Uninstall

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/bugama-labs/roger/main/uninstall.sh)
```

## License

[MIT](LICENSE). The dog animation (`Resources/mascot*.json`) is "Happy Dog" by Fabio from LottieFiles,
under the [Lottie Simple License](Resources/MASCOT-LICENSE.md).
