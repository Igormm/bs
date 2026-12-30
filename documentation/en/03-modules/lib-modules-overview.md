# Lib modules overview

[↑ Documentation index](../README.md)

The `lib/` directory contains optional feature modules built on top of `core/`. Unlike `core/`, nothing here is loaded automatically — a script loads only the modules it needs.

Modules are loaded with `load`, which resolves paths relative to `BS_ROOT` (the `.sh` extension is omitted):

```bash
#!/usr/bin/env bs

load "core/args"
load "lib/io/streams"
load "lib/system/info"
```

Or, from a plain bash script:

```bash
source bootstrap/init.sh
load "lib/data/dataprocessor"
```

Most lib modules follow the same conventions: a `<module>::init` function, a `<module>::check_dependencies` / `<module>::install_dependencies` pair where external tools are required, and a `<module>::info` help function. Internally the modules rely on the core idioms described in [core-utils.md](core-utils.md) — e.g. `utils::has cmd` instead of `command -v cmd >/dev/null 2>&1`, and `utils::quiet cmd` instead of `cmd >/dev/null 2>&1`.

## io — `lib/io/`

- [streams.sh](../../../lib/io/streams.sh) — low-level I/O stream management: printing, reading, fd redirection, pipes and TTY detection.
- [files.sh](../../../lib/io/files.sh) — high-level file operations: copying, moving, syncing, and removing files/directories with dry-run and unified error handling.
- [process.sh](../../../lib/io/process.sh) — process guard wrapper: timeout, hang detection via stdout/stderr, diagnostic snapshot of `/proc/<pid>` and `strace`.
- [parallel.sh](../../../lib/io/parallel.sh) — bounded callback maps and task-file execution with isolated `.out`/`.err`/`.rc` result files.
- [tree.sh](../../../lib/io/tree.sh) — create a project file tree from yaml/yml/txt/ini/csv.

Key functions: `io::streams::print`, `io::streams::read_line`, `io::streams::redirect_stdout`, `io::streams::pipe`, `io::files::copy_dir`, `io::files::sync_dir`, `io::files::copy_matching`, `io::files::move`, `io::files::remove`, `io::process::guard`, `io::parallel::map`, `io::parallel::run`, `io::parallel::cancel`, `io::tree::create`.

Details: [io-streams.md](io-streams.md), [io-files.md](io-files.md), [io-process.md](io-process.md), [io-parallel.md](io-parallel.md), [io-tree.md](io-tree.md)

## system — `lib/system/`

The largest group: wrappers around day-to-day Linux system administration. Modules: [devices.sh](../../../lib/system/devices.sh), [display.sh](../../../lib/system/display.sh), [distro.sh](../../../lib/system/distro.sh) (distro detection), [distrologic.sh](../../../lib/system/distrologic.sh) (per-distro package/service logic), [info.sh](../../../lib/system/info.sh), [keyboard.sh](../../../lib/system/keyboard.sh) (keymap helpers + `keyboard` devicectl driver), [locale.sh](../../../lib/system/locale.sh) (locale helpers + `locale` devicectl driver), [logging.sh](../../../lib/system/logging.sh), [network.sh](../../../lib/system/network.sh), [packages.sh](../../../lib/system/packages.sh), [permissions.sh](../../../lib/system/permissions.sh), [platformcheck.sh](../../../lib/system/platformcheck.sh), [processes.sh](../../../lib/system/processes.sh), [routing.sh](../../../lib/system/routing.sh), [gpu.sh](../../../lib/system/gpu.sh) (GPU diagnostics + stress), [sensor.sh](../../../lib/system/sensor.sh) (touch/sensor evdev access + diagnostics), [safety.sh](../../../lib/system/safety.sh) (dry-run / confirmation gate), [schedule.sh](../../../lib/system/schedule.sh) (at/cron helpers), [security.sh](../../../lib/system/security.sh), [services.sh](../../../lib/system/services.sh), [system.sh](../../../lib/system/system.sh), [time.sh](../../../lib/system/time.sh), [users.sh](../../../lib/system/users.sh), [sshd.sh](../../../lib/system/sshd.sh) (server-side sshd config + hardening profiles), [fail2ban.sh](../../../lib/system/fail2ban.sh) (fail2ban jail config + hardening profiles), [openbao.sh](../../../lib/system/openbao.sh) (OpenBao server install, TLS, systemd, init/unseal), [devicectl.sh](../../../lib/system/devicectl.sh) (input-device engine: driver registry + live get/set), [devprofile.sh](../../../lib/system/devprofile.sh) (device settings profiles), [pointers.sh](../../../lib/system/pointers.sh) (touchpad/trackball/TrackPoint driver), [utils.sh](../../../lib/system/utils.sh).

