import assert from "node:assert/strict";
import test from "node:test";
import { Text } from "@codemirror/state";
import {
  defaultPrefs,
  formatAge,
  formatLineNumber,
  formatPendingKeys,
  formatStatusPos,
  handleListKey,
  matchesNote,
  normalizeVimMode,
  parseSetArgs,
  shouldSyncToClipboard,
} from "./main.js";

test("parseSetArgs handles boolean options, no-prefixes, toggles, queries, and errors", () => {
  let res = parseSetArgs("nu rnu nowrap", defaultPrefs);
  assert.equal(res.error, null);
  assert.equal(res.prefs.number, true);
  assert.equal(res.prefs.relativenumber, true);
  assert.equal(res.prefs.wrap, false);

  res = parseSetArgs("nonu rnu! wrap!", res.prefs);
  assert.equal(res.error, null);
  assert.equal(res.prefs.number, false);
  assert.equal(res.prefs.relativenumber, false);
  assert.equal(res.prefs.wrap, true);

  res = parseSetArgs("ts=4 clipboard=", res.prefs);
  assert.equal(res.error, null);
  assert.equal(res.prefs.tabstop, 4);
  assert.equal(res.prefs.clipboard, "");

  res = parseSetArgs("nu? ts? cb?", res.prefs);
  assert.equal(res.error, null);
  assert.equal(res.message, "nonumber  tabstop=4  clipboard=");

  res = parseSetArgs("ts=99", res.prefs);
  assert.match(res.error, /E474/);

  res = parseSetArgs("bogusopt", res.prefs);
  assert.match(res.error, /E518/);
});

test("formatLineNumber supports absolute, relative, and hybrid relative modes", () => {
  assert.equal(formatLineNumber(5, 3, { number: true, relativenumber: false }), "5");
  assert.equal(formatLineNumber(3, 3, { number: false, relativenumber: true }), "0");
  assert.equal(formatLineNumber(5, 3, { number: false, relativenumber: true }), "2");
  assert.equal(formatLineNumber(3, 3, { number: true, relativenumber: true }), "3");
  assert.equal(formatLineNumber(1, 3, { number: true, relativenumber: true }), "2");
});

test("normalizeVimMode covers normal, insert, C-O, visual, v-line, v-block, replace", () => {
  assert.deepEqual(normalizeVimMode("normal"), { id: "normal", label: "NORMAL" });
  assert.deepEqual(normalizeVimMode("insert"), { id: "insert", label: "INSERT" });
  assert.deepEqual(normalizeVimMode("insert", undefined, true), {
    id: "insert",
    label: "INSERT (C-O)",
  });
  assert.deepEqual(normalizeVimMode("visual"), { id: "visual", label: "VISUAL" });
  assert.deepEqual(normalizeVimMode("visual", "linewise"), {
    id: "visual-line",
    label: "V-LINE",
  });
  assert.deepEqual(normalizeVimMode("visual", "blockwise"), {
    id: "visual-block",
    label: "V-BLOCK",
  });
  assert.deepEqual(normalizeVimMode("replace"), { id: "replace", label: "REPLACE" });
});

test("formatStatusPos and formatPendingKeys format cursor position and key buffer", () => {
  const doc = Text.of(["alpha", "beta", "gamma"]);
  assert.equal(formatStatusPos(doc, 0), "1:1");
  assert.equal(formatStatusPos(doc, 6), "2:1");
  assert.equal(formatStatusPos(doc, 9), "2:4");
  assert.equal(formatStatusPos(doc, 999), "3:6");
  assert.equal(formatPendingKeys(""), "");
  assert.equal(formatPendingKeys("2dw"), "2dw");
});

test("shouldSyncToClipboard respects unnamedplus, +/* registers, and black-hole register", () => {
  assert.equal(shouldSyncToClipboard(undefined, "unnamedplus"), true);
  assert.equal(shouldSyncToClipboard('"', "unnamedplus"), true);
  assert.equal(shouldSyncToClipboard("_", "unnamedplus"), false);
  assert.equal(shouldSyncToClipboard(undefined, ""), false);
  assert.equal(shouldSyncToClipboard("+", ""), true);
  assert.equal(shouldSyncToClipboard("*", ""), true);
});

