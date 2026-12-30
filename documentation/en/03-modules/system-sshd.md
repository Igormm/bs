[↑ Documentation index](../README.md)

# Module `sshd`

Server-side OpenSSH configuration: a data-driven parameter catalog with a
short Russian tip for every parameter, hardening profiles, per-type
validation, rendering to a config file with managed-block markers, and safe
installation (backup → `sshd -t` → atomic replace → reload, with rollback).

Tier: **Linux-only** (writes under `/etc/ssh`, reloads via `systemctl`).
Without the `sshd` binary or write access it degrades with defined
`LIB_ERROR_*` codes — never a silent success.

![The sshd wizard (`examples/sshd_wizard.sh --dry-run`): sections, options and a tip](../../assets/tui-sshd.gif)

Source: [lib/system/sshd.sh](../../../lib/system/sshd.sh)

## Loading

```bash
#!/usr/bin/env bs

load "lib/system/sshd"
```

## Test hooks

| Variable | Default | Purpose |
|---|---|---|
| `BS_SSHD_DIR` | `/etc/ssh/sshd_config.d` | drop-in config dir |
| `BS_SSHD_MAIN` | `/etc/ssh/sshd_config` | main config path (managed block) |
| `BS_SSHD_BIN` | `sshd` | sshd binary or test mock |
| `BS_SSHD_SERVICE` | `sshd` | systemd service name for reload |
| `BS_SSHD_DRY_RUN` | `0` | `1` = no writes and no reload |
| `BS_SSHD_DROPIN` | `99-bs.conf` | drop-in file name |

## Catalog

Each parameter carries `section|type|default|recommended` and a two-line
Russian tip:

```bash
sshd::param_list            # name<TAB>section<TAB>type<TAB>default<TAB>recommended
sshd::param_list Network    # filter by section
sshd::param_type Port       # "port"
sshd::param_desc Port       # two-line Russian tip
sshd::param_default Port    # 22
sshd::param_recommended Port # 22
```

Types: `bool`, `int`, `port`, `enum:...`, `string`, `userlist`,
`grouplist`, `csv`, `path`, `addr`, `time`.

Sections: `Network`, `Authentication`, `Access Control`, `Forwarding`,
`Logging`, `Cryptography`, `SFTP`, `Match`.

## Validation

```bash
sshd::validate PasswordAuthentication no   # E_SUCCESS
sshd::validate Port 70000                   # LIB_ERROR_INVALID_INPUT
```

Values containing newlines, carriage returns, tabs or spaces are rejected,
so a value can never inject a new directive into the rendered config.

## Profiles

```bash
sshd::profile basic      # keys-only login, root by key, no X11
sshd::profile strict     # + no root, no forwarding, publickey only
sshd::profile paranoid   # + inet only, tightened ciphers/MACs/Kex
```

`strict` extends `basic`, `paranoid` extends `strict` (later lines win when
consumed into a map).

## Rendering

`sshd::render` reads `name=value` lines from stdin and emits a config with
the managed-block markers. Main parameters are ordered by the catalog;
`@match <criteria>` opens a Match block, a blank line closes it.

```bash
printf 'Port=2222\nPasswordAuthentication=no\n' | sshd::render
printf '@match Group sftponly\nChrootDirectory=%%h\nForceCommand=internal-sftp\n\n' | sshd::render
```

Empty values are skipped. Match directives are indented.

## Install / revert

```bash
sshd::test /tmp/sshd.conf          # sshd -t -f; 101 if sshd is missing
sshd::install /tmp/sshd.conf       # drop-in: backup → validate → replace → reload
sshd::install_main /tmp/block.conf # managed block inside BS_SSHD_MAIN
sshd::revert /etc/ssh/sshd_config.d/99-bs.conf  # restore newest .bak.*
```

