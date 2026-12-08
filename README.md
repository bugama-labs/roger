# Roger

Your Claude, right here on your Mac. Roger is a small dog that appears next to the text you select
in any app and fixes it with one click. Ask it anything from the orange dot in the menu bar. No browser tab, no
terminal, no coding session.

## Ask Claude anything

Click the orange dot in the menu bar and choose **Chat with Claude**: a quick question, a word, an email
reply. Past chats are in the clock menu.

<p align="center">
  <img src="docs/chat.png" width="760" alt="A chat with Claude">
</p>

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
| Orange dot in the menu bar → Chat with Claude | Open or close the chat |
| Orange dot → Engine | Claude, or Offline: the macOS spelling and grammar checker |

## Uninstall

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/bugama-labs/roger/main/uninstall.sh)
```

## License

[MIT](LICENSE). The dog animation (`Resources/mascot*.json`) is "Happy Dog" by Fabio from LottieFiles,
under the [Lottie Simple License](Resources/MASCOT-LICENSE.md).
