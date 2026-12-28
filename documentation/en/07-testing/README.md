[↑ Documentation index](../README.md)

# Testing

How the BS test suite is organized, how to run it, and how to write new tests.

## Layout

All tests live in `tests/`, grouped by type:

```
tests/
├── runalltests.sh                 # Main test runner
├── testframework.sh               # Assertion helpers for writing tests
├── tui_pty.sh                     # pty harness for e2e tests (script(1))
├── validatesyntax.sh              # bash -n syntax validation
├── validateshellcheck.sh          # ShellCheck validation
├── unit/                          # Unit tests for core and lib modules
│   ├── testargsunit.sh            # core/args
│   ├── testconstunit.sh           # core/const: error codes, const::error_description
│   ├── testerrorhandlerunit.sh    # core/errorhandler: errorhandler::throw, cleanup stack
│   ├── testloaderunit.sh          # bootstrap/loader: load, re-loads, errors
│   ├── testloggerunit.sh          # core/logger: levels, formatting
│   ├── testplatformcheckunit.sh   # lib/system/platformcheck
│   ├── testps1configunit.sh       # lib/ui/ps1config
│   ├── teststreamsunit.sh         # lib/io/streams (io::streams)
│   └── testversionunit.sh         # core/version: bs::version::compare
├── integration/                   # Integration tests (mocked)
│   ├── testvkapi.sh               # lib/integration/vkapi (curl mock)
│   ├── testvkmusic.sh             # lib/integration/vkmusic (curl/vkapi mocks, isolated HOME)
│   └── testwireguard.sh           # lib/integration/wireguard — requires root, see below
├── e2e/                           # E2E tests: TUI through a real pty and wizard CLI
│   │                              # surfaces; pty cases skip without script(1)/timeout(1)
│   ├── testtuiptye2e.sh           # examples/tui_showcase.sh — the TUI layer
│   ├── testwidgetsptye2e.sh       # examples/widgets_showcase.sh — 0.34 widgets
│   └── testwizardclie2e.sh        # CLI surfaces of the sshd/fail2ban/bootloader/locale wizards
├── data/
│   └── testdataprocessor.sh       # lib/data/dataprocessor (jq/xmllint/pyyaml)
├── frameworks/
│   └── testframeworksintegration.sh # lib/frameworks/frameworksintegration
├── network/
│   └── testsshnetwork.sh          # lib/network/sshnetwork (ssh/scp/rsync/nmap mocks)
├── status/
│   └── testps1status.sh           # lib/status/ps1status
├── audit/
│   └── testsystemaudit.sh         # lib/audit/systemaudit — requires root, see below
└── demos/
    └── testps1configdemo.sh       # ps1config module demo
```

## Running the full suite

```bash
bash tests/runalltests.sh        # from the project root (serial)
cd tests && bash runalltests.sh  # or from tests/
bash tests/runalltests.sh --jobs 8   # parallel workers
BS_TEST_JOBS=8 bash tests/runalltests.sh  # same, via environment
bash tests/runalltests.sh --filter gpu   # only tests with «gpu» in the path (OR, case-insensitive)
```

Paths are resolved from the script location, so the run works from any directory. The runner walks the directories in this order: `unit`, `integration`, `e2e`, `data`, `frameworks`, `network`, `status`, `audit`, `demos`, then prints a summary (total / passed / failed / skipped) and exits `0` if nothing failed, `1` otherwise. An unknown option exits with code `2`. Serial is the default; `--jobs N` / `BS_TEST_JOBS=N` enables isolated parallel workers with parent-side result aggregation. `--filter PATTERN` (repeatable, OR) restricts the run to tests whose path relative to `tests/` contains the pattern (case-insensitive); if nothing matches, the exit code is `2`.

The default run needs no root and writes nothing to `/etc` or the real `~/.config`: modules that touch the home directory are tested in an isolated temporary `HOME`.

### Parallel task execution

`lib/io/parallel` runs callback maps or task files with a bounded worker pool.
Results are written as `NNNN.out`, `NNNN.err` and `NNNN.rc`; the function's
stdout stays clean.

