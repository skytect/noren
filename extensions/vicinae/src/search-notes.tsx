// Search Notes: lists noren's notes (`noren notes list --json`, newest and pinned first) and opens
// the chosen one in noren's notes panel (`noren notes open ID`).
import { execFile, execFileSync } from "node:child_process";
import { useState } from "react";
import {
  Action,
  ActionPanel,
  closeMainWindow,
  getPreferenceValues,
  List,
  showToast,
  Toast,
} from "@vicinae/api";

type Note = { id: string; title: string; preview: string; modified: string };

const noren = () => getPreferenceValues<{ noren: string }>().noren;

function readNotes(): { notes: Note[]; error?: string } {
  try {
    return { notes: JSON.parse(execFileSync(noren(), ["notes", "list", "--json"]).toString()) };
  } catch (error) {
    return { notes: [], error: String(error) };
  }
}

function run(args: string[]) {
  execFile(noren(), ["notes", ...args], async (error) => {
    if (error) {
      await showToast({ style: Toast.Style.Failure, title: "noren notes failed", message: String(error) });
    } else {
      await closeMainWindow();
    }
  });
}

function age(iso: string) {
  const minutes = Math.round((Date.now() - Date.parse(iso)) / 60000);
  if (minutes < 60) return `${Math.max(minutes, 0)}m`;
  if (minutes < 60 * 24) return `${Math.round(minutes / 60)}h`;
  return `${Math.round(minutes / 60 / 24)}d`;
}

export default function SearchNotes() {
  const [{ notes, error }] = useState(readNotes);
  const newNote = <Action title="New Note" onAction={() => run(["new"])} />;
  return (
    <List searchBarPlaceholder="Search notes">
      {error ? (
        <List.EmptyView title="Cannot list the notes" description={error} />
      ) : (
        <List.EmptyView title="No notes yet" actions={<ActionPanel>{newNote}</ActionPanel>} />
      )}
      {notes.map((note) => (
        <List.Item
          key={note.id}
          title={note.title || "Empty note"}
          subtitle={note.preview}
          keywords={note.preview.split(/\s+/)}
          accessories={[{ text: age(note.modified) }]}
          actions={
            <ActionPanel>
              <Action title="Open in Panel" onAction={() => run(["open", note.id])} />
              {newNote}
              <Action title="Scratch Note" onAction={() => run(["scratch"])} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
