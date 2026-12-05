// Safe plain-text document with inline photo anchors. Stored notes stay portable text;
// photo positions use UTF-16 offsets, shared with NSString on iOS.
const OrbitNoteDocument = (() => {
  function read(root) {
    let text = "";
    const photos = [];
    function visit(node) {
      if (node.nodeType === Node.TEXT_NODE) {
        text += node.textContent;
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE && node.nodeType !== Node.DOCUMENT_FRAGMENT_NODE) return;
      if (node.matches?.("[data-photo-id]")) {
        photos.push({
          id: node.dataset.photoId,
          contentType: "image/jpeg",
          position: String(text.length),
          wrap: node.dataset.wrap || "inline",
        });
        return;
      }
      if (node.nodeName === "BR") {
        text += "\n";
        return;
      }
      const block = ["DIV", "P"].includes(node.nodeName) && node !== root;
      if (block && text && !text.endsWith("\n")) text += "\n";
      for (const child of node.childNodes) visit(child);
    }
    visit(root);
    // Chromium uses a final <div><br></div> as an empty paragraph/caret holder.
    // Its BR is a filler, so Return stores one newline rather than two.
    const last = root.lastChild;
    const emptyParagraph =
      ["DIV", "P"].includes(last?.nodeName) && last.childNodes.length === 1 && last.firstChild.nodeName === "BR";
    if ((emptyParagraph || (root.childNodes.length === 1 && last?.nodeName === "BR")) && text.endsWith("\n"))
      text = text.slice(0, -1);
    return { text, photos };
  }
  function figure(photo) {
    // IDs are validated before they become a local resource URL.
    if (!/^[0-9a-f-]{36}$/.test(photo.id)) return "";
    const wrap = ["left", "right"].includes(photo.wrap) ? photo.wrap : "inline";
    return `<figure contenteditable="false" tabindex="0" data-photo-id="${photo.id}" data-wrap="${wrap}" aria-label="Note photo. Backspace to remove."><img src="orbit://app/photos/${photo.id}.jpg" alt="Note photo" draggable="false" /><figcaption><button type="button" data-photo-action="copy" aria-label="Copy photo">Copy</button><button type="button" data-photo-action="inline" aria-label="Photo on its own line">Inline</button><button type="button" data-photo-action="left" aria-label="Wrap text to the right">Left</button><button type="button" data-photo-action="right" aria-label="Wrap text to the left">Right</button><button type="button" data-photo-action="delete" class="danger" aria-label="Remove photo">Remove</button></figcaption></figure>`;
  }
  function markup(text, photos) {
    text = text.replace(/^([ \t]*)([•◦▪]) /gm, (_, indentation) => {
      const depth = Math.floor(indentation.replace(/\t/g, "    ").length / 4);
      return indentation + (depth === 0 ? "•" : depth === 1 ? "◦" : "▪") + " ";
    });
    let result = "",
      offset = 0;
    [...photos]
      .sort((a, b) => Number(a.position ?? text.length) - Number(b.position ?? text.length))
      .forEach((photo) => {
        const position = Math.max(offset, Math.min(text.length, Number(photo.position ?? text.length) || 0));
        result += esc(text.slice(offset, position)) + figure(photo);
        offset = position;
      });
    return result + esc(text.slice(offset));
  }
  const UNCHECKED = "☐",
    CHECKED = "☑";
  /** Whether the character at `at` is a checklist box: the marker at the start of its line, before a space. */
  function isBox(text, at) {
    if (at < 0 || ![UNCHECKED, CHECKED].includes(text[at]) || text[at + 1] !== " ") return false;
    const start = text.lastIndexOf("\n", at - 1) + 1;
    return /^[ \t]*$/.test(text.slice(start, at));
  }
  const LIST_KINDS = {
    bullet: { test: /^[ \t]*[•◦▪-] /, marker: () => "• " },
    number: { test: /^[ \t]*\d+\. /, marker: (n) => `${n}. ` },
    check: { test: /^[ \t]*[☐☑] /, marker: () => UNCHECKED + " " },
  };
  /**
   * The formatting bar's lists: the selected lines become a bulleted, numbered or check list (replacing
   * any other list marker), or plain lines again when they all are that kind already. Each change is
   * an ordinary edit, so Ctrl+Z takes it back.
   */
  function toggleList(root, kind = "check") {
    const spec = LIST_KINDS[kind];
    root.focus();
    const value = read(root).text,
      offset = caret(root);
    const selection = getSelection();
    const end = selection.rangeCount ? offset + read(selection.getRangeAt(0).cloneContents()).text.length : offset;
    const start = value.lastIndexOf("\n", offset - 1) + 1;
    const last = value.indexOf("\n", Math.max(offset, end - 1));
    const lines = [];
    for (let position = start; position <= (last < 0 ? value.length : last); ) {
      const stop = value.indexOf("\n", position);
      lines.push({ position, line: value.slice(position, stop < 0 ? value.length : stop) });
      if (stop < 0) break;
      position = stop + 1;
    }
    const filled = lines.filter(({ line }) => line.trim());
    const remove = filled.length > 0 && filled.every(({ line }) => spec.test.test(line));
    const counted = lines.filter(({ line }) => line.trim() || lines.length === 1);
    let shift = 0;
    for (const { position, line } of [...lines].reverse()) {
      if (!line.trim() && lines.length > 1) continue;
      const marker = line.match(/^([ \t]*)((?:[•◦▪☐☑-]|\d+\.) )?/);
      const from = position + marker[1].length;
      const old = marker[2] || "";
      const next = remove ? "" : spec.marker(counted.findIndex((l) => l.position === position) + 1);
      select(root, from, from + old.length);
      document.execCommand("insertText", false, next);
      if (position === start) shift = next.length - old.length;
    }
    select(root, Math.max(start, offset + shift));
  }
  const toggleChecklist = (root) => toggleList(root, "check");
  function caret(root) {
    const selection = getSelection();
    if (!selection.rangeCount || !root.contains(selection.anchorNode)) return read(root).text.length;
    const range = selection.getRangeAt(0).cloneRange();
    range.selectNodeContents(root);
    const current = selection.getRangeAt(0);
    range.setEnd(current.startContainer, current.startOffset);
    return read(range.cloneContents()).text.length;
  }
  function select(root, start, end = start) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (node) =>
        node.parentElement.closest("[data-photo-id]") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
    });
    const nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    const starts = nodes.map((node) => {
      const prefix = document.createRange();
      prefix.selectNodeContents(root);
      prefix.setEnd(node, 0);
      return read(prefix.cloneContents()).text.length;
    });
    // Where two lines meet, an offset is both the end of one text node and the start of the next. A
    // selection's start (and a caret) belongs to the next line; its end stays on the line before, so
    // an edit never takes the line break with it.
    const point = (offset, later) => {
      const fits = nodes
        .map((node, i) => [node, starts[i]])
        .filter(([node, start]) => offset >= start && offset <= start + node.length);
      const [node, start] = (later ? fits.at(-1) : fits[0]) || [];
      return node ? [node, offset - start] : [root, root.childNodes.length];
    };
    const range = document.createRange();
    range.setStart(...point(start, true));
    range.setEnd(...point(end, start === end));
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }
  /**
   * Links in the note are drawn with a CSS highlight over the text itself, so the text being edited,
   * the caret and the editor's own undo are never touched. A click on one opens it.
   */
  const linkRanges = new WeakMap();
  function highlightLinks(root) {
    const found = [];
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (node) =>
        node.parentElement.closest("[data-photo-id]") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
    });
    while (walker.nextNode()) {
      const node = walker.currentNode;
      for (const link of OrbitLinks.find(node.data)) {
        const range = document.createRange();
        range.setStart(node, link.start);
        range.setEnd(node, link.end);
        found.push({ range, url: link.url });
      }
    }
    linkRanges.set(root, found);
    if (typeof Highlight === "function" && CSS.highlights)
      CSS.highlights.set("note-link", new Highlight(...found.map((link) => link.range)));
  }
  /**
   * Checklist boxes stay plain "☐"/"☑" characters in the text (so notes stay portable and sync to
   * iPhone); a highlight hides each one and the app's own round tick is laid over it, and a ticked
   * line's words are muted and struck through. Nothing in the text changes, so the caret and undo are
   * unaffected. The ticks don't take clicks: a click on one reaches the text and ticks the box.
   */
  function paintBoxes(root) {
    const boxes = [],
      doneLines = [];
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (node) =>
        node.parentElement.closest("[data-photo-id]") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
    });
    while (walker.nextNode()) {
      const node = walker.currentNode;
      for (let i = 0; i < node.data.length; i++) {
        const char = node.data[i];
        if ((char !== UNCHECKED && char !== CHECKED) || node.data[i + 1] !== " ") continue;
        const lineStart = node.data.lastIndexOf("\n", i - 1) + 1;
        if (!/^[ \t]*$/.test(node.data.slice(lineStart, i))) continue;
        const range = document.createRange();
        range.setStart(node, i);
        range.setEnd(node, i + 1);
        boxes.push({ range, done: char === CHECKED });
        if (char === CHECKED) {
          const stop = node.data.indexOf("\n", i);
          const words = document.createRange();
          words.setStart(node, i + 2);
          words.setEnd(node, stop < 0 ? node.data.length : stop);
          doneLines.push(words);
        }
      }
    }
    if (typeof Highlight === "function" && CSS.highlights) {
      CSS.highlights.set("note-box", new Highlight(...boxes.map((box) => box.range)));
      CSS.highlights.set("note-done", new Highlight(...doneLines));
    }
    const host = root.parentElement;
    if (!host) return;
    let layer = host.querySelector(":scope > .note-box-layer");
    if (!boxes.length) return layer?.remove();
    if (!layer) {
      layer = document.createElement("div");
      layer.className = "note-box-layer";
      layer.setAttribute("aria-hidden", "true");
      host.append(layer);
    }
    const origin = host.getBoundingClientRect();
    // Positions are set through the style object: the app's content policy ignores inline style text.
    layer.replaceChildren(
      ...boxes.flatMap(({ range, done }) => {
        const box = range.getBoundingClientRect();
        if (!box.height) return [];
        const size = Math.min(20, Math.max(14, box.height * 0.82));
        const tick = document.createElement("span");
        tick.className = `note-tick tick ${done ? "done" : ""}`;
        tick.innerHTML = '<i></i><svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
        Object.assign(tick.style, {
          left: `${box.left - origin.left + host.scrollLeft + (box.width - size) / 2}px`,
          top: `${box.top - origin.top + host.scrollTop + (box.height - size) / 2}px`,
          width: `${size}px`,
          height: `${size}px`,
        });
        return [tick];
      }),
    );
  }
  function linkAt(root, x, y) {
    for (const { range, url } of linkRanges.get(root) || [])
      for (const box of range.getClientRects())
        if (x >= box.left && x <= box.right && y >= box.top && y <= box.bottom) return url;
    return null;
  }
  function bind(root) {
    Object.defineProperty(root, "value", { get: () => read(root).text });
    highlightLinks(root);
    root.addEventListener("input", () => highlightLinks(root));
    // Ticks follow the text: after edits, and whenever the page's width changes the line wrapping.
    requestAnimationFrame(() => paintBoxes(root));
    root.addEventListener("input", () => paintBoxes(root));
    if (typeof ResizeObserver === "function") new ResizeObserver(() => paintBoxes(root)).observe(root);
    root.addEventListener("click", (event) => {
      if (event.button !== 0 || !getSelection().isCollapsed) return;
      const url = linkAt(root, event.clientX, event.clientY);
      if (!url) return;
      event.preventDefault();
      void window.orbit.openLink(url);
    });
    root.addEventListener("mousemove", (event) =>
      root.classList.toggle("over-link", !!linkAt(root, event.clientX, event.clientY)),
    );
    root.setSelectionRange = (start, end) => select(root, start, end);
    root.addEventListener("keydown", (event) => {
      if (event.isComposing || event.ctrlKey || event.metaKey || event.altKey) return;
      const selectedPhoto = root.querySelector("figure.photo-selected");
      if (selectedPhoto && ["Backspace", "Delete"].includes(event.key)) {
        event.preventDefault();
        removePhoto(selectedPhoto);
        return;
      }
      if (event.key !== "Tab" && event.key !== "Enter") return;
      const value = read(root).text,
        offset = caret(root);
      const start = value.lastIndexOf("\n", offset - 1) + 1;
      const prefix = value.slice(start, offset);
      if (event.key === "Tab") {
        event.preventDefault();
        const selection = getSelection();
        const end = offset + read(selection.getRangeAt(0).cloneContents()).text.length;
        const last = value.indexOf("\n", Math.max(offset, end - 1));
        const stop = last < 0 ? value.length : last;
        let position = start;
        const changes = value
          .slice(start, stop)
          .split("\n")
          .map((line) => {
            const size = event.shiftKey ? line.match(/^( {1,4}|\t)/)?.[0].length || 0 : 0;
            const change = { position, size, text: event.shiftKey ? "" : "    ", line };
            position += line.length + 1;
            return change;
          });
        // Change prefixes individually so indenting a line never replaces its inline photos.
        for (const change of [...changes].reverse()) {
          select(root, change.position, change.position + change.size);
          document.execCommand("insertText", false, change.text);
          const prefix = change.line.match(/^([ \t]*)([•◦▪-]) /);
          if (prefix) {
            const indentation = event.shiftKey ? prefix[1].slice(change.size) : "    " + prefix[1];
            const depth = Math.floor(indentation.replace(/\t/g, "    ").length / 4);
            const marker = depth === 0 ? "•" : depth === 1 ? "◦" : "▪";
            const offset = change.position + indentation.length;
            select(root, offset, offset + 1);
            document.execCommand("insertText", false, marker);
          }
        }
        const shifted = (point) =>
          point +
          changes
            .filter((change) => change.position <= point)
            .reduce((sum, change) => sum + change.text.length - change.size, 0);
        select(root, Math.max(start, shifted(offset)), Math.max(start, shifted(end)));
      } else {
        event.preventDefault();
        const match = prefix.match(/^([ \t]*)([•◦▪☐☑-]|\d+\.) /);
        if (match && prefix === match[0]) {
          // Return on an empty list line ends the list. The line is rewritten from the break before it,
          // so it stays a real line the caret can sit on (clearing only the marker left an empty block
          // the caret skipped, and the next words joined the line above).
          select(root, Math.max(0, start - 1), offset);
          document.execCommand("insertText", false, start > 0 ? "\n" : "");
        } else {
          // Checklists carry on with an empty box; numbered lists count up.
          const marker = match
            ? /\d/.test(match[2])
              ? `${parseInt(match[2], 10) + 1}.`
              : match[2] === CHECKED
                ? UNCHECKED
                : match[2]
            : "";
          document.execCommand("insertText", false, "\n" + (match ? match[1] + marker + " " : ""));
        }
      }
    });
    root.addEventListener("beforeinput", (event) => {
      if (event.isComposing || event.inputType !== "insertText" || event.data !== " ") return;
      const offset = caret(root),
        value = read(root).text;
      const start = value.lastIndexOf("\n", offset - 1) + 1;
      const typed = value.slice(start, offset);
      // "[] " or "[ ] " at the start of a line starts a checklist.
      const box = typed.match(/\[ ?\]$/);
      if (box && /^[ \t]*\[ ?\]$/.test(typed)) {
        event.preventDefault();
        select(root, offset - box[0].length, offset);
        document.execCommand("insertText", false, UNCHECKED + " ");
        return;
      }
      if (!/^[ \t]*-$/.test(typed)) return;
      event.preventDefault();
      select(root, offset - 1, offset);
      document.execCommand("insertText", false, "• ");
    });
    // A click on a line's box ticks it (or unticks it); Ctrl+Z takes it back.
    root.addEventListener("click", (event) => {
      const offset = caret(root),
        value = read(root).text;
      for (const at of [offset, offset - 1]) {
        if (!isBox(value, at)) continue;
        select(root, at, at + 1);
        const rect = getSelection().getRangeAt(0).getBoundingClientRect();
        const inside =
          event.clientX >= rect.left - 4 &&
          event.clientX <= rect.right + 4 &&
          event.clientY >= rect.top - 4 &&
          event.clientY <= rect.bottom + 4;
        if (inside) {
          document.execCommand("insertText", false, value[at] === CHECKED ? UNCHECKED : CHECKED);
          select(root, at + 2, at + 2);
          return;
        }
        select(root, offset, offset);
      }
    });
    root.addEventListener("click", (event) => {
      root.querySelectorAll("figure.photo-selected").forEach((photo) => photo.classList.remove("photo-selected"));
      const photo = event.target.closest("[data-photo-id]");
      if (!photo) return;
      photo.classList.add("photo-selected");
      const action = event.target.closest("[data-photo-action]")?.dataset.photoAction;
      if (action === "copy") void api.copyNotePhoto(photo.dataset.photoId).catch((error) => showNotice(error.message));
      else if (action === "delete") removePhoto(photo);
      else if (action) {
        photo.dataset.wrap = action;
        root.dispatchEvent(new Event("input", { bubbles: true }));
      } else photo.focus();
    });
    root.addEventListener("input", () => {
      notePhotoDraft = read(root).photos;
    });
  }
  /** Removes a photo (Remove, or Backspace/Delete while it is selected); Ctrl+Z brings it back. */
  function removePhoto(photo) {
    const root = photo.closest("[contenteditable=true]");
    // Focus first: focusing the text moves the selection to the caret, which deleted a character instead.
    root.focus();
    const range = document.createRange();
    range.selectNode(photo);
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    const before = read(root).text;
    const at = Number(read(root).photos.find((p) => p.id === photo.dataset.photoId)?.position ?? before.length);
    document.execCommand("delete");
    if (photo.isConnected) {
      photo.remove();
      root.dispatchEvent(new Event("input", { bubbles: true }));
    }
    // Chromium treats the photo as its own paragraph and joins the lines around it when it goes;
    // put back the line break (or any other text) it took, so only the photo disappears.
    const lost = before.length - read(root).text.length;
    if (lost > 0) {
      select(root, at - lost, at - lost);
      document.execCommand("insertText", false, before.slice(at - lost, at));
    }
  }
  return { read, markup, bind, figure, toggleList, toggleChecklist, isBox };
})();