```bash
load "lib/io/parallel"
io::parallel::map --jobs 4 --out-dir results -- my_worker item1 item2
io::parallel::run --jobs 4 --scheduler fifo --out-dir results -- tasks.txt
```

The module is `@shell bash4,zsh`. Schedulers: `pid` (default, no
scheduler-specific dependency), `fifo` (`mkfifo`), `xargs` (reserved stub,
returns `E_ERROR`).
See [io::parallel](../03-modules/io-parallel.md) for the full contract.

### Destructive / root-requiring tests

Two tests are skipped by default with an explicit message:

- `integration/testwireguard.sh` — writes to `/etc/wireguard` and `/var/backups/wireguard`, brings up network interfaces; requires root.
- `audit/testsystemaudit.sh` — replaces `/etc/ssh/sshd_config` and `/etc/security/pwquality.conf`; requires root.

Run them only explicitly and only as root:

```bash
sudo bash tests/runalltests.sh --with-root
```

With `--with-root` but without root privileges they are still skipped (with the reason `EUID != 0`).

## Running a single test

Every test file is a standalone script:

```bash
bash tests/unit/testloggerunit.sh        # from the root
cd tests/unit && bash testloggerunit.sh  # or from the test's directory
```

## Writing a test

Test files source `tests/testframework.sh`, which provides assertions and counters:

| Function | Purpose |
|---|---|
| `testframework::init` | Reset counters and announce the framework |
| `testframework::section "name"` | Print a section header |
| `testframework::assert_true "cond" "name"` | Pass if condition is true (`"true"`/`"false"` or a `[[ ... ]]` expression) |
| `testframework::assert_false "cmd" "name"` | Pass if the command fails |
| `testframework::assert_equal "expected" "$actual" "name"` | String equality |
| `testframework::assert_file_exists "path" "name"` | File exists |
| `testframework::assert_command "cmd" "name"` | Command exits with 0 |
| `testframework::skip "name" "reason"` | Skip a check this environment cannot run (root, a missing tool); printed, counted and listed by `runalltests.sh`, never a pass |
| `testframework::is_root` | True under root (file modes do not stop root) |
| `testframework::summary` | Print totals; returns 0 when nothing failed |

The framework also prepares the environment: under a non-UTF-8 locale (POSIX/C,
common in containers and CI) it switches `LC_CTYPE` to a UTF-8 locale and says so
in one line, because glyph and frame-width checks need character counting; and it
turns off git commit signing for the temporary repositories tests create.

A typical test (pattern used by the real unit tests):

```bash
#!/usr/bin/env bs
set -euo pipefail

readonly TEST_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"   # needed by lib modules

main() {
    print_header "My Tests"
    testframework::init

    testframework::section "Section"
    testframework::assert_true "true" "True condition"
    testframework::assert_false "false" "Command fails"
    testframework::assert_equal "expected" "${result}" "Equality"
    testframework::assert_file_exists "${BS_PROJECT_ROOT}/bs" "File exists"
    testframework::assert_command "ls /tmp" "Command succeeds"

    testframework::summary
}

main "$@"
```

Notes:

- Increment counters as `((++var))`: `((var++))` returns status 1 at zero and kills the script under `set -e`.
- If a module writes to `~/.config` or `~/Music`, export an isolated `HOME=$(mktemp -d)` **before** sourcing the module — readonly paths are derived from `HOME`.
- In your own checks prefer the idioms from `core/utils.sh` over raw redirections: `utils::has cmd` instead of `command -v cmd >/dev/null 2>&1`, `utils::quiet cmd` instead of `>/dev/null 2>&1`, `utils::quiet_err cmd` instead of `2>/dev/null`, `utils::ignore cmd` instead of `>/dev/null 2>&1 || true`.

## Tests of the `@shell` tiers

Modules labelled `# @shell posix` must work in six shells, so their tests run the code in every installed shell and compare the answers.

