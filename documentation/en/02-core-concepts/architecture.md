[↑ Documentation index](../README.md)

# Architecture

BS is a thin runtime layer **on top of bash 4.2+**: all of the `lib/` library (86
modules) and the `bootstrap/bs.sh` commands that run it are written in it. The
exception is the 27 small `@shell posix` kernel files, the entry-point prologue and the
POSIX command set in `bootstrap/cli.sh`, which run in any shell; other shells reach the
bash commands through a re-run in bash or `bs call`. It consists of two entry scripts
(`boot.sh`, `bs`) with a shared POSIX prologue, a shell registry
(`bootstrap/shell.sh`), a bootstrapper (`bootstrap/init.sh`), a module loader
(`bootstrap/loader.sh`), the always-loaded `core/` modules and the on-demand
`lib/` modules. This document describes how the pieces fit together and what
happens between a script's shebang and its exit.

## Loading flow at a glance

Read top to bottom. Three layers: the **POSIX prologue** (runs in any shell),
**stages 1–2** (`boot.sh`, `bs` — POSIX: all commands in bash 4.2+, the POSIX part elsewhere) and the **kernel**
(`bootstrap/init.sh` → `bootstrap/loader.sh` → `core/*`).

```
 someone starts:  ./boot.sh <script>   bs <cmd>   #!/usr/bin/env bs   sh install.sh
                  (from bash, zsh, dash, sh, ...: the user's shell does not matter)
                                          │
                                          ▼
 ┌─ POSIX PROLOGUE: the first lines of bs, boot.sh, install.sh ─────────────────┐
 │  · remember $0 (zsh changes $0 inside a sourced file)                        │
 │  · readlink -f → BS_ENTRY_DIR (entry point directory, links resolved)        │
 │  · . bootstrap/shell.sh          the shell registry, pure POSIX              │
 │  · bs_shell_host_ok ?  (this is bash 4.2+ in normal mode)                    │
 │        yes ──────────────────────────────► go on, costs nothing             │
 │        no  ─► . bootstrap/trampoline.sh                                      │
 │                 · loop guard: __BS_TRAMPOLINE                                │
 │                 · BS_HOST_BASH or bs_shell_host_find looks for bash 4.2+     │
 │                 · found     → exec bash <this same file> <same arguments>    │
 │                               (BS_ORIGIN_SHELL remembers the original shell) │
 │                 · not found → bilingual "what to install" message, exit 1   │
 └───────────────────────────────────────────────────────────────────────────────┘
                                          │ (now we are in bash 4.2+)
              ┌───────────────────────────┴───────────────────────────┐
              ▼                                                       ▼
   stage-1: boot.sh                                          stage-2: bs
    · . bootstrap/base.sh (pre-kernel, POSIX)                 (boot.sh execs into it)
    · bs_strict                                                      │
    · BS_ROOT: env → next to boot.sh →                               ▼
      ~/.local/lib/bs → /usr/local/lib/bs        · BS_CALLER_PATH = the caller's PATH
      (not found → exit 2)                       · source bootstrap/bs.sh:
    · exec "$BS_ROOT/bs" "$@" ─────────────────►     bs::cli::*, bs::shell::*, bs::is_main
                                                 · bs::strict (prologue checked the version)
                                                 · BS_ROOT (own dir → ~/.local/lib/bs
                                                   → $BS_SYSTEM_PREFIX/lib/bs), BS_HOME,
                                                   BS_SILENT=1
                                                 · unset BS_INITIALIZED
                                                 · source bootstrap/init.sh ──┐
                                                 · errorhandler::setup_trap   │ (below)
                                                 · --strict-shell → BS_SHELL_STRICT=1
                                                          │
                       ┌──────────────────────────────────┴───────────────┐
                       ▼                                                  ▼
                CLI dispatcher                                     shebang mode
                help version env list doctor run                   first argument is a file,
                build init-shell shebang update                    not a command → BS_SHEBANG=1
                uninstall where ... → bs::cli::*_cmd                        │
                                                                            ▼
                                                      bs::cli::run_cmd: exec a new bash
                                                       · BS_RUN_SCRIPT=<script>
                                                       · unset BS_INITIALIZED
                                                       · source bootstrap/init.sh
                                                       · bs::strict
                                                       · source <script> [args]
                                                                            │
                                                                            ▼
                                                                your script runs
                                                                load "core/args" ...
                                                                            │
                                                                            ▼
                                         exit → EXIT trap → cleanup::__run_all (LIFO)
```

