// The notes panel (`noren notes`, [notes]): plain text notes kept by NotesStore, edited in a
// floating panel (NotesPanel) with vim keys. `noren notes` brings it up with the note last open,
// or hides it; `noren notes new`, `scratch` and `open ID` bring it up with that note. The scratch
// note lives only here, never on disk, and empties each time the panel hides. A new note gets its
// file once something is typed in it, so an untouched new note leaves nothing behind.
//
// The page tags every change with the `doc` number of the note it was typing in; a change for a
// note no longer shown is dropped, so a late save never lands in the wrong note.
import AppKit
import NorenCore
import os

final class Notes: Part {
  /// Where the panel first comes up: this far in from the right edge of the screen
  private static let edgeInset: CGFloat = 16

  /// What the editor holds
  private enum Editing: Equatable {
    case note(id: String)
    /// A new note, not yet written to disk
    case draft
    case scratch
  }

  private let log = Logger(subsystem: "local.noren", category: "notes")
  private let config: NotesConfig
  private let store = NotesStore()
  private var state: NotesState
  private var panel: NotesPanel?
  private var editing = Editing.draft
  /// The number of the note the page shows, to drop changes typed into an earlier one
  private var doc = 0
  private var scratch = ""
  /// Text last loaded/saved for the active doc so read-only opens do not bump `modified`
  private var lastText = ""
  /// Counts the times the panel came up, so a hide that finishes late leaves a newer one up
  private var shows = 0

  init(config: NotesConfig) {
    self.config = config
    state = store.state()
  }

  func handle(_ request: Request) {
    guard case .notes(let request) = request else { return }
    switch request {
    case .toggle:
      if panel?.isVisible == true { hide() } else { show(lastNote()) }
    case .new: show(.draft)
    case .scratch: show(.scratch)
    case .open(let id): show(.note(id: id))
    }
  }

  // MARK: Showing and hiding

  private func show(_ target: Editing) {
    guard let panel = panel ?? makePanel() else { return }
    shows += 1
    let shown = shows
    if panel.isVisible {
      panel.call("flush") { [self] in
        guard shows == shown else { return }
        edit(target)
        panel.makeKey()
        panel.syncClipboardIfNeeded()
        panel.call("focus")
      }
    } else {
      edit(target)
      panel.present(frame: startingFrame())
    }
  }

  /// Saves what is typed, empties the scratch note and hides the panel.
  private func hide() {
    guard let panel else { return }
    let shown = shows
    panel.call("flush") { [self] in
      guard shows == shown else { return }
      if editing == .scratch {
        scratch = ""
        doc += 1
        panel.send(["type": "note", "doc": doc, "text": "", "scratch": true])
      }
      if case .note(let id) = editing { state.last = id }
      state.topLeft = [panel.frame.minX, panel.frame.maxY]
      state.size = [panel.frame.width, panel.frame.height]
      saveState()
      panel.orderOut(nil)
    }
  }

  private func makePanel() -> NotesPanel? {
    guard NotesPanel.available else {
      log.error("notes: the page is missing; noren notes needs noren's app bundle")
      return nil
    }
    let panel = NotesPanel(
      width: config.width, height: config.maxHeight, hideFromCapture: config.hideFromCapture
    ) { [unowned self] in received($0) }
    self.panel = panel
    return panel
  }

