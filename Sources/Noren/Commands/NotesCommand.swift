// `noren notes [new|scratch|open ID|list [--json]]`: shows or hides the notes panel (Notes), opens
// a new note, the scratch note or the note ID in it, or lists the notes. Listing reads the notes
// straight from their directory (NotesStore), so it works without the app running.
import Foundation
import NorenCore

enum NotesCommand {
  static let usage = "usage: noren notes [new|scratch|open ID|list [--json]]"

  static func run(_ arguments: [String]) -> Int32 {
    switch arguments {
    case ["list"], ["list", "--json"]:
      do {
        let notes = try NotesStore().notes()
        if arguments.last == "--json" {
          FileHandle.standardOutput.write(try Note.json(notes))
          print()
        } else {
          for note in notes { print(note.id + "  " + note.title) }
        }
        return 0
      } catch {
        return Commands.fail("notes: \(error.localizedDescription)")
      }
    default:
      return Commands.post(["notes"] + arguments)
    }
  }
}