- **One shared list of shells** — `testframework::posix_shells`: `bash zsh dash ash ksh mksh`, one path per line. A real `ash` is used; without one, the `busybox ash` applet through a tiny launcher. A missing shell is printed as `skip: … is not installed` and goes to the report as "not verified", never skipped silently.
- **A portable test per module** — `tests/unit/test<module>portableunit.sh` for every `posix` file of `core/` (models: `testquietportableunit.sh`, `testfmtportableunit.sh`, `testloggerportableunit.sh`, `testcalcportableunit.sh`): parse (`X -n`), `shellcheck -s sh`, behaviour under `env -i` in every shell and the `::` aliases in bash and zsh.
- **`testposixtierunit.sh`** — runs `check_posix_tier.sh` and requires every `posix` file of `core/` to have its portable test.
- **`check_posix_tier.sh`** (`.agents/skills/bs-shell-abstraction/scripts/`) — proves that bash does not take part in the `posix` tier: parse in non-bash shells, no bash-only constructs, a run of the tier in dash with a `PATH` that has no bash.
- **Shells in the other tests**: `testshellunit.sh`, `testtrampolineunit.sh`, `testshellstrictunit.sh`, `testshebangunit.sh`, `testcallbridgeunit.sh` use the same list; `probe_shells.sh` shows what each shell can do.

Traps these tests found: Fedora's bash sources `~/.bashrc` even for `bash -c` when its stdin is a socket, and then `PATH` is spoiled (in tests with `env -i bash -c` add `</dev/null`); `$(( ))` arithmetic is 32-bit in `mksh` (do big numbers in `awk`); `local -r a b` makes `b` read-only too; `bs` scripts have a strict `IFS`, so split words explicitly (`IFS=' ' read -ra`).

## Syntax validation

```bash
bash tests/validatesyntax.sh
```

Runs `bash -n` over the required entry points (`bs`, `boot.sh`, `install.sh`, `bootstrap/init.sh`, `bootstrap/loader.sh`) and every `*.sh` file in `core/`, `lib/`, `install/`, and `tests/`. Exits `1` on any syntax error or missing required file, `0` otherwise.

## ShellCheck validation

```bash
bash tests/validateshellcheck.sh             # errors only
bash tests/validateshellcheck.sh --warnings  # + informational warnings
```

Runs `shellcheck -s bash` over all `*.sh` files plus the `bs` script (`-s bash` because the `#!/usr/bin/env bs` shebang is unknown to ShellCheck). Error severity is mandatory: any error exits `1`. Warnings are informational and do not fail the run. If ShellCheck is not installed locally, the script skips with exit code `0` (CI installs it).

## CI

`.github/workflows/ci.yml` runs on every push and pull request, with two jobs:

- **lint** (`ubuntu-latest`) — installs ShellCheck, then runs `bash tests/validatesyntax.sh` and `bash tests/validateshellcheck.sh`.
- **tests** — runs `bash tests/runalltests.sh` inside distribution containers (`fail-fast: false`):

| Matrix entry | Image | Bash |
|---|---|---|
| ubuntu, bash 5.x | `ubuntu:latest` | 5.x |
| debian stable, bash 5.x | `debian:stable` | 5.x |
| almalinux 9, bash 5.1 | `almalinux:9` | 5.1 |
| almalinux 8, bash 4.4 (minimum) | `almalinux:8` | 4.4 — the framework minimum version |

Each container first installs the test dependencies (`git`, `procps`/`procps-ng`, `jq`, `curl`, `openssl`, `python3-yaml`/`python3-pyyaml`, `iproute2`/`iproute`, `nmap`, `rsync`, `openssh-client(s)`, `bc`, and related tools).

## Debugging

```bash
export BS_LOG_LEVEL=DEBUG
bash tests/runalltests.sh

bash -x tests/unit/testloggerunit.sh
```

Result markers: `✓ PASSED` (green), `✗ FAILED` (red), `⊘ SKIP` (yellow, with a reason), `▶ RUNNING` (blue).
