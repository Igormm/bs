# Обзор модулей lib

[↑ Оглавление](../README.md)

Каталог `lib/` содержит необязательные функциональные модули, построенные поверх `core/`. В отличие от `core/`, ничто здесь не загружается автоматически — скрипт загружает только нужные ему модули.

Модули загружаются функцией `load`, которая разрешает пути относительно `BS_ROOT` (расширение `.sh` опускается):

```bash
#!/usr/bin/env bs

load "core/args"
load "lib/io/streams"
load "lib/system/info"
```

Или из обычного bash-скрипта:

```bash
source bootstrap/init.sh
load "lib/data/dataprocessor"
```

Большинство модулей lib следуют одним соглашениям: функция `<module>::init`, пара `<module>::check_dependencies` / `<module>::install_dependencies` там, где нужны внешние инструменты, и справочная функция `<module>::info`. Внутри модули опираются на идиомы core, описанные в [core-utils.md](core-utils.md), — например, `utils::has cmd` вместо `command -v cmd >/dev/null 2>&1` и `utils::quiet cmd` вместо `cmd >/dev/null 2>&1`.

## io — `lib/io/`

- [streams.sh](../../../lib/io/streams.sh) — низкоуровневое управление потоками ввода-вывода: вывод, чтение, перенаправление файловых дескрипторов, каналы и определение TTY.
- [files.sh](../../../lib/io/files.sh) — высокоуровневые файловые операции: копирование, перемещение, синхронизация и удаление файлов/каталогов с dry-run и единой обработкой ошибок.
- [process.sh](../../../lib/io/process.sh) — обёртка-сторож процесса: таймаут, hang-детекция по stdout/stderr, диагностический снимок `/proc/<pid>` и `strace`.
- [parallel.sh](../../../lib/io/parallel.sh) — ограниченные callback-map и запуск файла задач с отдельными файлами результатов `.out`/`.err`/`.rc`.
- [tree.sh](../../../lib/io/tree.sh) — создать дерево файлов проекта из yaml/yml/txt/ini/csv.

Ключевые функции: `io::streams::print`, `io::streams::read_line`, `io::streams::redirect_stdout`, `io::streams::pipe`, `io::files::copy_dir`, `io::files::sync_dir`, `io::files::copy_matching`, `io::files::move`, `io::files::remove`, `io::process::guard`, `io::parallel::map`, `io::parallel::run`, `io::parallel::cancel`, `io::tree::create`.

Подробнее: [io-streams.md](io-streams.md), [io-files.md](io-files.md), [io-process.md](io-process.md), [io-parallel.md](io-parallel.md), [io-tree.md](io-tree.md)

## system — `lib/system/`

Самая большая группа: обёртки над повседневным администрированием Linux. Модули: [devices.sh](../../../lib/system/devices.sh), [display.sh](../../../lib/system/display.sh), [distro.sh](../../../lib/system/distro.sh) (определение дистрибутива), [distrologic.sh](../../../lib/system/distrologic.sh) (логика пакетов и сервисов по дистрибутивам), [info.sh](../../../lib/system/info.sh), [keyboard.sh](../../../lib/system/keyboard.sh) (раскладка + драйвер devicectl `keyboard`), [locale.sh](../../../lib/system/locale.sh) (локаль + драйвер devicectl `locale`), [logging.sh](../../../lib/system/logging.sh), [network.sh](../../../lib/system/network.sh), [packages.sh](../../../lib/system/packages.sh), [permissions.sh](../../../lib/system/permissions.sh), [platformcheck.sh](../../../lib/system/platformcheck.sh), [processes.sh](../../../lib/system/processes.sh), [routing.sh](../../../lib/system/routing.sh), [gpu.sh](../../../lib/system/gpu.sh) (диагностика и стресс GPU), [sensor.sh](../../../lib/system/sensor.sh) (сенсоры evdev + диагностика), [safety.sh](../../../lib/system/safety.sh) (dry-run / подтверждение действий), [schedule.sh](../../../lib/system/schedule.sh) (помощники at/cron), [security.sh](../../../lib/system/security.sh), [services.sh](../../../lib/system/services.sh), [system.sh](../../../lib/system/system.sh), [time.sh](../../../lib/system/time.sh), [users.sh](../../../lib/system/users.sh), [sshd.sh](../../../lib/system/sshd.sh) (серверный конфиг sshd + профили ужесточения), [fail2ban.sh](../../../lib/system/fail2ban.sh) (конфиг джейлов fail2ban + профили), [openbao.sh](../../../lib/system/openbao.sh) (сервер OpenBao: установка, TLS, systemd, init/unseal), [devicectl.sh](../../../lib/system/devicectl.sh) (движок устройств ввода: реестр драйверов + живой get/set), [devprofile.sh](../../../lib/system/devprofile.sh) (профили настроек устройств), [pointers.sh](../../../lib/system/pointers.sh) (драйвер тачпада/трекбола/трекпоинта), [utils.sh](../../../lib/system/utils.sh).