Key functions: `system::distro::detect`, `system::info::all`, `system::packages::install`, `safety::execute`, `gpu::check`, `gpu::stress`, `sensor::devices`, `sensor::events`, `sensor::diagnose`, `device::list`, `device::set`, `devprofile::save`, `devprofile::apply`.

Details: [system-gpu.md](system-gpu.md), [system-sensor.md](system-sensor.md), [system-sshd.md](system-sshd.md), [system-fail2ban.md](system-fail2ban.md), [system-openbao.md](system-openbao.md), [system-devices.md](system-devices.md)

## ui — `lib/ui/`

Terminal presentation: colored output helpers ([presentation.sh](../../../lib/ui/presentation.sh)), configurable PS1 prompts ([ps1config.sh](../../../lib/ui/ps1config.sh)), and the BS prompt theme ([bosatheme.sh](../../../lib/ui/bosatheme.sh)).

Key functions: `presentation::header`, `presentation::table`, `ps1config::set_theme`, `bosatheme::apply`.

## tui — `lib/tui/`

Pure-bash terminal UI ([tui.sh](../../../lib/tui/tui.sh)): double-buffered diff renderer, truecolor, key/mouse parser, widgets (list, input, confirm, menu, progress, spinner), modal stack.

Beginner-friendly high-level layer ([app.sh](../../../lib/tui/app.sh)): declarative windows and buttons, key bindings, message/input/confirm modals, statusbar and the main loop — no manual key dispatch. Examples: [app_demo.sh](../../../examples/app_demo.sh) (window with buttons, ~30 lines), [todo.sh](../../../examples/todo.sh) (full todo list on `tui::app`).

Key functions: `tui::app::window`, `tui::app::button`, `tui::app::bind`, `tui::app::run`, `tui::app::input_modal`, `tui::app::confirm_modal`, `tui::init`, `tui::box`, `tui::list`, `tui::key_read`, `tui::render`, `tui::quit`.

Since 0.33.0: the `tui::theme::*` theme system (semantic slots/states, light preset), the integer layout math in [layout.sh](../../../lib/tui/layout.sh) (`tui::layout::clamp/inner/anchor/split/pane/fit`), `tui::box` labels and border variants (`labelpos`, `label_style`, `variant`), the focusable panels in [panel.sh](../../../lib/tui/panel.sh) (`tui::panel::define/content/focus/next/prev/state/draw`) and window/button focus in `tui::app` (the combined `[windows…, buttons…]` order, TAB/arrows, double focus frame). The layer is verified end-to-end through a real pty: [tests/tui_pty.sh](../../../tests/tui_pty.sh) + [tests/e2e/](../../../tests/e2e/) + the [examples/tui_showcase.sh](../../../examples/tui_showcase.sh) showcase. Since 0.34.0: application widgets — a picker modal with filter (`tui::app::picker_modal`), a table (`tui::app::table`/`table::add`/`table::cmd`), a form (`tui::app::form` + `form::value/set/validate`), the Ctrl-P command palette (`tui::app::palette::add/open`) and tab strips (`tui::app::tabs` + `tabs::active/set`); the [examples/widgets_showcase.sh](../../../examples/widgets_showcase.sh) showcase and the [tests/e2e/testwidgetsptye2e.sh](../../../tests/e2e/testwidgetsptye2e.sh) e2e test. Details: [tui.md](tui.md).

## util — `lib/util/`

Everyday utilities: [editor.sh](../../../lib/util/editor.sh) (editor), [pager.sh](../../../lib/util/pager.sh) (paged viewing), [journal.sh](../../../lib/util/journal.sh) — the NDJSON journal of tool actions in XDG-state (`journal::log/path/dir/tail`, append-only). Details: [util-journal.md](util-journal.md).

## platform — `lib/platform/`

Capability vector with cache ([facts.sh](../../../lib/platform/facts.sh)): kernel, distro, userland, libc, `/proc`/`/sys`, tool probes (`grep -P`, `sed -z`, sha chain). Feature-detect, do not branch on `uname`. Example: [pulse.sh](../../../examples/pulse.sh).

