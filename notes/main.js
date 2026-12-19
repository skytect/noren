// The notes panel's page (Sources/Noren/Notes): a CodeMirror 6 editor with full Vim keys,
// pinned Neovim-style statusline, native macOS clipboard bridge, and a Vim-navigable notes list.
// noren owns the notes; this page shows what noren sends (`noren.receive`) and posts back what the
// person does (`webkit.messageHandlers.noren`). Every note noren sends carries a `doc` number,
// echoed on every change, so a change typed into one note is never saved to the note shown after it.
import {
  defaultKeymap,
  deleteCharBackward,
  history,
  historyKeymap,
  indentWithTab,
  redo,
  selectAll,
  undo,
} from "@codemirror/commands";
import { bracketMatching, indentOnInput } from "@codemirror/language";
import { highlightSelectionMatches } from "@codemirror/search";
import { Compartment, EditorState } from "@codemirror/state";
import {
  EditorView,
  drawSelection,
  highlightActiveLine,
  highlightActiveLineGutter,
  keymap,
  lineNumbers,
  rectangularSelection,
} from "@codemirror/view";
import { Vim, getCM, vim } from "@replit/codemirror-vim";

// MARK: Pure Vim helpers (exported for unit tests)

export const defaultPrefs = Object.freeze({
  number: false,
  relativenumber: false,
  wrap: true,
  tabstop: 2,
  clipboard: "unnamedplus",
});

const prefsStorageKey = "noren.notes.vimPrefs.v1";

/**
 * Parses a Vim `:set ...` argument string and returns the updated preferences + status message.
 * Supports: number/nu, relativenumber/rnu, wrap, tabstop/ts=N, clipboard/cb=..., with `no` prefix
 * and `!` toggle suffix.
 */
export function parseSetArgs(argString, current) {
  const next = { ...defaultPrefs, ...current };
  const tokens = (argString || "").trim().split(/\s+/).filter(Boolean);
  if (tokens.length === 0) {
    const summary = [
      next.number ? "number" : "nonumber",
      next.relativenumber ? "relativenumber" : "norelativenumber",
      next.wrap ? "wrap" : "nowrap",
      `tabstop=${next.tabstop}`,
      `clipboard=${next.clipboard}`,
    ].join("  ");
    return { prefs: next, message: summary, error: null };
  }

  const boolAliases = {
    nu: "number",
    number: "number",
    rnu: "relativenumber",
    relativenumber: "relativenumber",
    wrap: "wrap",
  };

  const messages = [];
  for (const raw of tokens) {
    const eq = raw.indexOf("=");
    if (eq !== -1) {
      const name = raw.slice(0, eq).toLowerCase();
      const val = raw.slice(eq + 1);
      if (name === "ts" || name === "tabstop" || name === "sw" || name === "shiftwidth") {
        const n = Number.parseInt(val, 10);
        if (!Number.isInteger(n) || n < 1 || n > 16) {
          return { prefs: current, message: null, error: `E474: Invalid argument: ${raw}` };
        }
        next.tabstop = n;
        messages.push(`tabstop=${n}`);
      } else if (name === "cb" || name === "clipboard") {
        if (val !== "" && val !== "unnamedplus" && val !== "unnamed") {
          return { prefs: current, message: null, error: `E474: Invalid argument: ${raw}` };
        }
        next.clipboard = val;
        messages.push(`clipboard=${val || '""'}`);
      } else {
        return { prefs: current, message: null, error: `E518: Unknown option: ${name}` };
      }
      continue;
    }

    const lower = raw.toLowerCase();
    const isToggle = lower.endsWith("!");
    const isQuery = lower.endsWith("?");
    const stripped = isToggle || isQuery ? lower.slice(0, -1) : lower;

    if (isQuery) {
      if (stripped in boolAliases) {
        const key = boolAliases[stripped];
        messages.push(next[key] ? key : `no${key}`);
        continue;
      }
      if (stripped === "ts" || stripped === "tabstop") {
        messages.push(`tabstop=${next.tabstop}`);
        continue;
      }
      if (stripped === "cb" || stripped === "clipboard") {
        messages.push(`clipboard=${next.clipboard}`);
        continue;
      }
      return { prefs: current, message: null, error: `E518: Unknown option: ${stripped}` };
    }

    if (stripped.startsWith("no") && stripped.slice(2) in boolAliases) {
      const key = boolAliases[stripped.slice(2)];
      next[key] = false;
      messages.push(`no${key}`);
      continue;
    }
    if (stripped in boolAliases) {
      const key = boolAliases[stripped];
      next[key] = isToggle ? !next[key] : true;
      messages.push(next[key] ? key : `no${key}`);
      continue;
    }
    return { prefs: current, message: null, error: `E518: Unknown option: ${raw}` };
  }

  return { prefs: next, message: messages.join("  "), error: null };
}