Ключевые функции: `system::distro::detect`, `system::info::all`, `system::packages::install`, `safety::execute`, `gpu::check`, `gpu::stress`, `sensor::devices`, `sensor::events`, `sensor::diagnose`, `device::list`, `device::set`, `devprofile::save`, `devprofile::apply`.

Подробнее: [system-gpu.md](system-gpu.md), [system-sensor.md](system-sensor.md), [system-sshd.md](system-sshd.md), [system-fail2ban.md](system-fail2ban.md), [system-openbao.md](system-openbao.md), [system-devices.md](system-devices.md)

## ui — `lib/ui/`

Терминальная презентация: помощники цветного вывода ([presentation.sh](../../../lib/ui/presentation.sh)), настраиваемые PS1-приглашения ([ps1config.sh](../../../lib/ui/ps1config.sh)) и тема приглашения BS ([bosatheme.sh](../../../lib/ui/bosatheme.sh)).

Ключевые функции: `presentation::header`, `presentation::table`, `ps1config::set_theme`, `bosatheme::apply`.

## tui — `lib/tui/`

Чистый bash TUI ([tui.sh](../../../lib/tui/tui.sh)): двойной буфер с diff-рендером, truecolor, парсер клавиш/мыши, виджеты (list, input, confirm, menu, progress, spinner), стек модалок.

Высокоуровневый слой для новичков ([app.sh](../../../lib/tui/app.sh)): декларативные окна и кнопки, биндинги клавиш, модалки сообщения/ввода/подтверждения, статус-бар и главный цикл — без ручного диспатча клавиш. Примеры: [app_demo.sh](../../../examples/app_demo.sh) (окно с кнопками, ~30 строк), [todo.sh](../../../examples/todo.sh) (полный todo list на `tui::app`).

Ключевые функции: `tui::app::window`, `tui::app::button`, `tui::app::bind`, `tui::app::run`, `tui::app::input_modal`, `tui::app::confirm_modal`, `tui::init`, `tui::box`, `tui::list`, `tui::key_read`, `tui::render`, `tui::quit`.

С 0.33.0: тематическая система `tui::theme::*` (семантические слоты/состояния, пресет light), целочисленная математика раскладки [layout.sh](../../../lib/tui/layout.sh) (`tui::layout::clamp/inner/anchor/split/pane/fit`), лейблы и варианты рамок у `tui::box` (`labelpos`, `label_style`, `variant`), фокусируемые панели [panel.sh](../../../lib/tui/panel.sh) (`tui::panel::define/content/focus/next/prev/state/draw`) и фокус окон/кнопок в `tui::app` (общий порядок `[окна…, кнопки…]`, TAB/стрелки, двойная рамка фокуса). E2E-проверки слоя — через настоящий pty: [tests/tui_pty.sh](../../../tests/tui_pty.sh) + [tests/e2e/](../../../tests/e2e/) + витрина [examples/tui_showcase.sh](../../../examples/tui_showcase.sh). С 0.34.0: виджеты приложений — picker-модалка с фильтром (`tui::app::picker_modal`), таблица (`tui::app::table`/`table::add`/`table::cmd`), форма (`tui::app::form` + `form::value/set/validate`), палитра команд по Ctrl-P (`tui::app::palette::add/open`) и полосы вкладок (`tui::app::tabs` + `tabs::active/set`); витрина [examples/widgets_showcase.sh](../../../examples/widgets_showcase.sh) и e2e [tests/e2e/testwidgetsptye2e.sh](../../../tests/e2e/testwidgetsptye2e.sh). Подробнее: [tui.md](tui.md).

## util — `lib/util/`

Утилиты повседневного использования: [editor.sh](../../../lib/util/editor.sh) (редактор), [pager.sh](../../../lib/util/pager.sh) (постраничный просмотр), [journal.sh](../../../lib/util/journal.sh) — NDJSON-журнал действий инструментов в XDG-state (`journal::log/path/dir/tail`, только дозапись). Подробнее: [util-journal.md](util-journal.md).

## platform — `lib/platform/`

Вектор возможностей с кэшем ([facts.sh](../../../lib/platform/facts.sh)): kernel, distro, userland, libc, `/proc`/`/sys`, пробы утилит (`grep -P`, `sed -z`, SHA-цепочка). Feature-detect, не ветвиться по `uname`. Пример: [pulse.sh](../../../examples/pulse.sh).