Key functions: `platform::get`, `platform::tier`, `platform::probe`, `platform::dump`.

## rfc — `lib/rfc/`

RFC helpers: UUID 4/7 ([uuid.sh](../../../lib/rfc/uuid.sh)), URI, CSV.

Key functions: `uuid::gen`, `uuid::gen_v7`, `uuid::validate`.

## network — `lib/network/`

- [conn/core.sh](../../../lib/network/conn/core.sh), [conn/tui.sh](../../../lib/network/conn/tui.sh) — network connections: interfaces, addresses, routes, NetworkManager profiles and Wi-Fi, with a full-screen TUI ([network-conn.md](network-conn.md)).
- [sshnetwork.sh](../../../lib/network/sshnetwork.sh) — SSH-based operations across the local network: device discovery, remote command execution, file transfer and tunnels.
- [vpn/](../../../lib/network/vpn/) — VPN/proxy client on the sing-box core: share links (VLESS/REALITY, VMess, Trojan, Shadowsocks, Hysteria2, Hysteria, TUIC, AnyTLS, SOCKS), subscriptions, config rendering, process control, Clash API, latency tests and a full-screen TUI. Details: [network-vpn.md](network-vpn.md).

Key functions: `sshnetwork::discover_devices`, `sshnetwork::execute_remote`, `sshnetwork::transfer_file`, `sshnetwork::create_tunnel`.

## data — `lib/data/`

- [dataprocessor.sh](../../../lib/data/dataprocessor.sh) — processing and conversion of JSON, XML, CSV, YAML and TSV, with jq / XPath / JSONPath-style querying. Requires external tools (`jq`, `xmllint`, `python3`) installed via `dataprocessor::install_dependencies`.

- [format.sh](../../../lib/data/format.sh) — render canonical `key=value` records as `string`, `json`, or `xml` via a format registry; dependency-free. Used by bare-metal data getters through `BS_OUTPUT_FORMAT`.

Key functions: `dataprocessor::json::query`, `dataprocessor::xml::to_json`, `dataprocessor::csv::filter`, `dataprocessor::convert`, `format::emit`, `format::record`.

Details: [data-format.md](data-format.md)

- [textclean.sh](../../../lib/data/textclean.sh) — clean text pasted from web pages and chats with 13 rules that switch on and off one by one (ANSI codes, invisible characters, smart quotes, HTML entities and tags, UI noise such as "Copy code", unwrap, dedent, …) and a `danger` scan for risky shell commands. The `bs clean` command ([lib/tui/clean.sh](../../../lib/tui/clean.sh)) is a filter (`bs clean < file`) or a paste window that copies the result via OSC 52.

Key functions: `textclean::enable`, `textclean::disable`, `textclean::only`, `textclean::process`, `textclean::filter`, `textclean::danger::scan`, `textclean::copy`.

Details: [data-textclean.md](data-textclean.md)

## integration — `lib/integration/`

Clients for external services, VPN tooling, LLMs, Kubernetes and connectors to other systems:
- [http.sh](../../../lib/integration/http.sh) — HTTP client based on `curl`/`wget` with dry-run, timeouts and retries.
- [openbao.sh](../../../lib/integration/openbao.sh) — OpenBao/Vault API client: KV v2, tokens, policies, mounts, namespaces.
- [llm.sh](../../../lib/integration/llm.sh) — unified client for OpenAI and Ollama.
- [k8s.sh](../../../lib/integration/k8s.sh) — `kubectl` wrapper with default namespace and dry-run.
- [vkapi.sh](../../../lib/integration/vkapi.sh) — VK API wrapper with caching and rate limiting.
- [vkmusic.sh](../../../lib/integration/vkmusic.sh) — VK music search/download.
- [wireguard.sh](../../../lib/integration/wireguard.sh) — WireGuard interface and peer management.
- [result.sh](../../../lib/integration/result.sh) — JSON result contract for integrations with Go backends, HTTP APIs and CI systems.

Key functions: `http::get`, `http::post`, `http::retry`, `openbao::request`, `openbao::kv::put`, `openbao::login`, `llm::chat`, `llm::chat_file`, `k8s::pod::list`, `k8s::deployment::restart`, `k8s::apply`, `vkapi::api_call`, `vkmusic::search_and_download`, `wireguard::create_interface`, `wireguard::add_peer`, `result::run`, `result::wrap`, `result::ok`, `result::error`.

