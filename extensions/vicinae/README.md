# noren Notes for Vicinae

One command, **Search Notes**: lists the notes in noren's notes panel (`noren notes list --json`),
newest and pinned first, and opens the chosen one in the panel (`noren notes open ID`). Its
actions also start a new note or open the scratch note. It runs
`/Applications/Noren.app/Contents/MacOS/noren` unless its `noren command` preference names
another.

Build it with nix (`nix build .#vicinae-notes`) and copy or link the result to
`~/.local/share/vicinae/extensions/noren-notes`, or from this folder with `npm ci` and
`npx vici build`, which installs it there.