`sshd::install` writes atomically and validates before and after the
replace; on failure it restores the backup (or removes the new file).
`sshd::install_main` puts the block's global parameters at the TOP of the main
config (sshd uses the first value of a directive, so earlier lines would
override them) and the block's own `Match` sections at the END (a `Match`
lasts until the next `Match` or end of file). The file mode of the main config
is kept.
`BS_SSHD_DRY_RUN=1` prints the planned actions and writes nothing.

`sshd::test` treats a non-zero exit as success when stderr contains ONLY the
`no hostkeys available` message: that is a host key material problem (e.g.
keys unreadable by the calling user), not a config problem — the config
itself parsed fine. Mixed errors still fail with the original exit code.

## Error codes

| Code | Meaning |
|---|---|
| `E_SUCCESS` | ok |
| `LIB_ERROR_INVALID_INPUT` | value/directive rejected (including `sshd -t`) |
| `LIB_ERROR_INVALID_ARGS` | unknown parameter/type/profile |
| `LIB_ERROR_FILE_NOT_FOUND` | source/target/backup missing |
| `LIB_ERROR_PERMISSION_DENIED` | target dir/file not writable |
| `LIB_ERROR_DEPENDENCY_MISSING` | `sshd`/`systemctl` absent |
| `LIB_ERROR_FILE_OPERATION` | copy/move failed |

## Wizard

`examples/sshd_wizard.sh` is a full-screen TUI on `lib/tui/tui`: pick a
profile, tune parameters by section (each with its Russian tip), add
Match/chroot blocks, preview, and apply to a drop-in or the main config (or
just print). Keys: `←`/`→` menu and parameters, `↑↓` select, `Enter` edit,
`T` target, `P` profile, `M`/`C` Match and its criteria, `V` preview inside
the wizard, `I` sshd state monitor, `E` preview in `$EDITOR`, `O` preview
in `$PAGER`, `A` apply, `S` save, `B` backups, `R` reset, `U` undo, `?`
help, `q` quit. The wizard is a thin UI over `sshd::*`: every write goes
through the module; apply and restore require confirmation (default — No),
and applying an identical drop-in is a no-op without a new backup.

The monitor (`I`) is a full-screen read-only modal with six categories:
service status and binary version, active SSH activity in two
complementary blocks — sessions (one row per login: `user pts ip date`;
source `who`, or a `ps` fallback on utmp-less hosts where the remote IP is
correlated with `ss` by the session pid and the date is the process start
time; a missing field stays an honest "—") and connections (remote peers via
`ss` on the listening port) —
closed by a total line (`sessions: N · connections: M`), so who connects
and from where stays visible even without utmp; host keys, key settings
(a curated network+authentication subset of `sshd -T`; the full dump
lives in the `V` preview), the authorized_keys inventory, and a
wizard-vs-live comparison. Every probe degrades honestly without root (partial dump, "no
data", "no permission"); frame lines carry colour state markers: green `++`
for a positive state, yellow `@@` for a warning, red `!!` for an error, dim
`~~` for source notes or degradation; section headers are bold magenta with
a ◆ marker. `R` inside the modal re-collects the categories,
`↑↓`/`PgUp`/`PgDn`/`Home`/`End` scroll, `Enter`/`Esc`/`q` close.

Run:

```bash
bs run examples/sshd_wizard.sh --dry-run
bs run examples/sshd_wizard.sh --help      # keys and journal path
bs run examples/sshd_wizard.sh --verbose   # mirror the journal to stderr
```

Every exit leaves a step journal at `${TMPDIR:-/tmp}/sshd_wizard.log`
(override with `SSHD_WZ_LOG`): start, save/apply/restore results with
errors, exit. The on-disk state trace is enabled with `BS_DEBUG_TUI=1`
(`/tmp/sshd-wz-debug.log`, override with `SSHD_WZ_DEBUG_LOG`). When the
editor/pager is missing the wizard says so and keeps working; EOF on stdin
is a clean exit. On terminals smaller than 80×20 the wizard switches to a
fallback screen.