Ключевые функции: `platform::get`, `platform::tier`, `platform::probe`, `platform::dump`.

## rfc — `lib/rfc/`

RFC-хелперы: UUID 4/7 ([uuid.sh](../../../lib/rfc/uuid.sh)), URI, CSV.

Ключевые функции: `uuid::gen`, `uuid::gen_v7`, `uuid::validate`.

## network — `lib/network/`

- [conn/core.sh](../../../lib/network/conn/core.sh), [conn/tui.sh](../../../lib/network/conn/tui.sh) — сетевые подключения: интерфейсы, адреса, маршруты, профили NetworkManager и Wi-Fi, с полноэкранным TUI ([network-conn.md](network-conn.md)).
- [sshnetwork.sh](../../../lib/network/sshnetwork.sh) — операции по SSH в локальной сети: обнаружение устройств, удалённое выполнение команд, передача файлов и туннели.
- [vpn/](../../../lib/network/vpn/) — VPN/прокси-клиент на ядре sing-box: ссылки (VLESS/REALITY, VMess, Trojan, Shadowsocks, Hysteria2, Hysteria, TUIC, AnyTLS, SOCKS), подписки, сборка конфига, управление процессом, Clash API, замеры задержки и полноэкранный TUI. Подробнее: [network-vpn.md](network-vpn.md).

Ключевые функции: `sshnetwork::discover_devices`, `sshnetwork::execute_remote`, `sshnetwork::transfer_file`, `sshnetwork::create_tunnel`.

## data — `lib/data/`

- [dataprocessor.sh](../../../lib/data/dataprocessor.sh) — обработка и конвертация JSON, XML, CSV, YAML и TSV с запросами в стиле jq / XPath / JSONPath. Требует внешних инструментов (`jq`, `xmllint`, `python3`), устанавливаемых через `dataprocessor::install_dependencies`.

- [format.sh](../../../lib/data/format.sh) — рендер канонических записей `key=value` в `string`, `json` или `xml` через реестр форматов; без зависимостей. Используется bare-metal геттерами через `BS_OUTPUT_FORMAT`.

Ключевые функции: `dataprocessor::json::query`, `dataprocessor::xml::to_json`, `dataprocessor::csv::filter`, `dataprocessor::convert`, `format::emit`, `format::record`.

Подробнее: [data-format.md](data-format.md)

- [textclean.sh](../../../lib/data/textclean.sh) — очистка текста, вставленного из веба и чатов: 13 правил, каждое включается и выключается отдельно (ANSI-коды, невидимые символы, «умные» кавычки, HTML-сущности и теги, шум интерфейса вроде «Copy code», склейка абзацев, снятие отступа, …), и сканер `danger` для опасных команд. Команда `bs clean` ([lib/tui/clean.sh](../../../lib/tui/clean.sh)) — фильтр (`bs clean < file`) или окно для вставки, которое копирует результат через OSC 52.

Ключевые функции: `textclean::enable`, `textclean::disable`, `textclean::only`, `textclean::process`, `textclean::filter`, `textclean::danger::scan`, `textclean::copy`.

Подробнее: [data-textclean.md](data-textclean.md)

## integration — `lib/integration/`

Клиенты для внешних сервисов, VPN-инструменты, LLM, Kubernetes и коннекторы к другим системам:
- [http.sh](../../../lib/integration/http.sh) — HTTP-клиент на базе `curl`/`wget` с dry-run, таймаутами и retries.
- [openbao.sh](../../../lib/integration/openbao.sh) — API-клиент OpenBao/Vault: KV v2, токены, политики, mount, namespace.
- [llm.sh](../../../lib/integration/llm.sh) — единый клиент для OpenAI и Ollama.
- [k8s.sh](../../../lib/integration/k8s.sh) — обёртка над `kubectl` с namespace по умолчанию и dry-run.
- [vkapi.sh](../../../lib/integration/vkapi.sh) — обёртка VK API с кэшированием и ограничением частоты запросов.
- [vkmusic.sh](../../../lib/integration/vkmusic.sh) — поиск и загрузка музыки VK.
- [wireguard.sh](../../../lib/integration/wireguard.sh) — управление интерфейсами и пирами WireGuard.
- [result.sh](../../../lib/integration/result.sh) — JSON-контракт результата операций для интеграции с Go-backend, HTTP API и CI.

Ключевые функции: `http::get`, `http::post`, `http::retry`, `openbao::request`, `openbao::kv::put`, `openbao::login`, `llm::chat`, `llm::chat_file`, `k8s::pod::list`, `k8s::deployment::restart`, `k8s::apply`, `vkapi::api_call`, `vkmusic::search_and_download`, `wireguard::create_interface`, `wireguard::add_peer`, `result::run`, `result::wrap`, `result::ok`, `result::error`.

