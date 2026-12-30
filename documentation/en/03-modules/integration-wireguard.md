[↑ Documentation table of contents](../README.md)

# `wireguard` module (integration)

`lib/integration/wireguard.sh` — WireGuard management: key generation,
interfaces, peers, client configs, QR codes for phones, backups and
systemd autostart. On top sits the full-screen wizard
`examples/wireguard_wizard.sh` and a live read-only monitor.

Tier: **bash4 + `wg`/`wg-quick`**. The module calls the system WireGuard
binaries and `openssl`; everything that needs privileges runs as root, while
the monitor can read state without root (`wg show` details may still require
root).

Source: [lib/integration/wireguard.sh](../../../lib/integration/wireguard.sh)

## Configuration

Directories are resolved through env hooks before loading (readonly after):

| Variable | Default | Purpose |
|---|---|---|
| `BS_WIREGUARD_CONFIG_DIR` | `/etc/wireguard` | interface config directory (`<iface>.conf`) |
| `BS_WIREGUARD_BACKUP_DIR` | `/var/backups/wireguard` | backup directory |

Private keys live in `<config-dir>/keys` with mode `0600` and are never
printed nor logged. Public keys are separate `<name>_public.key` files and
may be displayed.

## Quick start

```bash
sudo bs run examples/wireguard_wizard.sh                        # menu: pick a mode
sudo bs run examples/wireguard_wizard.sh --mode server          # server without questions
bs run examples/wireguard_wizard.sh --mode client --client phone
bs run examples/wireguard_wizard.sh --monitor                    # read-only monitor
```

## Wizard

`examples/wireguard_wizard.sh` — full-screen TUI over the module. Modes:

| Mode | What it does |
|---|---|
| `server` | interface, keys, start, autostart, first client with QR |
| `peer` | add a peer to an existing interface |
| `client` | client config + QR code for a phone |
| `backup` | backup an interface config |

Options: `--iface`, `--port`, `--address`, `--dns`, `--client`, `--endpoint`,
`--dry-run` (print actions only), `--verbose` (log to stderr),
`-h`/`--help`. The wizard flow requires root; `--monitor` is dispatched
before the root check and works without it. Step log:
`${TMPDIR:-/tmp}/wireguard_wizard.log`.

### Read-only monitor

`--monitor` starts a state monitor instead of the wizard flow. It only
reads: directories and file modes, public key presence, live interface state
via `wg show` (status, peers, handshake, traffic), autostart via
`systemctl is-enabled`, and client configs. Every check degrades to an
honest "no data / нет данных" when the source is unavailable (no `wg`, no
interfaces, no privileges). Secrets are never printed: only presence, path
and file modes; a config readable by anyone but its owner produces a
warning.

```bash
bs run examples/wireguard_wizard.sh --monitor                    # TTY: live loop
bs run examples/wireguard_wizard.sh --monitor </dev/null         # non-TTY: one-shot dump
bs run examples/wireguard_wizard.sh --monitor --monitor-interval 10
```

In a TTY: `r` — refresh, `↑↓`/`j`/`k` — scroll, `Space` — pause (freezes
data and the countdown), `q` — quit. Outside a TTY (scripts, tests, logs) —
a one-shot text dump and exit. The monitor changes nothing.

## Security

- Private keys: `0600` in `<config-dir>/keys`, never printed, never logged,
  never shown by the monitor.
- A backup is created before editing a config (`backup_config` /
  `__backup_before_edit`).
- Client configs and keys are checked for permissions: a file readable by
  the group or others produces a warning.
- The wizard's `--dry-run` and `--monitor` change nothing on disk or in the
  system.

## Dependencies

- `wg`, `wg-quick` — the WireGuard kernel tooling; `openssl` — keys;
  `systemctl` — autostart.
- `qrencode` — client config QR code (the wizard degrades without it:
  a warning and the `.conf` path in the summary instead of a QR).