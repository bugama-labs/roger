<p align="center">
  <img src="docs/roger.png" width="128" alt="Roger, an orange dog mascot">
</p>

# Roger

A dog on your Mac that fixes your grammar. Select text in any app, double-click the dog, and the
text is replaced with a correct, natural-sounding version. It also translates.

## Install

```sh
bash <(gh api repos/yevgeniyo-ps/roger/contents/install.sh -H "Accept: application/vnd.github.raw")
```

Then turn on Roger in the Accessibility settings window that opens. Run the same command to update.

Needs macOS 15+, [GitHub CLI](https://cli.github.com) and [Claude Code](https://claude.com/claude-code).

## Use

| Dog | Action |
|---|---|
| Double-click | Fix selected text |
| Right-click | Opens a speech bubble above the dog with two tabs: **Fix** (paste text, get it corrected) and **Translate** (pick a language). Right-click again to close it. |
| Click | Gav! |
| Drag | Move |

## Uninstall

```sh
bash <(gh api repos/yevgeniyo-ps/roger/contents/uninstall.sh -H "Accept: application/vnd.github.raw")
```

---

Mascot: "Happy Dog" by Fabio, [LottieFiles](https://lottiefiles.com/free-animation/happy-dog-HdY65DrCR9) (Lottie Simple License).