  /// Where the panel was left (with its saved size), clamped inside a visible screen; else tall
  /// and narrow along the right side of the screen under the pointer, like Raycast Notes.
  private func startingFrame() -> NSRect {
    let mouse = NSEvent.mouseLocation
    let pointerScreen =
      NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    let defaultArea = pointerScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let savedWidth = state.size?.count == 2 ? max(state.size![0], NotesPanel.minWidth) : config.width
    let savedHeight =
      state.size?.count == 2
      ? max(state.size![1], NotesPanel.minHeight)
      : min(config.maxHeight, max(NotesPanel.minHeight, defaultArea.height - Self.edgeInset * 2))

    if let corner = state.topLeft, corner.count == 2 {
      let point = NSPoint(x: corner[0], y: corner[1])
      let probe = NSRect(
        x: point.x, y: point.y - savedHeight, width: savedWidth, height: savedHeight)
      if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(probe) }) {
        let area = screen.visibleFrame
        let width = min(savedWidth, max(NotesPanel.minWidth, area.width - 24))
        let height = min(savedHeight, max(NotesPanel.minHeight, area.height - 24))
        let x = min(max(point.x, area.minX + 12), max(area.minX + 12, area.maxX - width - 12))
        let top = min(max(point.y, area.minY + height + 12), area.maxY - 12)
        return NSRect(x: x, y: top - height, width: width, height: height)
      }
    }

    let width = min(savedWidth, max(NotesPanel.minWidth, defaultArea.width - Self.edgeInset * 2))
    let height = min(
      savedHeight, max(NotesPanel.minHeight, defaultArea.height - Self.edgeInset * 2))
    let x = defaultArea.maxX - width - Self.edgeInset
    let y = max(
      defaultArea.minY + Self.edgeInset,
      min(defaultArea.midY - height / 2, defaultArea.maxY - height - Self.edgeInset))
    return NSRect(x: x, y: y, width: width, height: height)
  }

  // MARK: The editor and the list

  /// The note last open, while it is still there; else a new one.
  private func lastNote() -> Editing {
    guard let id = state.last, (try? store.note(id)) != nil else { return .draft }
    return .note(id: id)
  }

  /// Shows `target` in the editor.
  private func edit(_ target: Editing) {
    let text: String
    switch target {
    case .note(let id):
      guard let note = try? store.note(id) else {
        log.error("notes: no note \(id, privacy: .public)")
        return showList()
      }
      text = note.text
    case .draft: text = ""
    case .scratch: text = scratch
    }
    editing = target
    lastText = text
    doc += 1
    var payload: [String: Any] = [
      "type": "note", "doc": doc, "text": text, "scratch": target == .scratch,
    ]
    if case .note(let id) = target { payload["id"] = id }
    panel?.send(payload)
  }

  private func showList() {
    let notes: [Note]
    do {
      notes = try store.notes()
    } catch {
      log.error("notes: cannot list the notes: \(error, privacy: .public)")
      notes = []
    }
    let iso = ISO8601DateFormatter()
    let scratchNote = Note(id: "", text: scratch, modified: .now)
    let rows: [[String: Any]] =
      [
        [
          "id": "", "title": scratchNote.title.isEmpty ? "Scratch" : scratchNote.title,
          "preview": scratchNote.preview, "text": scratch, "modified": iso.string(from: .now),
          "pinned": false, "scratch": true,
        ]
      ]
      + notes.map { note in
        [
          "id": note.id, "title": note.title, "preview": note.preview, "text": note.text,
          "modified": iso.string(from: note.modified), "pinned": state.pinned.contains(note.id),
          "scratch": false,
        ]
      }
    var current: Any = NSNull()
    if case .note(let id) = editing { current = id }
    panel?.send(["type": "list", "notes": rows, "current": current])
  }

  // MARK: What the page asks

  private func received(_ message: [String: Any]) {
    switch message["type"] as? String {
    case "changed":
      guard message["doc"] as? Int == doc, let text = message["text"] as? String else { return }
      changed(text)
    case "clipboard":
      guard let text = message["text"] as? String else { return }
      panel?.writeClipboard(text)
    case "height":
      break
    case "hide": hide()
    case "list": showList()
    case "back": edit(editing)
    case "new": edit(.draft)
    case "scratch": edit(.scratch)
    case "open":
      guard let id = message["id"] as? String, NotesStore.isID(id) else { return }
      edit(.note(id: id))
    case "trash":
      if let id = message["id"] as? String {
        trash(id)
        showList()
      } else if message["doc"] as? Int == doc {
        trashShown()
      }
    case "pin":
      guard let id = message["id"] as? String, NotesStore.isID(id) else { return }
      if state.pinned.contains(id) {
        state.pinned.removeAll { $0 == id }
      } else {
        state.pinned.append(id)
      }
      saveState()
      showList()
    default:
      log.error("notes: the page sent \(String(describing: message["type"]), privacy: .public)")
    }
  }

  /// Keeps `text`, typed into the note shown.
  private func changed(_ text: String) {
    guard text != lastText else { return }
    lastText = text
    switch editing {
    case .scratch:
      scratch = text
    case .draft:
      guard !text.allSatisfy(\.isWhitespace) else { return }
      var generator = SystemRandomNumberGenerator()
      let id = NotesStore.id(at: .now, using: &generator)
      if write(id, text) { editing = .note(id: id) }
    case .note(let id):
      _ = write(id, text)
    }
  }

  private func write(_ id: String, _ text: String) -> Bool {
    do {
      try store.save(id, text: text)
      return true
    } catch {
      log.error("notes: cannot save \(id, privacy: .public): \(error, privacy: .public)")
      return false
    }
  }

  /// Moves the note shown to the Trash, or empties the new or scratch note, and lists the rest.
  private func trashShown() {
    switch editing {
    case .note(let id): trash(id)
    case .scratch: scratch = ""
    case .draft: break
    }
    editing = .draft
    showList()
  }

  private func trash(_ id: String) {
    guard NotesStore.isID(id) else { return }
    do {
      try store.discard(id)
      state = store.state()
      if editing == .note(id: id) { editing = .draft }
    } catch {
      log.error("notes: cannot trash \(id, privacy: .public): \(error, privacy: .public)")
    }
  }

  private func saveState() {
    do {
      try store.save(state)
    } catch {
      log.error("notes: cannot save the panel's state: \(error, privacy: .public)")
    }
  }
}
