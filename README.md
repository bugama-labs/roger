<p align="center">
  <img src="docs/roger.png" width="128" alt="Roger, a gray husky mascot">
</p>

# Roger

Roger is a small macOS app that fixes your grammar and translates text. A dog mascot sits on top of
all windows in the bottom-right corner of the screen. Select text in any app, double-click the dog,
and Roger replaces the text with a corrected, natural-sounding version.

## What is Roger?

Roger is a writing helper for people who write in a language that is not their first one. It lives
on your desktop as a small dog and works in every app: Slack, WhatsApp Web, Mail, Notes, a browser.

- **Fix:** corrects grammar, spelling and punctuation, and rewrites awkward phrases so they sound
  natural to a native speaker. It keeps your meaning, your tone and your language.
  "i wants to go to shop yesterday but it was closing" becomes
  "I wanted to go to the shop yesterday, but it was closed."
- **Translate:** translates text into a language you choose, in natural wording rather than
  word for word.
- **Transliteration:** Russian (or another language) typed in Latin letters becomes the proper
  script: `privet, kak dela` → Привет, как дела.
- **Always at hand:** the dog stays on top of all windows, including full-screen apps. It turns
  orange when Claude handles your text, thinks while it works, and shows a ✓ when the text is done.

Roger uses Claude through your Claude Code login. An offline mode uses only macOS built-in spell
checking and Apple's on-device translation.

## Install

Open Terminal and run one command:

```sh
bash <(gh api repos/yevgeniyo-ps/roger/contents/install.sh -H "Accept: application/vnd.github.raw")
```

It needs the [GitHub CLI](https://cli.github.com) logged in (`gh auth login`), because the repository
is private. If you already have a copy of the repository, run `./install.sh` in it instead.

The installer does everything else:

1. Checks for macOS 15 or later, and installs the Xcode Command Line Tools if they are missing.
2. Downloads the source to `~/code/roger`, or updates it if it is already there.
3. Offers to install [Claude Code](https://claude.com/claude-code) if it is missing. Roger uses it
   to fix and translate text; the Offline engine works without it.
4. Creates a local signing certificate, "Roger Local Signing", so that macOS keeps Roger's
   permissions after updates. It is used only to sign Roger and is not trusted for anything else.
5. Builds Roger, installs it to `/Applications`, adds it to the Services menu and starts it.
6. Opens System Settings → Privacy & Security → Accessibility.

**Your one step:** turn on Roger in that Accessibility list. Roger needs this to press ⌘C and ⌘V
for you when you double-click the dog. You do it only once.

If the installer had to install Claude Code, also run `claude` once in Terminal to log in.

To **update** Roger later, run the same command again.

## Optional settings

1. **Keyboard shortcuts (optional).** Roger adds "Fix with Roger" and "Translate with Roger" to the
   Services menu. To give them shortcuts, open System Settings → Keyboard → Keyboard Shortcuts →
   Services → Text.
2. **Offline translation (optional).** Download the languages you need in System Settings →
   General → Language & Region → Translation Languages.

## Use

| On the dog | Does |
|---|---|
| Double-click | Fixes the text you selected in the app you used last, in place |
| Single click | The dog says "Gav!" |
| Right-click | Opens or closes the window |
| Drag | Moves Roger |

In the window:

- **Fix** corrects grammar, spelling and punctuation and makes the text sound natural, in the
  text's own language. Russian written in Latin letters becomes Cyrillic (`dom` → дом).
- **Translate** translates into the language you pick. Use the ⚙︎ button to choose which languages
  appear in the list.
- **Enter** runs Fix or Translate; **Shift+Enter** adds a new line. The result is copied to the
  clipboard.

Other ways to fix text:

- **Services:** select text, then right-click → Services → Fix with Roger (or use your shortcut).
- **Chrome:** load `chrome-extension/` at `chrome://extensions` (Developer mode → Load unpacked) to
  add "Fix with Roger" to Chrome's right-click menu.

### Engines

Choose the engine in the menu-bar dog → Engine.

- **Claude** (default, orange dog): best quality. Your text is sent to Anthropic through Claude Code.
- **Offline** (gray dog): macOS spell checking and on-device Apple Translation. Nothing leaves your
  Mac, but Fix only corrects spelling. Languages that Apple cannot translate, such as Hebrew, fall
  back to Claude.

## Update

Run the install command again, or `./install.sh` in your copy of the repository.

## Uninstall

Run one command:

```sh
bash <(gh api repos/yevgeniyo-ps/roger/contents/uninstall.sh -H "Accept: application/vnd.github.raw")
```

Or run `./uninstall.sh` in your copy of the repository. It quits Roger, removes
`/Applications/Roger.app`, its Services menu items, its Accessibility permission, its settings and
its browser connection files. It asks before it deletes the signing certificate or the source folder.

If you loaded the Chrome extension, remove it at `chrome://extensions`.

## Credits

The dog is "Happy Dog" by Fabio from [LottieFiles](https://lottiefiles.com/free-animation/happy-dog-HdY65DrCR9),
used under the Lottie Simple License, and recolored for the offline engine.