### The same flow as a UML sequence diagram

The ASCII map above is static; this UML sequence diagram shows the dynamic
part — where the flow switches between shells: the prologue check
(`bs_shell_host_ok`), the trampoline's choice (stay in the current shell or
`exec` into bash) and the early `@shell` tier check that refuses a file
written for another shell.

```mermaid
sequenceDiagram
    actor U as user
    participant S as any shell<br/>bash 3.2 · zsh · dash · ash · ksh · fish · nu
    participant E as entry point<br/>bs / boot.sh<br/>POSIX prologue · bootstrap/shell.sh
    participant T as trampoline<br/>bootstrap/trampoline.sh
    participant B as bash 4.2+ found<br/>on the machine
    participant K as kernel<br/>init.sh → kernel.sh → core/ (19 modules)
    participant L as run / load path<br/>bs_cli_maybe_exec_script · bs_load

    U->>S: bs run script.sh · bs cmd · #!/usr/bin/env bs
    S->>E: start the entry point — the user's shell does not matter
    E->>E: . bootstrap/shell.sh · bs_shell_host_ok?<br/>bash family · not POSIX mode · version ≥ 4.2
    alt bash 4.2+ in normal mode
        E->>K: go on in place — costs nothing
    else another shell, or bash in POSIX mode
        E->>T: . bootstrap/trampoline.sh (loop guard __BS_TRAMPOLINE)
        alt POSIX command — bs_shell_posix_command, cli.sh serves it
            T->>K: BS_POSIX_MODE=1 · return 0 —<br/>the entry point stays in this shell (POSIX part of the kernel)
        else bash command (or bash older than 4.2)
            T->>T: bs_shell_host_find —<br/>BS_HOST_BASH → PATH → /usr/local/bin, /opt/homebrew/bin, …
            alt bash 4.2+ found
                T->>B: exec bash — the same file, the same arguments<br/>BS_ORIGIN_SHELL = the original shell
                B->>K: the prologue passes — kernel in full mode
            else nothing found
                alt the entry point runs without bash (BS_POSIX_ENTRY)
                    T->>K: return 0 — carry on in this shell (POSIX part)
                else no — explain instead of "Bad substitution"
                    T-->>U: bilingual "what to install" message · exit 1
                end
            end
        end
    end
    K->>K: kernel.sh — loader + 19 core/ modules + config<br/>BS_INITIALIZED=1
    opt sourcing a script or a module — early @shell tier check
        L->>L: the file's @shell label vs the runtime shell<br/>bs_cli_maybe_exec_script (bs run, shebang — before exec)<br/>bs_load_full_tier_check (load — full kernel)
        alt the tier fits
            L-->>U: the script runs in a new bash · the module is loaded
        else the tier does not fit (e.g. @shell nu in bash)
            L-->>U: BS: [ERROR] … bilingual —<br/>bs run: exit 2 · load: return 1
        end
    end
    note over U,B: fish and nu cannot source POSIX code —<br/>they reach kernel functions through the bridge: bs call FUNCTION ARGS
```

### The kernel: what `bootstrap/init.sh` does

