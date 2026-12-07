// The notes panel's page (Sources/Noren/Notes): a CodeMirror editor with vim keys, and a list of
// the notes. noren owns the notes; this page shows what noren sends (`noren.receive`) and posts
// back what the person does (`webkit.messageHandlers.noren`). Every note noren sends carries a
// `doc` number, echoed on every change, so a change typed into one note is never saved to the
// note shown after it.
import { defaultKeymap, history, historyKeymap } from "@codemirror/commands";
import { EditorState } from "@codemirror/state";
import { EditorView, keymap } from "@codemirror/view";
import { Vim, getCM, vim } from "@replit/codemirror-vim";

const post = (message) => window.webkit.messageHandlers.noren.postMessage(message);

// Notes save this long after typing stops, and at once on :w and when the panel hides
const saveDelay = 300;

const editorPane = document.getElementById("editor");
const listPane = document.getElementById("list");
const search = document.getElementById("search");
const rows = document.getElementById("rows");
const bar = document.getElementById("bar");

let doc = 0;
let saveTimer = null;
let notes = [];
let shown = [];
let selected = 0;
let confirming = null;
let pendingD = false;

const editor = new EditorView({
  parent: editorPane,
  state: EditorState.create({
    doc: "",
    extensions: [
      vim(),
      history(),
      keymap.of([...defaultKeymap, ...historyKeymap]),
      EditorView.lineWrapping,
      EditorView.updateListener.of((update) => {
        if (update.docChanged) scheduleSave();
        if (update.geometryChanged || update.docChanged) reportHeight();
      }),
    ],
  }),
});

function scheduleSave() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(save, saveDelay);
}

function save() {
  clearTimeout(saveTimer);
  saveTimer = null;
  post({ type: "changed", doc, text: editor.state.doc.toString() });
}

// The height the panel needs to show everything, which noren clamps to its tallest
let lastHeight = 0;
function reportHeight() {
  requestAnimationFrame(() => {
    // The page's whole height, not what fits: past the panel's tallest, the page scrolls
    const height = document.getElementById("page").scrollHeight;
    if (height !== lastHeight) {
      lastHeight = height;
      post({ type: "height", px: height });
    }
  });
}
new ResizeObserver(reportHeight).observe(editorPane);
new ResizeObserver(reportHeight).observe(listPane);

function showBar(text) {
  bar.textContent = text;
  bar.hidden = !text;
  reportHeight();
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
  reportHeight();
}

// :w writes now, :q hides the panel, :ls lists the notes, :new starts one, :scratch opens the
// scratch note and :rm moves this note to the Trash. Each saves first, so nothing typed is lost.
const exCommands = {
  write: ["w", () => save()],
  quit: ["q", () => (save(), post({ type: "hide" }))],
  wq: ["wq", () => (save(), post({ type: "hide" }))],
  xit: ["x", () => (save(), post({ type: "hide" }))],
  ls: ["ls", () => (save(), post({ type: "list" }))],
  edit: ["e", () => (save(), post({ type: "list" }))],
  new: ["new", () => (save(), post({ type: "new" }))],
  scratch: ["scratch", () => (save(), post({ type: "scratch" }))],
  rm: ["rm", () => ask("Move this note to the Trash?", () => post({ type: "trash", doc }))],
};
for (const [name, [prefix, run]] of Object.entries(exCommands)) Vim.defineEx(name, prefix, run);

// The list: j/k move, / searches, Enter opens, o starts a note, p pins, dd then y trashes, and
// Escape goes back to the note
function matches(note, query) {
  const q = query.toLowerCase();
  return !q || note.title.toLowerCase().includes(q) || note.text.toLowerCase().includes(q);
}

function age(iso) {
  const minutes = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (minutes < 1) return "now";
  if (minutes < 60) return `${minutes}m`;
  if (minutes < 60 * 24) return `${Math.round(minutes / 60)}h`;
  return `${Math.round(minutes / 60 / 24)}d`;
}

function renderList() {
  shown = notes.filter((note) => matches(note, search.value));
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
      when.textContent = note.scratch ? "scratch" : age(note.modified);
      row.append(title, preview, when);
      row.addEventListener("click", () => open(note));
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
  reportHeight();
}

function open(note) {
  post(note.scratch ? { type: "scratch" } : { type: "open", id: note.id });
}

function showList(message) {
  notes = message.notes;
  selected = Math.max(
    0,
    notes.findIndex((note) => note.id === message.current),
  );
  search.value = "";
  search.hidden = true;
  editorPane.hidden = true;
  listPane.hidden = false;
  listPane.focus();
  renderList();
}

listPane.addEventListener("keydown", (event) => {
  if (event.target === search) return;
  const note = shown[selected];
  const key = event.key;
  if (key !== "d") pendingD = false;
  if (key === "j" || key === "ArrowDown") selected = Math.min(selected + 1, shown.length - 1);
  else if (key === "k" || key === "ArrowUp") selected = Math.max(selected - 1, 0);
  else if (key === "Enter" && note) return open(note);
  else if (key === "o") return post({ type: "new" });
  else if (key === "p" && note && !note.scratch) return post({ type: "pin", id: note.id });
  else if (key === "/") {
    event.preventDefault();
    search.hidden = false;
    search.focus();
    return reportHeight();
  } else if (key === "Escape") return post({ type: "back" });
  else if (key === "d" && note && !note.scratch) {
    if (!pendingD) return void (pendingD = true);
    pendingD = false;
    return ask(`Move "${note.title || "Empty note"}" to the Trash?`, () =>
      post({ type: "trash", id: note.id }),
    );
  } else return;
  event.preventDefault();
  renderList();
});

search.addEventListener("input", () => {
  selected = 0;
  renderList();
});
search.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && shown[selected]) open(shown[selected]);
  else if (event.key === "Escape") {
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

window.noren = {
  // What noren sends: a note to edit, or the list of notes
  receive(message) {
    confirming = null;
    showBar("");
    if (message.type === "note") {
      clearTimeout(saveTimer);
      saveTimer = null;
      doc = message.doc;
      editor.dispatch({
        changes: { from: 0, to: editor.state.doc.length, insert: message.text },
        selection: { anchor: message.text.length },
      });
      const cm = getCM(editor);
      if (cm?.state.vim?.insertMode) Vim.exitInsertMode(cm);
      editorPane.dataset.scratch = message.scratch ? "yes" : "";
      showEditor();
    } else if (message.type === "list") {
      showList(message);
    }
  },
  // Saves what is typed now, before the panel hides
  flush() {
    if (!editorPane.hidden) save();
  },
  focus() {
    if (editorPane.hidden) listPane.focus();
    else editor.focus();
  },
};

post({ type: "ready" });