test("handleListKey supports Vim list motions, gg/G, Ctrl-d/u, dd, pin, search, and open", () => {
  const shown = [
    { id: "", title: "Scratch", text: "", scratch: true },
    { id: "n1", title: "Alpha", text: "one", scratch: false },
    { id: "n2", title: "Beta", text: "two", scratch: false },
    { id: "n3", title: "Gamma", text: "three", scratch: false },
  ];

  // j / k
  let s = handleListKey({ shown, selected: 0, pendingKey: null }, { key: "j" });
  assert.equal(s.selected, 1);
  s = handleListKey({ shown, selected: 1, pendingKey: null }, { key: "k" });
  assert.equal(s.selected, 0);

  // G jumps to end; gg jumps to top
  s = handleListKey({ shown, selected: 0, pendingKey: null }, { key: "G" });
  assert.equal(s.selected, 3);
  s = handleListKey({ shown, selected: 3, pendingKey: null }, { key: "g" });
  assert.equal(s.pendingKey, "g");
  assert.equal(s.selected, 3);
  s = handleListKey({ shown, selected: 3, pendingKey: "g" }, { key: "g" });
  assert.equal(s.selected, 0);
  assert.equal(s.pendingKey, null);

  // Ctrl-d / Ctrl-u page jumps
  s = handleListKey({ shown, selected: 0, pendingKey: null }, { key: "d", ctrlKey: true }, 2);
  assert.equal(s.selected, 2);
  s = handleListKey({ shown, selected: 2, pendingKey: null }, { key: "u", ctrlKey: true }, 2);
  assert.equal(s.selected, 0);

  // dd confirms trash on real notes, ignored on scratch
  s = handleListKey({ shown, selected: 0, pendingKey: null }, { key: "d" });
  assert.equal(s.handled, false);
  s = handleListKey({ shown, selected: 1, pendingKey: null }, { key: "d" });
  assert.equal(s.pendingKey, "d");
  s = handleListKey({ shown, selected: 1, pendingKey: "d" }, { key: "d" });
  assert.deepEqual(s.action, { type: "confirmTrash", note: shown[1] });

  // l / Enter opens; p pins; o new; / search; q/Esc back
  assert.deepEqual(
    handleListKey({ shown, selected: 2, pendingKey: null }, { key: "l" }).action,
    { type: "open", note: shown[2] },
  );
  assert.deepEqual(
    handleListKey({ shown, selected: 2, pendingKey: null }, { key: "p" }).action,
    { type: "pin", id: "n2" },
  );
  assert.deepEqual(
    handleListKey({ shown, selected: 0, pendingKey: null }, { key: "o" }).action,
    { type: "new" },
  );
  assert.deepEqual(
    handleListKey({ shown, selected: 0, pendingKey: null }, { key: "/" }).action,
    { type: "search" },
  );
  assert.deepEqual(
    handleListKey({ shown, selected: 0, pendingKey: null }, { key: "q" }).action,
    { type: "back" },
  );
});

test("matchesNote and formatAge filter and format cleanly", () => {
  const note = { title: "Groceries", text: "Groceries\nBuy oat milk" };
  assert.equal(matchesNote(note, ""), true);
  assert.equal(matchesNote(note, "MILK"), true);
  assert.equal(matchesNote(note, "coffee"), false);

  const now = Date.parse("2026-12-19T12:00:00Z");
  assert.equal(formatAge("2026-12-19T11:59:45Z", now), "now");
  assert.equal(formatAge("2026-12-19T11:45:00Z", now), "15m");
  assert.equal(formatAge("2026-12-19T09:00:00Z", now), "3h");
  assert.equal(formatAge("2026-12-17T12:00:00Z", now), "2d");
});