```
 source bootstrap/init.sh
   │
   ├─ BS_BOOTSTRAP_DIR (bash: path of the file; zsh: %x; others: BS_ENTRY_DIR / BS_ROOT)
   ├─ source bootstrap/base.sh  (pre-kernel, POSIX); in bash also bootstrap/bs.sh
   ├─ BS_INITIALIZED set and bs::guard exists? → return 0   (idempotency)
   ├─ BS_ROOT (given, else the parent of bootstrap/ that holds the bs file)
   ├─ BS_KERNEL_MODE: full (bash 4.2+) or posix (dash, ash, ksh, mksh, zsh); an older bash is refused
   ├─ bs::append_local_bin_to_path   (~/.local/bin in the PATH of this process)
   ├─ source bootstrap/kernel.sh      (posix: the same file dash, ash, ksh, mksh, zsh source)
   │    ├─ BS_HOME (defaults to BS_ROOT); the loader appears → bs_load (load and bs::load in bash and zsh)
   │    ├─ load core/prereq first (bs_guard, bs_source_relative), then lang, const, var, store, str,
   │    │  num, msg, logger, quiet, fmt, data, errorhandler, strict, version, utils, config, attrs,
   │    │  deps, args   (20 modules)
   │    └─ bs_config_load      configuration from files and the environment
   ├─ load lib/compat/deps, lib/compat/lang, lib/compat/args   (full mode only) deps::missing_tools, str::*, arr::*, map::*, ARGS_*
   └─ BS_INITIALIZED=1
```

### The loader: what `load "lib/group/module"` does

```
 load "lib/io/streams"
   │
   ├─ BS_ROOT set and a directory?            no  → error, return 1
   ├─ already loaded (bs_load_is_loaded)?           yes → return 0
   ├─ --strict-shell: does the module's @shell tier fit BS_ORIGIN_SHELL?   no → refuse
   ├─ module already on the load stack?        yes → circular dependency, return 1
   ├─ push onto the load stack
   ├─ for each dependency in "# @depends" → load (recursive); failure → return 1
   ├─ BS_CURRENT_FILE=<file>; source ${BS_ROOT}/lib/io/streams.sh
   ├─ pop from the load stack (on error too)
   └─ add path to the registry of loaded modules
```

## The kernel by tiers: what every shell gets

The kernel is neither "bash only" nor "POSIX only": each `core/` file carries a
`# @shell posix` or `# @shell bash4` label, and that label says where it runs.
The labels are checked by `bash .agents/skills/bs-shell-portability/scripts/tier_scan.sh`;
what was really run is in the priority table of
[shell-portability](../08-development/shell-portability.md).

| Tier | `core/` files | Runs directly in | How the other shells get it |
|---|---|---|---|
| `posix` (27) | `prereq`, `guard`, `const`, `version`, `quiet`, `fmt`, `logger`, `calc`, `data`, `utils`, `deps`, `errorhandler`, `config`, `lang`, `args`, `args-completion`, `var`, `str`, `num`, `msg`, `var-schema`, `store`, `regex`, `object`, `cache`, `strict`, `attrs` | bash, zsh, dash, busybox ash, ksh93, mksh (verified by running) | — (they source it themselves) |
| `bash4` (87) | **all of `lib/`**, every module | bash 4.2+ only (no `lib/` module is POSIX) | for a command that needs it the entry point finds bash and re-runs itself (trampoline); kernel functions — the `bs call` command |

No `core/` file is `bash4` any more: `repl` moved to `lib/ui/repl`, and what needs real bash arrays (the rest of `lang`, `deps::missing_tools`, `ARGS_PARAMS`/`ARGS_FLAGS`/`ARGS_REST` of `args::parse`) lives in the bridges `lib/compat/lang`, `lib/compat/deps` and `lib/compat/args`, outside the kernel.

What makes it "available to all":

1. **Any shell runs `bs` and scripts with `#!/usr/bin/env bs`**: the entry-point
   prologue is POSIX and re-runs the file in bash 4.2+ when needed.
2. **The POSIX tier is sourced directly** from bash, zsh, dash, ash, ksh, mksh:
   constants, the version, `bs_utils_has`/`bs_utils_quiet` and the rest, the shell
   registry (`bootstrap/shell.sh`), shebang management (`bootstrap/shebang.sh`).
3. **The bridge `bs call [--load MODULE] FUNCTION [ARGS]`** calls any kernel
   function from fish, nushell and other shells with another syntax; the
   function runs in bash, the output and the exit code go back to the caller.