/** Formats a gutter line number for absolute, relative, or hybrid-relative line numbering. */
export function formatLineNumber(lineNo, activeLine, prefs) {
  if (prefs.relativenumber) {
    if (lineNo === activeLine) return prefs.number ? String(lineNo) : "0";
    return String(Math.abs(lineNo - activeLine));
  }
  return String(lineNo);
}

/** Normalizes `@replit/codemirror-vim` mode/subMode into `{ id, label }` for the statusline. */
export function normalizeVimMode(mode, subMode, insertModeReturn = false) {
  const m = (mode || "normal").toLowerCase();
  if (m === "insert") {
    return { id: "insert", label: insertModeReturn ? "INSERT (C-O)" : "INSERT" };
  }
  if (m === "replace") {
    return { id: "replace", label: "REPLACE" };
  }
  if (m === "visual") {
    if (subMode === "linewise") return { id: "visual-line", label: "V-LINE" };
    if (subMode === "blockwise") return { id: "visual-block", label: "V-BLOCK" };
    return { id: "visual", label: "VISUAL" };
  }
  return { id: "normal", label: "NORMAL" };
}

/** Returns 1-indexed `"Ln:Col"` for a CodeMirror document and head offset. */
export function formatStatusPos(doc, head) {
  const clamped = Math.max(0, Math.min(head, doc.length));
  const line = doc.lineAt(clamped);
  return `${line.number}:${clamped - line.from + 1}`;
}

/** Cleans pending Vim key buffer text for display on the right of the statusline. */
export function formatPendingKeys(status) {
  if (!status) return "";
  return String(status).slice(-12);
}

/** Whether a yank/delete/change into `registerName` should sync to the macOS pasteboard. */
export function shouldSyncToClipboard(registerName, clipboardPref) {
  if (registerName === "_") return false;
  if (registerName === "+" || registerName === "*") return true;
  return clipboardPref === "unnamedplus" || clipboardPref === "unnamed";
}

export function matchesNote(note, query) {
  const q = (query || "").toLowerCase();
  return !q || note.title.toLowerCase().includes(q) || note.text.toLowerCase().includes(q);
}

export function formatAge(iso, nowMs = Date.now()) {
  const minutes = Math.round((nowMs - Date.parse(iso)) / 60000);
  if (minutes < 1) return "now";
  if (minutes < 60) return `${minutes}m`;
  if (minutes < 60 * 24) return `${Math.round(minutes / 60)}h`;
  return `${Math.round(minutes / 60 / 24)}d`;
}

/**
 * Pure Vim-style keyboard controller for the notes list view.
 * Supports: j/k, ArrowDown/ArrowUp, gg, G, Ctrl-d/Ctrl-u, Enter/l, o, p, /, dd, Esc/q.
 */
