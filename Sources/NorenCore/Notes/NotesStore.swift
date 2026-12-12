// The notes `noren notes` keeps: plain text, one file per note (`ID.txt`) in one directory, beside
// a small state file (the note last open, the pinned notes, where the panel was left). A note's
// title is its first line that is not blank. Files are named by id, so editing a note never
// renames it; ids sort by when the note was made. Writes go to a temporary file renamed into
// place, so a note is never half written.
import Foundation

/// One note as stored.
public struct Note: Equatable, Sendable {
  public let id: String
  public let text: String
  public let modified: Date

  public init(id: String, text: String, modified: Date) {
    self.id = id
    self.text = text
    self.modified = modified
  }

  /// The first line that is not blank, trimmed; empty for a blank note.
  public var title: String { lines.first ?? "" }

  /// The line after the title that is not blank, trimmed; empty when there is none.
  public var preview: String { lines.dropFirst().first ?? "" }

  /// The notes as `noren notes list --json` prints them, for other tools (the Vicinae
  /// extension): an array of `{id, title, preview, modified}`, `modified` in ISO 8601.
  public static func json(_ notes: [Note]) throws -> Data {
    struct Listed: Encodable {
      let id: String
      let title: String
      let preview: String
      let modified: Date
    }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(
      notes.map { Listed(id: $0.id, title: $0.title, preview: $0.preview, modified: $0.modified) })
  }

  private var lines: [String] {
    text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
  }
}

/// What the notes panel keeps between runs.
public struct NotesState: Codable, Equatable, Sendable {
  /// The note open when the panel last hid.
  public var last: String?
  /// Notes listed first, in this order.
  public var pinned: [String] = []
  /// The panel's top-left corner, in screen points, where it was last moved to.
  public var topLeft: [Double]?
  /// The panel's width and height, in screen points, when the user resized it.
  public var size: [Double]?

  public init(
    last: String? = nil, pinned: [String] = [], topLeft: [Double]? = nil, size: [Double]? = nil
  ) {
    self.last = last
    self.pinned = pinned
    self.topLeft = topLeft
    self.size = size
  }
}

/// The notes in one directory.
public struct NotesStore: Sendable {
  public enum Failure: Error, Equatable {
    case noSuchNote(String)
    case badID(String)
  }

  /// Where noren keeps its notes.
  public static var standardDirectory: URL {
    URL.applicationSupportDirectory.appending(path: "noren/notes", directoryHint: .isDirectory)
  }

  public let directory: URL
  /// Takes a note's file away; by default to the Trash, where it can be put back.
  private let discardFile: @Sendable (URL) throws -> Void

  public init(
    directory: URL = Self.standardDirectory,
    discardFile: @escaping @Sendable (URL) throws -> Void = {
      try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }
  ) {
    self.directory = directory
    self.discardFile = discardFile
  }

  /// Whether `id` names a note: `YYYYMMDD-HHMMSS-xxxx`, nothing that could reach another file.
  public static func isID(_ id: String) -> Bool {
    id.wholeMatch(of: /[0-9]{8}-[0-9]{6}-[0-9a-f]{4}/) != nil
  }

  /// A new id for a note made at `date`: its UTC time and four random hex digits.
  public static func id(at date: Date, using generator: inout some RandomNumberGenerator) -> String
  {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let t = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    let suffix = UInt16(truncatingIfNeeded: generator.next())
    return String(
      format: "%04d%02d%02d-%02d%02d%02d-%04x", t.year!, t.month!, t.day!, t.hour!, t.minute!,
      t.second!, suffix)
  }

  /// Every note, pinned ones first in pinned order, then the most recently changed first.
  public func notes() throws -> [Note] {
    let urls: [URL]
    do {
      urls = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
    let notes = try urls.compactMap { url -> Note? in
      guard url.pathExtension == "txt" else { return nil }
      let id = url.deletingPathExtension().lastPathComponent
      guard Self.isID(id) else { return nil }
      return try read(url, id: id)
    }
    return order(notes, pinned: state().pinned)
  }

  /// The note `id`.
  public func note(_ id: String) throws -> Note {
    guard Self.isID(id) else { throw Failure.badID(id) }
    do {
      return try read(file(id), id: id)
    } catch CocoaError.fileReadNoSuchFile {
      throw Failure.noSuchNote(id)
    }
  }

  /// Writes `text` as the note `id`, making it when it is new.
  public func save(_ id: String, text: String) throws {
    guard Self.isID(id) else { throw Failure.badID(id) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file(id), options: .atomic)
  }

  /// Takes the note `id` away, and out of the pinned notes.
  public func discard(_ id: String) throws {
    guard Self.isID(id) else { throw Failure.badID(id) }
    guard FileManager.default.fileExists(atPath: file(id).path) else {
      throw Failure.noSuchNote(id)
    }
    try discardFile(file(id))
    var state = state()
    state.pinned.removeAll { $0 == id }
    if state.last == id { state.last = nil }
    try save(state)
  }

  /// What the panel kept, or a fresh state when there is none or it cannot be read.
  public func state() -> NotesState {
    guard let data = try? Data(contentsOf: stateFile),
      let state = try? JSONDecoder().decode(NotesState.self, from: data)
    else { return NotesState() }
    return state
  }

  public func save(_ state: NotesState) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
  }

  private var stateFile: URL { directory.appending(path: "state.json") }

  private func file(_ id: String) -> URL { directory.appending(path: id + ".txt") }

  private func read(_ url: URL, id: String) throws -> Note {
    let text = try String(contentsOf: url, encoding: .utf8)
    let modified =
      try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
      ?? .distantPast
    return Note(id: id, text: text, modified: modified)
  }

  private func order(_ notes: [Note], pinned: [String]) -> [Note] {
    let rank = Dictionary(
      pinned.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    return notes.sorted { a, b in
      switch (rank[a.id], rank[b.id]) {
      case (let x?, let y?): x < y
      case (.some, nil): true
      case (nil, .some): false
      case (nil, nil): a.modified != b.modified ? a.modified > b.modified : a.id > b.id
      }
    }
  }
}