What the kernel does **not** promise: to run `lib/`, the bridges `lib/compat/*` and the
commands of `bootstrap/bs.sh` (the `bash4` files) in dash, ash, ksh, mksh, fish or nushell. They need
associative arrays, namerefs and `=~` with `BASH_REMATCH`, which are missing or
behave differently there. Shells without a real run (nushell, oksh, osh) are
not considered verified. All 27 `core/` files are `posix` now; they moved one by one (`calc`, `quiet`, `fmt`, `logger`, `data`,
`utils`, `deps`, `errorhandler`, `config` (its associative array `BS_CONFIG` became the data-layer map `bs_config`), `lang` (the predicates `bs_is_*`), `args` (the tree, the flags and the parse result live in the data layer; the bash arrays `ARGS_PARAMS`, `ARGS_FLAGS`, `ARGS_REST` are filled by `lib/compat/args`) and the new base modules `var`, `str`, `num`, `msg`); the other bash language primitives (`str::*`, `arr::*`, `map::*`, introspection) moved out of `lang` into `lib/compat/lang`; `repl` is outside the kernel.

## Stage 0: POSIX prologue and the `trampoline`

The entry points (`bs`, `boot.sh`, `install.sh`) start with the same short
prologue that any shell can parse (dash, ash, zsh, ksh, bash). Without it
`sh install.sh`, `dash ./bs` or bash 3.2 would die with "Bad substitution"
before the first useful line.

| What | Where | Why |
|---|---|---|
| `BS_ENTRY_DIR` | prologue | the entry point directory with symlinks resolved; `BS_ROOT` and `bootstrap/` are found from it |
| `bootstrap/shell.sh` | shell registry | POSIX answers: which shell this is, can it be the host (`bs_shell_host_ok`), where bash 4.2+ is (`bs_shell_host_find`), which commands need no bash (`bs_shell_posix_command`), the tier |
| `bootstrap/trampoline.sh` | re-run or stay | a bash command: `exec` into the bash found, same file and arguments; a POSIX command of `bs`/`boot.sh`: return and stay in the current shell; otherwise a message about what to install |
| `BS_POSIX_CMDS` | entry point | `bs` and `boot.sh` allow the trampoline to keep POSIX commands native; `install.sh` does not set it and still goes to bash |
| `BS_POSIX_MODE` | trampoline | internal: the current process must use the POSIX kernel even when the interpreter is bash in POSIX mode |
| `BS_HOST_BASH` | environment | force the bash used for the re-run; it also disables the POSIX-command shortcut |
| `BS_ORIGIN_SHELL` | environment | the shell BS was started from; set by the trampoline or by the native POSIX path; `--strict-shell` uses it |
| `__BS_TRAMPOLINE` | environment | loop guard for the re-run |

In bash 4.2+ in normal mode the prologue is one test and re-runs nothing. A
POSIX command (`bs_shell_posix_command`) also re-runs nothing when bash is
installed: it stays in dash/zsh/ksh, or uses forced POSIX mode under bash as
sh. More on `@shell posix|bash4` tiers and shells:
[shell-portability](../08-development/shell-portability.md).

## Stage 1: `boot.sh`

[boot.sh](../../../boot.sh) is a minimal pre-loader whose only job is to verify
the environment and hand control to `bs` as fast as possible:

1. **Pre-kernel namespace.** It sources `bootstrap/base.sh` — a dependency-free
   POSIX file — and enables strict mode (`bs_strict`). The POSIX prologue
   (`bs_shell_host_ok`) has already looked at the shell: a command that needs
   bash re-runs in bash 4.2+ when there is one; a POSIX command stays in the
   current shell (`BS_POSIX_ENTRY=1`, `BS_POSIX_CMDS=1`). With no bash at all,
   `boot.sh` carries on in the current shell; `bs` then decides what it can run
   there.
2. **BS_ROOT lookup**, in priority order:
   - already exported `BS_ROOT`;
   - the directory containing `boot.sh` itself, if `bs` and
     `bootstrap/init.sh` exist next to it (repository checkout);
   - the prefixes `~/.local/lib/bs` and `/usr/local/lib/bs` (installed copies).

   If nothing is found, it exits with code `2`. The same code is used when
   `${BS_ROOT}/bs` is missing or not executable.
3. **Handover.** `exec "${BS_ROOT}/bs" "$@"` replaces the process, so all
   arguments and standard streams reach stage 2 unchanged.