export function handleListKey(state, event, pageStep = 8) {
  const { shown, selected, pendingKey } = state;
  const count = shown.length;
  const note = shown[selected] || null;
  const key = event.key;
  const ctrl = !!event.ctrlKey;

  if (ctrl && key === "d") {
    return {
      handled: true,
      selected: count ? Math.min(selected + pageStep, count - 1) : 0,
      pendingKey: null,
      action: null,
    };
  }
  if (ctrl && key === "u") {
    return {
      handled: true,
      selected: count ? Math.max(selected - pageStep, 0) : 0,
      pendingKey: null,
      action: null,
    };
  }

  if (key === "g" && !ctrl) {
    if (pendingKey === "g") {
      return { handled: true, selected: 0, pendingKey: null, action: null };
    }
    return { handled: true, selected, pendingKey: "g", action: null };
  }

  if (key === "d" && !ctrl && note && !note.scratch) {
    if (pendingKey === "d") {
      return { handled: true, selected, pendingKey: null, action: { type: "confirmTrash", note } };
    }
    return { handled: true, selected, pendingKey: "d", action: null };
  }

  if (key === "G" && !ctrl) {
    return { handled: true, selected: Math.max(0, count - 1), pendingKey: null, action: null };
  }
  if (key === "j" || key === "ArrowDown") {
    return {
      handled: true,
      selected: count ? Math.min(selected + 1, count - 1) : 0,
      pendingKey: null,
      action: null,
    };
  }
  if (key === "k" || key === "ArrowUp") {
    return {
      handled: true,
      selected: count ? Math.max(selected - 1, 0) : 0,
      pendingKey: null,
      action: null,
    };
  }
  if ((key === "Enter" || key === "l") && note) {
    return { handled: true, selected, pendingKey: null, action: { type: "open", note } };
  }
  if (key === "o") {
    return { handled: true, selected, pendingKey: null, action: { type: "new" } };
  }
  if (key === "p" && note && !note.scratch) {
    return { handled: true, selected, pendingKey: null, action: { type: "pin", id: note.id } };
  }
  if (key === "/") {
    return { handled: true, selected, pendingKey: null, action: { type: "search" } };
  }
  if (key === "Escape" || key === "q") {
    return { handled: true, selected, pendingKey: null, action: { type: "back" } };
  }
  return { handled: false, selected, pendingKey: null, action: null };
}

// MARK: Browser / WKWebView runtime

function loadPrefs() {
  try {
    const raw = window.localStorage.getItem(prefsStorageKey);
    if (!raw) return { ...defaultPrefs };
    const parsed = JSON.parse(raw);
    return { ...defaultPrefs, ...parsed };
  } catch {
    return { ...defaultPrefs };
  }
}

function savePrefs(prefs) {
  try {
    window.localStorage.setItem(prefsStorageKey, JSON.stringify(prefs));
  } catch {
    // Ignore storage failures in restricted contexts
  }
}