Подробнее: [integration-http.md](integration-http.md), [integration-openbao.md](integration-openbao.md), [integration-llm.md](integration-llm.md), [integration-k8s.md](integration-k8s.md), [integration-result.md](integration-result.md), [integration-wireguard.md](integration-wireguard.md)

## ts — `lib/ts/`

- [toolchain.sh](../../../lib/ts/toolchain.sh) — обнаружение и гейты валидации инструментария TypeScript: рантаймы, пакетные менеджеры по лок-файлу, инспектура проекта, гейт `tsc`/`eslint`/`prettier` с машиночитаемым выводом, диагностика окружения и проверка портов.
- [stack.sh](../../../lib/ts/stack.sh) — локальный мини-стек (`thriller`): init/up/down/status/logs.

Ключевые функции: `ts::toolchain::detect_runtime`, `ts::toolchain::lockfile_pm`, `ts::toolchain::tsc_bin`, `ts::toolchain::validate`, `ts::toolchain::doctor`, `ts::toolchain::port_free`, `ts::stack::init`, `ts::stack::up`, `ts::stack::down`.

Подробнее: [ts-toolchain.md](ts-toolchain.md), [ts-stack.md](ts-stack.md)

## polyglot — `lib/polyglot/`

- [run.sh](../../../lib/polyglot/run.sh) — запуск C, C++, Go, Rust, Python и JavaScript внутри скрипта: аргументы туда, результат обратно в переменные (`--out`, `--lines`, `--map`, `--rc`), скомпилированные программы кэшируются по хешу.

Ключевые функции: `polyglot::run`, `polyglot::languages`.

Подробнее: [polyglot.md](polyglot.md)

## frameworks — `lib/frameworks/`

- [frameworksintegration.sh](../../../lib/frameworks/frameworksintegration.sh) — прослойки совместимости, которые предоставляют идеи других bash-фреймворков (bash-it, bashinator, bashly, ShellSpec, MBFL) через единый API `frameworks::*`.

Ключевые функции: `frameworks::bashit::load_plugin`, `frameworks::bashly::parse_args`, `frameworks::shellspec::describe`, `frameworks::shellspec::run`.

## status — `lib/status/`

- [ps1status.sh](../../../lib/status/ps1status.sh) — живые индикаторы состояния, встраиваемые в PS1-приглашение: WireGuard, задержка сети, скорость загрузки, громкость, CPU/память. Компоненты включаются по отдельности и обновляются фоновым циклом мониторинга.

Ключевые функции: `ps1status::enable_component`, `ps1status::enable`, `ps1status::disable`, `ps1status::audio::toggle_mute`.

## audit — `lib/audit/`

- [systemaudit.sh](../../../lib/audit/systemaudit.sh) — аудит безопасности и соответствия Linux-хоста: конфигурация SSH, файрвол, пользователи и sudo, открытые порты, права файловой системы, сервисы. Отчёты формируются в text, JSON, CSV или XML.

Ключевые функции: `systemaudit::run`, `systemaudit::run_full`, `systemaudit::security::check_ssh_config`, `systemaudit::network::check_open_ports`.

## automation — `lib/automation.sh`

Единый высокоуровневый модуль, который собирает строительные блоки `lib/system/` в рабочие процессы вида «проверить/выполнить/удостовериться»: настройка локали и часового пояса, устройства ввода, установка display-сервера и desktop-окружения, сетевые интерфейсы и маршруты, сервисы и пакеты.

Ключевые функции: `automation::locale::set_locale`, `automation::system::manage_packages`, `automation::display::detect_desktop_environment`, `automation::network::manage_interface`.

## hw — `lib/system/hw.sh`

Информация об оборудовании в двух слоях: геттеры возвращают одно машиночитаемое значение (`system::hw::cpu_model`, `system::hw::mem_total`, ...), отчёты печатают человекочитаемые сводки. «Лингвистические» обёртки над `/proc/cpuinfo`, `free`, `lsblk`, `lspci`, `lsusb`, `dmidecode`, `hdparm`, `badblocks` и `dmesg`; каждая функция мягко деградирует при отсутствии инструмента.

Ключевые функции: `system::hw::summary`, `system::hw::cpu`, `system::hw::memory`, `system::hw::block`, `system::hw::pci`, `system::hw::dmi`, `system::hw::badblocks_scan`.

Подробности: [hw.md](hw.md)

## См. также

- [args.md](args.md) — модуль разбора аргументов `core/args`, используемый многими скриптами
- [io-streams.md](io-streams.md) — подробный справочник по `lib/io/streams`
- [core-utils.md](core-utils.md) — идиомы core-утилит (`utils::has`, `utils::quiet`, `utils::ignore`)