Exit codes: `0` — `bs` ran successfully; `1` — `bootstrap/base.sh` not found;
`2` — framework not found.

## Stage 2: `bs` — CLI and shebang interpreter

The [bs](../../../bs) script is the unified entry point. It starts with the POSIX
prologue (see the diagram), then enables strict mode through `bs::strict` and
performs the following:

- Takes its own directory from `BS_ENTRY_DIR` (set by the prologue), sources `bootstrap/bs.sh` (pre-kernel namespace)
  and enables `bs::strict`; in forced POSIX mode (`BS_POSIX_MODE=1`) it sources
  `bootstrap/cli.sh` instead. The bash 4.2+ gate has already run in the prologue
  (`bs_shell_host_ok`), before anything else is loaded. It belongs to the `bash4` tier (that is how the
  kernel starts); `@shell posix` modules, the POSIX command set and the `bs call`
  bridge do not require it.
- Pulls in `BS_VERSION` from `core/version.sh` (currently `0.34.0`); `const.sh` has no number of its own.
- Resolves `BS_ROOT` if it is not already set: first the script's own
  directory (when it contains `bootstrap/init.sh`), then
  `~/.local/lib/bs` and `/usr/local/lib/bs`.
- Exports `BS_HOME` defaulting to `BS_ROOT` (historical alias used by some
  `lib/` modules) and `BS_SILENT` defaulting to `1`, so core loading stays
  quiet and does not pollute script output.
- Sources [bootstrap/init.sh](../../../bootstrap/init.sh), which loads the
  core (see below).
- Installs the EXIT trap via `errorhandler::setup_trap`, so the cleanup stack
  (see `cleanup::add` in [core/errorhandler.sh](../../../core/errorhandler.sh))
  runs on exit.

After initialization `bs` chooses one of two modes:

- **Shebang mode.** If the first argument is a path to an existing file and is
  not one of the CLI commands, `BS_SHEBANG=1` is set and the file is executed
  through `run_cmd`. This is what makes `#!/usr/bin/env bs` work.
- **CLI mode.** Otherwise the first argument is dispatched as a command:
  `help`, `version`, `env`, `list`, `doctor`, `run <script> [args]`, `build`,
  `init-shell`, `shebang`, `update`, `uninstall`, `where` and more (the full
  list is `bs help`); the commands live in `bootstrap/bs.sh` as `bs::cli::*`.

`run_cmd` (also used by `bs run`) executes the target script in a **new bash
process**: it unsets the inherited `BS_INITIALIZED`, sources
`bootstrap/init.sh` again (so the script gets a fresh, fully initialized
environment) and then `source`s the script with its arguments.

## `bootstrap/init.sh` — core initialization

[bootstrap/init.sh](../../../bootstrap/init.sh) must be **sourced**, not
executed (it refuses to run directly). It does not enable strict mode and does
not change the caller's `IFS` — those are the entry points' responsibility.
Its steps:

1. **Idempotency.** If `BS_INITIALIZED` is already set, it returns `0`
   immediately (with a `log::debug` note when the logger is available). This
   makes repeated `source bootstrap/init.sh` calls safe.
2. **BS_ROOT resolution.** If `BS_ROOT` is unset or invalid, it is derived
   from the file's own location (the parent of `bootstrap/`), verified by the
   presence of the `bs` script. If that fails, initialization aborts with an
   error asking to set `BS_ROOT` manually.
3. **Pre-kernel namespace and the kernel mode.** Sources `bootstrap/base.sh`
   (POSIX: `bs_strict`, `bs_append_local_bin_to_path`, `bs_shell_*`) and, in
   bash, `bootstrap/bs.sh`. Then it chooses `BS_KERNEL_MODE`: `full` in bash
   4.2+, `posix` in every other shell (the 16 POSIX modules, no bridges),
   and refuses a bash older than 4.2 (`bs_shell_ensure_version`) — runtime
   detection through the shell registry, never `$SHELL` (the login shell lies
   when sourcing from another shell).
4. **PATH tweak.** `~/.local/bin` is prepended to `PATH` once
   (`bs_append_local_bin_to_path`), which covers local installs.