function mountApp() {
  const post = (message) => window.webkit?.messageHandlers?.noren?.postMessage(message);

  // Notes save this long after typing stops, and at once on :w and when the panel hides
  const saveDelay = 300;

  const editorPane = document.getElementById("editor");
  const editorHost = document.getElementById("editor-host");
  const scratchBanner = document.getElementById("scratch-banner");
  const modePill = document.getElementById("mode-pill");
  const statusMsg = document.getElementById("status-msg");
  const statusKeys = document.getElementById("status-keys");
  const statusPos = document.getElementById("status-pos");
  const listPane = document.getElementById("list");
  const search = document.getElementById("search");
  const rows = document.getElementById("rows");
  const bar = document.getElementById("bar");

  let prefs = loadPrefs();
  let doc = 0;
  let activeNoteKey = "";
  let saveTimer = null;
  let noticeTimer = null;
  let notes = [];
  let shown = [];
  let selected = 0;
  let pendingListKey = null;
  let confirming = null;
  let nativeClipboard = "";
  let currentMode = { id: "normal", label: "NORMAL" };
  let transientNotice = "";
  const cursorByNote = new Map();

  // Dynamic CodeMirror compartments for live `:set` toggles
  const gutterCompartment = new Compartment();
  const wrapCompartment = new Compartment();
  const tabSizeCompartment = new Compartment();

  function buildGutterExtension() {
    if (!prefs.number && !prefs.relativenumber) return [];
    return [
      lineNumbers({
        formatNumber: (lineNo, state) => {
          const activeLine = state.doc.lineAt(state.selection.main.head).number;
          return formatLineNumber(lineNo, activeLine, prefs);
        },
      }),
      highlightActiveLineGutter(),
    ];
  }

  function buildWrapExtension() {
    return prefs.wrap ? EditorView.lineWrapping : [];
  }

  function buildTabSizeExtension() {
    return EditorState.tabSize.of(prefs.tabstop);
  }

  // MARK: Native clipboard bridge for Vim registers (`unnamedplus`, `"+`, `"*`)

  function installClipboardBridge() {
    const controller = Vim.getRegisterController();
    if (controller && !controller._norenPatched) {
      const originalPushText = controller.pushText.bind(controller);
      controller.pushText = (registerName, operator, text, linewise, blockwise) => {
        originalPushText(registerName, operator, text, linewise, blockwise);
        if (typeof text === "string" && shouldSyncToClipboard(registerName, prefs.clipboard)) {
          nativeClipboard = text;
          post({ type: "clipboard", text });
        }
      };
      controller._norenPatched = true;
    }

    // WKWebView on file:// blocks navigator.clipboard; provide a native-backed shim so `"+y`/`"+p` work
    const shim = {
      writeText(text) {
        nativeClipboard = String(text ?? "");
        post({ type: "clipboard", text: nativeClipboard });
        return Promise.resolve();
      },
      readText() {
        return Promise.resolve(nativeClipboard);
      },
    };
    try {
      Object.defineProperty(navigator, "clipboard", {
        value: shim,
        configurable: true,
      });
    } catch {
      // Fallback if navigator.clipboard is non-configurable
    }
  }

  function receiveNativeClipboard(text) {
    nativeClipboard = String(text ?? "");
    const controller = Vim.getRegisterController();
    if (!controller) return;
    const linewise = nativeClipboard.endsWith("\n");
    controller.getRegister("+").setText(nativeClipboard, linewise, false);
    controller.getRegister("*").setText(nativeClipboard, linewise, false);
    if (prefs.clipboard === "unnamedplus" || prefs.clipboard === "unnamed") {
      controller.unnamedRegister.setText(nativeClipboard, linewise, false);
    }
  }

  // MARK: Statusline

  function showNotice(text, durationMs = 2400) {
    clearTimeout(noticeTimer);
    transientNotice = text || "";
    renderStatusline();
    if (transientNotice && durationMs > 0) {
      noticeTimer = setTimeout(() => {
        transientNotice = "";
        renderStatusline();
      }, durationMs);
    }
  }

  function renderStatusline() {
    editorPane.dataset.mode = currentMode.id;
    modePill.textContent = currentMode.label;

    const cm = getCM(editor);
    const vimState = cm?.state?.vim;
    const macro = Vim.getVimGlobalState_?.()?.macroModeState;

    if (macro?.isRecording && macro.latestRegister) {
      statusMsg.textContent = `recording @${macro.latestRegister}`;
      statusMsg.className = "recording";
    } else if (transientNotice) {
      statusMsg.textContent = transientNotice;
      statusMsg.className = "notice";
    } else {
      statusMsg.textContent = "";
      statusMsg.className = "";
    }

    statusKeys.textContent = formatPendingKeys(vimState?.status);
    statusPos.textContent = formatStatusPos(editor.state.doc, editor.state.selection.main.head);
  }

  // MARK: Editor state creation & Vim wiring

  function createEditorState(text, anchor = 0) {
    const safeAnchor = Math.max(0, Math.min(anchor, text.length));
    return EditorState.create({
      doc: text,
      selection: { anchor: safeAnchor },
      extensions: [
        vim({ status: false }),
        history(),
        drawSelection(),
        rectangularSelection(),
        highlightActiveLine(),
        highlightSelectionMatches(),
        bracketMatching(),
        indentOnInput(),
        gutterCompartment.of(buildGutterExtension()),
        wrapCompartment.of(buildWrapExtension()),
        tabSizeCompartment.of(buildTabSizeExtension()),
        keymap.of([
          indentWithTab,
          { key: "Ctrl-h", run: deleteCharBackward },
          ...defaultKeymap,
          ...historyKeymap,
        ]),
        EditorView.updateListener.of((update) => {
          if (update.docChanged) scheduleSave();
          if (update.selectionSet || update.docChanged) {
            if (activeNoteKey) cursorByNote.set(activeNoteKey, update.state.selection.main.head);
            renderStatusline();
            // Refresh hybrid relative line numbers when active line changes
            if (prefs.relativenumber && update.selectionSet) {
              const prevLine = update.startState.doc.lineAt(
                update.startState.selection.main.head,
              ).number;
              const nextLine = update.state.doc.lineAt(update.state.selection.main.head).number;
              if (prevLine !== nextLine) {
                editor.dispatch({ effects: gutterCompartment.reconfigure(buildGutterExtension()) });
              }
            }
          }
        }),
      ],
    });
  }

  const editor = new EditorView({
    parent: editorHost,
    state: createEditorState(""),
  });

  function attachVimListeners() {
    const cm = getCM(editor);
    if (!cm) return;
    cm.on("vim-mode-change", (event) => {
      currentMode = normalizeVimMode(
        event?.mode,
        event?.subMode,
        !!cm.state?.vim?.insertModeReturn,
      );
      renderStatusline();
    });
    cm.on("vim-keypress", () => {
      renderStatusline();
    });
    cm.on("vim-command-done", () => {
      renderStatusline();
    });
  }

  installClipboardBridge();
  attachVimListeners();

  function applyPrefs(nextPrefs) {
    prefs = nextPrefs;
    savePrefs(prefs);
    editor.dispatch({
      effects: [
        gutterCompartment.reconfigure(buildGutterExtension()),
        wrapCompartment.reconfigure(buildWrapExtension()),
        tabSizeCompartment.reconfigure(buildTabSizeExtension()),
      ],
    });
  }

  // MARK: Persistence

  function scheduleSave() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(save, saveDelay);
  }

  function save() {
    clearTimeout(saveTimer);
    saveTimer = null;
    post({ type: "changed", doc, text: editor.state.doc.toString() });
  }

  function showBar(text) {
    bar.textContent = text;
    bar.hidden = !text;
  }

  // Asks before something that cannot be undone here; y goes ahead, anything else does not
  function ask(question, then) {
    confirming = then;
    showBar(question + "  y/n");
  }

  function showEditor() {
    listPane.hidden = true;
    editorPane.hidden = false;
    editor.focus();
    renderStatusline();
  }

  // MARK: Ex commands & Vim normal actions

  const exCommands = {
    write: [
      "w",
      () => {
        save();
        showNotice("Written");
      },
    ],
    quit: ["q", () => (save(), post({ type: "hide" }))],
    qall: ["qa", () => (save(), post({ type: "hide" }))],
    wq: ["wq", () => (save(), post({ type: "hide" }))],
    xit: ["x", () => (save(), post({ type: "hide" }))],
    ls: ["ls", () => (save(), post({ type: "list" }))],
    edit: ["e", () => (save(), post({ type: "list" }))],
    new: ["new", () => (save(), post({ type: "new" }))],
    enew: ["enew", () => (save(), post({ type: "new" }))],
    scratch: ["scratch", () => (save(), post({ type: "scratch" }))],
    rm: ["rm", () => ask("Move this note to the Trash?", () => post({ type: "trash", doc }))],
    bdelete: [
      "bd",
      () => ask("Move this note to the Trash?", () => post({ type: "trash", doc })),
    ],
    set: [
      "se",
      (_cm, params) => {
        const result = parseSetArgs(params?.argString || "", prefs);
        if (result.error) {
          showNotice(result.error, 3500);
          return;
        }
        applyPrefs(result.prefs);
        if (result.message) showNotice(result.message);
      },
    ],
  };
  for (const [name, [prefix, run]] of Object.entries(exCommands)) Vim.defineEx(name, prefix, run);

  Vim.defineAction("norenSaveAndQuit", () => {
    save();
    post({ type: "hide" });
  });
  Vim.defineAction("norenForceQuit", () => {
    save();
    post({ type: "hide" });
  });
  Vim.mapCommand("ZZ", "action", "norenSaveAndQuit", {}, { context: "normal" });
  Vim.mapCommand("ZQ", "action", "norenForceQuit", {}, { context: "normal" });

  // MARK: Notes list view

  function renderList() {
    shown = notes.filter((note) => matchesNote(note, search.value));
    selected = Math.max(0, Math.min(selected, shown.length - 1));
    rows.replaceChildren(
      ...shown.map((note, index) => {
        const row = document.createElement("li");
        row.className = index === selected ? "row selected" : "row";
        const title = document.createElement("span");
        title.className = "title";
        title.textContent = (note.pinned ? "• " : "") + (note.title || "Empty note");
        const preview = document.createElement("span");
        preview.className = "preview";
        preview.textContent = note.preview;
        const when = document.createElement("span");
        when.className = "age";
        when.textContent = note.scratch ? "scratch" : formatAge(note.modified);
        row.append(title, preview, when);
        row.addEventListener("click", () => openNote(note));
        return row;
      }),
    );
    if (!shown.length) {
      const empty = document.createElement("li");
      empty.className = "empty";
      empty.textContent = notes.length ? "No note matches" : "No notes yet: o starts one";
      rows.append(empty);
    }
    rows.querySelector(".selected")?.scrollIntoView({ block: "nearest" });
  }

  function openNote(note) {
    post(note.scratch ? { type: "scratch" } : { type: "open", id: note.id });
  }

  function showList(message) {
    notes = message.notes;
    selected = Math.max(
      0,
      notes.findIndex((note) => note.id === message.current),
    );
    pendingListKey = null;
    search.value = "";
    search.hidden = true;
    editorPane.hidden = true;
    listPane.hidden = false;
    listPane.focus();
    renderList();
  }

  listPane.addEventListener("keydown", (event) => {
    if (event.target === search) return;
    const res = handleListKey({ shown, selected, pendingKey: pendingListKey }, event);
    pendingListKey = res.pendingKey;
    if (!res.handled) return;
    event.preventDefault();
    selected = res.selected;
    if (!res.action) return renderList();
    switch (res.action.type) {
      case "open":
        return openNote(res.action.note);
      case "new":
        return post({ type: "new" });
      case "pin":
        return post({ type: "pin", id: res.action.id });
      case "search":
        search.hidden = false;
        search.focus();
        return;
      case "back":
        return post({ type: "back" });
      case "confirmTrash":
        return ask(`Move "${res.action.note.title || "Empty note"}" to the Trash?`, () =>
          post({ type: "trash", id: res.action.note.id }),
        );
    }
  });

  search.addEventListener("input", () => {
    selected = 0;
    renderList();
  });
  search.addEventListener("keydown", (event) => {
    if (event.key === "Enter" && shown[selected]) {
      event.preventDefault();
      openNote(shown[selected]);
    } else if (event.key === "Escape") {
      event.preventDefault();
      listPane.focus();
    } else if (event.key === "ArrowDown" || (event.ctrlKey && event.key === "n")) {
      event.preventDefault();
      selected = Math.min(selected + 1, shown.length - 1);
      renderList();
    } else if (event.key === "ArrowUp" || (event.ctrlKey && event.key === "p")) {
      event.preventDefault();
      selected = Math.max(selected - 1, 0);
      renderList();
    }
  });

  // The answer to a confirm comes before vim or the list sees the key
  window.addEventListener(
    "keydown",
    (event) => {
      if (!confirming) return;
      event.preventDefault();
      event.stopPropagation();
      const then = confirming;
      confirming = null;
      showBar("");
      if (event.key === "y") then();
      else if (!editorPane.hidden) editor.focus();
    },
    true,
  );

  // MARK: Bridge exposed to NotesPanel.swift

  window.noren = {
    receive(message) {
      if (message.type === "clipboard") {
        receiveNativeClipboard(message.text);
        return;
      }
      confirming = null;
      showBar("");
      if (message.type === "note") {
        clearTimeout(saveTimer);
        saveTimer = null;
        doc = message.doc;
        activeNoteKey = message.scratch ? "__scratch__" : message.id || `__draft_${doc}`;
        const remembered = cursorByNote.get(activeNoteKey) ?? 0;
        currentMode = { id: "normal", label: "NORMAL" };
        transientNotice = "";
        editor.setState(createEditorState(message.text, remembered));
        attachVimListeners();
        scratchBanner.hidden = !message.scratch;
        showEditor();
      } else if (message.type === "list") {
        showList(message);
      }
    },
    flush() {
      if (!editorPane.hidden) save();
    },
    focus() {
      if (editorPane.hidden) listPane.focus();
      else editor.focus();
    },
    undo() {
      if (!editorPane.hidden) undo(editor);
    },
    redo() {
      if (!editorPane.hidden) redo(editor);
    },
    selectAll() {
      if (!editorPane.hidden) selectAll(editor);
    },
  };

  renderStatusline();
  post({ type: "ready" });
}

if (typeof window !== "undefined" && typeof document !== "undefined") {
  mountApp();
}