Details: [integration-http.md](integration-http.md), [integration-openbao.md](integration-openbao.md), [integration-llm.md](integration-llm.md), [integration-k8s.md](integration-k8s.md), [integration-result.md](integration-result.md), [integration-wireguard.md](integration-wireguard.md)

## ts — `lib/ts/`

- [toolchain.sh](../../../lib/ts/toolchain.sh) — detection and validation gates for the TypeScript dev toolchain: runtimes, lockfile-aware package managers, project layout, `tsc`/`eslint`/`prettier` gate with machine-readable output, doctor and port checks.
- [stack.sh](../../../lib/ts/stack.sh) — local mini stack (`thriller`): init/up/down/status/logs.

Key functions: `ts::toolchain::detect_runtime`, `ts::toolchain::lockfile_pm`, `ts::toolchain::tsc_bin`, `ts::toolchain::validate`, `ts::toolchain::doctor`, `ts::toolchain::port_free`, `ts::stack::init`, `ts::stack::up`, `ts::stack::down`.

Details: [ts-toolchain.md](ts-toolchain.md), [ts-stack.md](ts-stack.md)

## polyglot — `lib/polyglot/`

- [run.sh](../../../lib/polyglot/run.sh) — run C, C++, Go, Rust, Python and JavaScript inside a script: arguments in, result back into variables (`--out`, `--lines`, `--map`, `--rc`), compiled programs cached by hash.

Key functions: `polyglot::run`, `polyglot::languages`.

Details: [polyglot.md](polyglot.md)

## frameworks — `lib/frameworks/`

- [frameworksintegration.sh](../../../lib/frameworks/frameworksintegration.sh) — compatibility shims that expose ideas from other bash frameworks (bash-it, bashinator, bashly, ShellSpec, MBFL) through a uniform `frameworks::*` API.

Key functions: `frameworks::bashit::load_plugin`, `frameworks::bashly::parse_args`, `frameworks::shellspec::describe`, `frameworks::shellspec::run`.

## status — `lib/status/`

- [ps1status.sh](../../../lib/status/ps1status.sh) — live status indicators embedded into the PS1 prompt: WireGuard, network latency, download speed, audio volume, CPU/memory. Components are toggled individually and refreshed by a background monitor loop.

Key functions: `ps1status::enable_component`, `ps1status::enable`, `ps1status::disable`, `ps1status::audio::toggle_mute`.

## audit — `lib/audit/`

- [systemaudit.sh](../../../lib/audit/systemaudit.sh) — security and compliance auditing of a Linux host: SSH config, firewall, users/sudo, open ports, filesystem permissions, services. Reports are produced in text, JSON, CSV or XML.

Key functions: `systemaudit::run`, `systemaudit::run_full`, `systemaudit::security::check_ssh_config`, `systemaudit::network::check_open_ports`.

## automation — `lib/automation.sh`

A single high-level module that composes the `lib/system/` building blocks into check/act/verify workflows: locale and timezone setup, input devices, display server / desktop environment installation, network interfaces and routes, services and packages.

Key functions: `automation::locale::set_locale`, `automation::system::manage_packages`, `automation::display::detect_desktop_environment`, `automation::network::manage_interface`.

## hw — `lib/system/hw.sh`

Hardware information in two layers: getters return single machine-readable values (`system::hw::cpu_model`, `system::hw::mem_total`, ...), reports print human-readable summaries. Linguistic wrappers over `/proc/cpuinfo`, `free`, `lsblk`, `lspci`, `lsusb`, `dmidecode`, `hdparm`, `badblocks` and `dmesg`; every function degrades gracefully when a tool is missing.

Key functions: `system::hw::summary`, `system::hw::cpu`, `system::hw::memory`, `system::hw::block`, `system::hw::pci`, `system::hw::dmi`, `system::hw::badblocks_scan`.

Details: [hw.md](hw.md)

## See also

- [args.md](args.md) — the `core/args` argument-parsing module used by many scripts
- [io-streams.md](io-streams.md) — detailed `lib/io/streams` reference
- [core-utils.md](core-utils.md) — core utility idioms (`utils::has`, `utils::quiet`, `utils::ignore`)
