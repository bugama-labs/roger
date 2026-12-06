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

## Requirements

- macOS 15 or later (macOS 26 or later for the Liquid Glass look and offline translation)
- Xcode Command Line Tools, with Swift 6: `xcode-select --install`
- [Claude Code](https://claude.com/claude-code), installed and logged in. Roger runs the `claude`
  command with your existing login to fix and translate text. The Offline engine works without it.

## Install

```sh
git clone https://github.com/yevgeniyo-ps/roger.git ~/code/roger
cd ~/code/roger
./build.sh install
open /Applications/Roger.app
```

`./build.sh` builds `build/Roger.app`; `./build.sh install` also copies it to `/Applications`.

### Optional: keep permissions across updates

macOS ties the Accessibility permission to the app's signature. Without a signing identity, the
build is signed ad hoc, its signature changes on every build, and you must grant the permission
again after each update. To avoid that, create a local code-signing certificate once.
`build.sh` uses it automatically when it exists:

```sh
cd "$(mktemp -d)"
openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 3650 -nodes \
  -subj "/CN=Roger Local Signing" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "basicConstraints=critical,CA:false"
openssl pkcs12 -export -legacy -out roger.p12 -inkey key.pem -in cert.pem \
  -name "Roger Local Signing" -passout pass:roger-tmp
security import roger.p12 -k ~/Library/Keychains/login.keychain-db -P roger-tmp -T /usr/bin/codesign
rm -f key.pem roger.p12
```

Then run `./build.sh install` again. The certificate is only used to sign Roger; it is not marked as
trusted for anything. To remove it, delete "Roger Local Signing" in Keychain Access.

## First run

1. **Accessibility permission.** Double-clicking the dog presses ⌘C and ⌘V for you in the app you
   are using, which macOS only allows after you approve it. Select some text, double-click the dog,
   and turn on Roger in System Settings → Privacy & Security → Accessibility.
2. **Keyboard shortcuts (optional).** Roger adds "Fix with Roger" and "Translate with Roger" to the
   Services menu. To give them shortcuts, open System Settings → Keyboard → Keyboard Shortcuts →
   Services → Text.
3. **Offline translation (optional).** Download the languages you need in System Settings →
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

```sh
cd ~/code/roger
git pull
./build.sh install
```

Then quit Roger from the menu-bar dog and open it again.

## Uninstall

```sh
rm -rf /Applications/Roger.app
rm -f ~/Library/Application\ Support/Google/Chrome/NativeMessagingHosts/com.yevgeniy.roger.json
defaults delete com.yevgeniy.roger
```

Also remove Roger from System Settings → Privacy & Security → Accessibility, and the Chrome
extension from `chrome://extensions` if you loaded it.

## Credits

The dog is "Happy Dog" by Fabio from [LottieFiles](https://lottiefiles.com/free-animation/happy-dog-HdY65DrCR9),
used under the Lottie Simple License, and recolored for the offline engine.
