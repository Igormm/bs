[↑ Table of contents](../README.md)

# Module `util::journal` — `lib/util/journal.sh`

An NDJSON journal of tool actions: append-only, one structured line per
action, in the user's state directory (XDG) — not next to the script. Read
with `jq`/`cat`/`grep`, no magic; rotation is an external tool's job.

Source: [lib/util/journal.sh](../../../lib/util/journal.sh)

## Loading

```bash
#!/usr/bin/env bs

load "lib/util/journal"
```

## Storage

Journal directory: `${BS_JOURNAL_DIR}` (full override) or
`${XDG_STATE_HOME:-${HOME}/.local/state}/bs/journal` — the same convention as
`core/cache.sh` and `lib/network/vpn/store.sh`. Each tool gets its own
`<tool>.jsonl` (name: letters/digits/`.`/`_`/`-`, starting alphanumeric).
Append-only (`>>`); without HOME/XDG the current directory is used — the path
is always absolute.

## API

```bash
journal::dir                       # the journal directory in effect
journal::path deploy               # the <dir>/deploy.jsonl path (creates nothing)
journal::log deploy start "server01" "v2.1.0" 0   # append one action
journal::tail deploy 5             # the last 5 lines (default 20)
```

- `journal::log TOOL ACTION [TARGET] [DETAIL] [RC]` — an NDJSON line
  `{"ts","tool","action","target","detail","rc"}`; `ts` is UTC ISO-8601,
  `rc` defaults to 0. The directory is created on demand (`mkdir -p`). The
  caller never crashes: on failure it warns and returns a code (`E_INVALID`
  for bad names/action/rc, `E_ERROR` for mkdir/write).
- `journal::tail TOOL [N]` — the last N lines, oldest first. A missing
  journal is not an error: empty output and `E_SUCCESS`.

Values are escaped for JSON (backslash and double quotes), CR/LF/TAB become
spaces — a record is always a single line.

## Example

```bash
load "lib/util/journal"

journal::log deploy start "server01" "v2.1.0" 0
# ... work ...
journal::log deploy finish "server01" "" 0

journal::tail deploy            # what this tool did
jq -r '.action' "$(journal::path deploy)" | sort | uniq -c
```

## Tests

`tests/unit/testjournalunit.sh` — 38 checks: path/directory, name validation,
line format, escaping, append, tail, operation without HOME/XDG.

## See also

- [tui.md](tui.md) — the TUI layer (the journal tracks wizard actions)
- [core-utils.md](core-utils.md) — core utility idioms