5. **BS_HOME.** Defaults to `BS_ROOT` if unset.
6. **Loader.** Sources `bootstrap/loader.sh` (falling back to
   `${BS_ROOT}/loader.sh`). The loader also sources `bootstrap/bs.sh` for
   direct users, so `bs::shell::*` and friends are always available.
7. **Core modules**, loaded via `load` in a fixed order:
   - `core/prereq` — first: the core primitives `bs::guard`,
     `bs::guard_loaded` and `bs::source_relative`, available a priori to all
     other modules (modules never source `prereq.sh` manually); shell
     detection helpers previously here now live in `bootstrap/bs.sh`;
   - `core/lang` — `@shell posix`: the predicates `bs_is_empty`, `bs_is_file`,
     `bs_is_dir`, `bs_is_number`, `bs_is_command`, … (`is::*` are aliases in bash
     and zsh). Introspection (`bs::func_name`, `bs::call_stack`, `bs::type_of`),
     strings (`str::*`) and collections (`arr::*`, `map::*`) moved to the bridge
     `lib/compat/lang`, which `init.sh` loads in bash;
   - `core/const` — error codes (`E_SUCCESS`, `E_ERROR`, `LIB_ERROR_*`),
     color constants, framework flags (`FRAMEWORK_DEBUG`,
     `FRAMEWORK_DRY_RUN`);
   - `core/logger` — the `log::` family (`log::info`, `log::warn`,
     `log::error`, …); `@shell posix`: the real functions are `bs_log_info`,
     `bs_log_warn`, …, and `log::*` are their aliases in bash and zsh;
   - `core/errorhandler` — `errorhandler::throw`, `errorhandler::setup_trap`,
     the cleanup stack (`cleanup::add`) and exit helpers (`bs::exit`,
     `error::exit`);
   - `core/version` — `BS_VERSION` / `BS_NAME` exports and
     `bs::version::*` helpers;
   - `core/quiet` (`@shell posix`) — the silence idioms `utils::has`,
     `utils::quiet`, `utils::quiet_out`, `utils::quiet_err`, `utils::ignore`, `utils::attempt`
     (replacements for `command -v … >/dev/null 2>&1`, `>/dev/null 2>&1`, `>/dev/null`,
     `2>/dev/null`, `>/dev/null 2>&1 || true` and `2>/dev/null || true`
     respectively); the real names are `bs_utils_has`, `bs_utils_quiet`, …;
   - `core/fmt` (`@shell posix`) — sizes and timestamps: `utils::human_size`,
     `utils::head_bytes`, `utils::now_s`, `utils::now_ms`, `utils::now_float`,
     `utils::stamp`, `utils::log_stamp` (the real names are `fmt_*`);
   - `core/data` (`@shell posix`) — arrays and maps for shells that have none:
     `bs_arr_*`, `bs_map_*`, `bs_quote` (built on variables and `eval`, any kind of key);
   - `core/utils` — the other environment helpers (`utils::tempfile`, `utils::split`,
     `utils::ensure_source`, …);
   - `core/config` — the unified configuration loader (`config::load`,
     `config::get`, `config::set`);
   - `core/deps` — module dependency parsing (`# @depends`).

[core/guard.sh](../../../core/guard.sh) is kept as a backward-compatible
wrapper around [core/prereq.sh](../../../core/prereq.sh).
8. **Marker.** Exports `BS_INITIALIZED=1`. Unless `BS_SILENT=1`, prints the
   bootstrap path.

Because `core/utils` is always loaded, every BS script can rely on
`utils::has`/`utils::quiet` and friends without an explicit `load`.

## Module loader: `bootstrap/loader.sh`

[bootstrap/loader.sh](../../../bootstrap/loader.sh) provides a single public
function:

```bash
load "core/args"        # sources ${BS_ROOT}/core/args.sh
load "lib/io/streams"   # sources ${BS_ROOT}/lib/io/streams.sh
```

`load` takes a path **relative to `BS_ROOT` without the `.sh` extension** and
`sources` the corresponding file. Internals:

- **Duplicate-load protection.** Loaded modules are recorded in the
  string `__bs_ld_loaded` (one module per line; it was the bash array `BS_LOADED_MODULES` — the loader runs before `core/data.sh`, so it uses no data layer; ask with `bs_load_is_loaded`); a second `load` of the same module is
  a no-op returning `0`.
- **Cycle detection.** The modules currently being loaded are kept in the
  string `__bs_ld_stack` (it was `BS_LOAD_STACK`; `bs_load_stack_size` gives its depth). If a module is requested while it is already on the
  stack, loading fails with a `circular dependency detected` error naming the
  full chain. The stack entry is always popped afterwards, including on
  failure.
- **`# @depends` directive.** Before sourcing a module, the loader greps the
  module file for the first comment line matching `@depends`, for example:

  ```bash
  # @depends core/logger, lib/system/utils
  ```

  Each listed dependency is loaded recursively first; a failed dependency
  aborts the whole load. The list may be comma- and/or space-separated and is
  parsed with a local `IFS=' '` regardless of the caller's `IFS`.
- **Error handling.** Missing `BS_ROOT`, a non-existent module file, or a
  failed `source` all produce a diagnostic on stderr and a non-zero return
  code — `load` never `exit`s the caller.
- **Alias.** `bs::load` is kept for backward compatibility and simply
  delegates to `load`.

Note: `load` is plain `source` with bookkeeping — module files are executed in
the caller's shell, so everything they define becomes available directly.

## Script lifecycle: from shebang to exit

A typical BS script looks like this:

```bash
#!/usr/bin/env bs

load "core/args"
load "lib/io/streams"

# ... script logic ...
```

Step by step:

1. The kernel starts `bs` with the script path as the first argument.
2. `bs` detects shebang mode (`BS_SHEBANG=1`) and calls `run_cmd`.
3. `run_cmd` spawns a clean bash, unsets `BS_INITIALIZED`, sources
   `bootstrap/init.sh` (full core load) and then sources the script.
4. The script pulls in additional modules with `load`. Already-loaded modules
   cost nothing thanks to the registry of loaded modules.
5. During execution the script may register cleanup functions with
   `cleanup::add <fn>`.
6. On exit — normal, via `bs::exit [code]`, or via `error::exit "msg" [code]` —
   the EXIT trap installed by `errorhandler::setup_trap` runs
   `cleanup::__run_all`, which executes the stack in LIFO order and clears it.

The alternative is manual embedding in a plain bash script (useful when you
cannot control the shebang):

```bash
#!/usr/bin/env bash
set -euo pipefail

source "${BS_ROOT:-$HOME/.local/lib/bs}/bootstrap/init.sh"
errorhandler::setup_trap   # optional: cleanup stack on exit

load "lib/io/streams"
```

`init.sh` resolves `BS_ROOT` from its own path, so sourcing it by absolute
path is enough — no prior exports are required.

## Convention: `core/` vs `lib/`

| | `core/` | `lib/` |
|---|---|---|
| Loading | always, by `bootstrap/init.sh` | on demand, via `load` |
| Layout | flat (`core/logger.sh`) | grouped in subdirectories (`lib/io/streams.sh`, `lib/system/info.sh`, …) |
| Role | runtime the framework itself needs: constants, logging, error handling, version, utils, argument parsing | domain functionality: I/O streams, system info, UI, network, data, status, … |
| Stability contract | safe to rely on in every BS script | load explicitly; mind `# @depends` |

Rules of thumb:

- Never `source lib/...` or `core/...` files directly — always use `load`,
  so dependency resolution and duplicate protection keep working.
- Put new framework-level machinery in `core/` only if `bootstrap/init.sh`
  should load it unconditionally; everything else belongs to `lib/<area>/`.
- Module files carry the `#!/usr/bin/env bs` shebang as a marker, but they are
  meant to be loaded via `load`, not executed directly.

## See also

- [core/errorhandler.sh](../../../core/errorhandler.sh) — cleanup stack and exit helpers
- [core/utils.sh](../../../core/utils.sh) — `utils::has`, `utils::quiet` and other environment helpers
- [examples/](../../../examples) — runnable scripts using the patterns above
