// Adds "Fix with Roger" to Chrome's context menu. The selected text goes to the Roger
// app through native messaging (host "com.yevgeniy.roger", registered by Roger on launch), and
// the result replaces the selection, or goes to the clipboard when the text is not editable.

const HOST = "com.yevgeniy.roger";

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    // A single item shows at the top level with the extension icon, not in a submenu.
    chrome.contextMenus.create({ id: "fix", title: "Fix with Roger", contexts: ["selection"] });
  });
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (!tab?.id) return;
  const target = { tabId: tab.id, frameIds: [info.frameId ?? 0] };
  try {
    // info.selectionText collapses line breaks, so read the real selection from the page.
    const [{ result: text }] = await chrome.scripting.executeScript({ target, func: readSelection });
    if (!text?.trim()) return;

    const reply = await chrome.runtime.sendNativeMessage(HOST, { mode: info.menuItemId, text });
    if (reply?.error) throw new Error(reply.error);

    const [{ result: replaced }] = await chrome.scripting.executeScript({
      target, func: replaceSelection, args: [reply.text],
    });
    if (!replaced) {
      await chrome.runtime.sendNativeMessage(HOST, { mode: "copy", text: reply.text });
      await chrome.scripting.executeScript({ target, func: toast, args: ["Roger: result copied to clipboard"] });
    }
  } catch (err) {
    const message = String(err?.message ?? err).includes("native messaging host not found")
      ? "Roger: open the Roger app once so Chrome can find it"
      : `Roger: ${err?.message ?? err}`;
    await chrome.scripting.executeScript({ target, func: toast, args: [message] }).catch(() => {});
  }
});

// --- Functions below run inside the page ---

// The page can lose the selection while Roger works (Slack's editor collapses it), so remember
// exactly what was selected and restore it before inserting the result.
function readSelection() {
  const el = document.activeElement;
  if (el && (el.tagName === "TEXTAREA" || el.tagName === "INPUT") && el.selectionStart !== el.selectionEnd) {
    window.__roger = { el, start: el.selectionStart, end: el.selectionEnd };
    return el.value.slice(el.selectionStart, el.selectionEnd);
  }
  const selection = window.getSelection();
  window.__roger = selection?.rangeCount ? { el, range: selection.getRangeAt(0).cloneRange() } : null;
  return selection?.toString() ?? "";
}

function replaceSelection(text) {
  const saved = window.__roger;
  window.__roger = null;
  const el = saved?.el ?? document.activeElement;
  if (el && (el.tagName === "TEXTAREA" || el.tagName === "INPUT") && !el.readOnly) {
    el.focus();
    const start = saved?.start ?? el.selectionStart, end = saved?.end ?? el.selectionEnd;
    el.setRangeText(text, start, end, "end");
    el.dispatchEvent(new Event("input", { bubbles: true }));
    return true;
  }
  // Rich editors such as Slack's are contenteditable; insertText keeps their undo history.
  if (el?.isContentEditable) {
    el.focus();
    if (saved?.range) {
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(saved.range);
    }
    return document.execCommand("insertText", false, text);
  }
  return false;
}

function toast(message) {
  const box = document.createElement("div");
  box.textContent = message;
  Object.assign(box.style, {
    position: "fixed", right: "16px", bottom: "16px", zIndex: 2147483647,
    padding: "10px 14px", borderRadius: "10px", font: "13px -apple-system, system-ui, sans-serif",
    color: "#fff", background: "rgba(40, 40, 48, 0.92)", boxShadow: "0 4px 16px rgba(0,0,0,.3)",
  });
  document.body.appendChild(box);
  setTimeout(() => box.remove(), 4000);
}
