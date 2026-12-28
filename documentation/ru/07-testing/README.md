[↑ Оглавление](../README.md)

# Тестирование

Как устроен набор тестов BS, как его запускать и как писать новые тесты.

## Структура

Все тесты находятся в `tests/` и сгруппированы по типам:

```
tests/
├── runalltests.sh                 # Основной запуск тестов
├── testframework.sh               # Функции-проверки для написания тестов
├── tui_pty.sh                     # pty-хрнесс для e2e-тестов (script(1))
├── validatesyntax.sh              # Проверка синтаксиса через bash -n
├── validateshellcheck.sh          # Проверка ShellCheck
├── unit/                          # Модульные тесты core и lib
│   ├── testargsunit.sh            # core/args
│   ├── testconstunit.sh           # core/const: коды ошибок, const::error_description
│   ├── testerrorhandlerunit.sh    # core/errorhandler: errorhandler::throw, cleanup-стек
│   ├── testloaderunit.sh          # bootstrap/loader: load, повторы, ошибки
│   ├── testloggerunit.sh          # core/logger: уровни, форматирование
│   ├── testplatformcheckunit.sh   # lib/system/platformcheck
│   ├── testps1configunit.sh       # lib/ui/ps1config
│   ├── teststreamsunit.sh         # lib/io/streams (io::streams)
│   └── testversionunit.sh         # core/version: bs::version::compare
├── integration/                   # Интеграционные тесты (на моках)
│   ├── testvkapi.sh               # lib/integration/vkapi (мок curl)
│   ├── testvkmusic.sh             # lib/integration/vkmusic (моки curl/vkapi, изолированный HOME)
│   └── testwireguard.sh           # lib/integration/wireguard — требует root, см. ниже
├── e2e/                           # E2E-тесты: TUI через настоящий pty и CLI-поверхности
│   │                              # визардов; pty-кейсы пропускаются без script(1)/timeout(1)
│   ├── testtuiptye2e.sh           # examples/tui_showcase.sh — TUI-слой
│   ├── testwidgetsptye2e.sh       # examples/widgets_showcase.sh — виджеты 0.34
│   └── testwizardclie2e.sh        # CLI-поверхности визардов sshd/fail2ban/bootloader/locale
├── data/
│   └── testdataprocessor.sh       # lib/data/dataprocessor (jq/xmllint/pyyaml)
├── frameworks/
│   └── testframeworksintegration.sh # lib/frameworks/frameworksintegration
├── network/
│   └── testsshnetwork.sh          # lib/network/sshnetwork (моки ssh/scp/rsync/nmap)
├── status/
│   └── testps1status.sh           # lib/status/ps1status
├── audit/
│   └── testsystemaudit.sh         # lib/audit/systemaudit — требует root, см. ниже
└── demos/
    └── testps1configdemo.sh       # Демо модуля ps1config
```

## Запуск всего набора

```bash
bash tests/runalltests.sh        # из корня проекта (последовательно)
cd tests && bash runalltests.sh  # или из каталога tests/
bash tests/runalltests.sh --jobs 8   # параллельные воркеры
BS_TEST_JOBS=8 bash tests/runalltests.sh  # то же через окружение
bash tests/runalltests.sh --filter gpu   # только тесты с «gpu» в пути (OR, регистр не важен)
```

Пути вычисляются от расположения скрипта, поэтому прогон работает из любого каталога. Раннер обходит каталоги в порядке: `unit`, `integration`, `e2e`, `data`, `frameworks`, `network`, `status`, `audit`, `demos`, затем выводит сводку (всего / пройдено / провалено / пропущено) и завершается с кодом `0`, если провалов нет, иначе `1`. Неизвестная опция — код выхода `2`. По умолчанию последовательный режим; `--jobs N` / `BS_TEST_JOBS=N` включает изолированные параллельные воркеры со сбором результатов в родителе. `--filter PATTERN` (повторяемо, OR) ограничивает прогон тестами, чей путь относительно `tests/` содержит шаблон (регистр не важен); если совпадений нет — код выхода `2`.

Обычный прогон не требует root и ничего не пишет в `/etc` или реальный `~/.config`: модули, работающие с домашним каталогом, тестируются в изолированном временном `HOME`.

### Параллельный запуск задач

`lib/io/parallel` выполняет callback-map или файл задач через ограниченный пул
воркеров. Результаты записываются в `NNNN.out`, `NNNN.err` и `NNNN.rc`; stdout
самой функции остаётся чистым.

```bash
load "lib/io/parallel"
io::parallel::map --jobs 4 --out-dir results -- my_worker item1 item2
io::parallel::run --jobs 4 --scheduler fifo --out-dir results -- tasks.txt
```

Модуль относится к ярусу `@shell bash4,zsh`. Планировщики: `pid` (по умолчанию,
без зависимости, специфичной для планировщика), `fifo` (`mkfifo`), `xargs`
(зарезервированная заглушка, возвращает `E_ERROR`). Полный контракт — [io::parallel](../03-modules/io-parallel.md).

### Деструктивные тесты, требующие root

Два теста по умолчанию пропускаются с явным сообщением:

- `integration/testwireguard.sh` — пишет в `/etc/wireguard` и `/var/backups/wireguard`, поднимает сетевые интерфейсы; требует root.
- `audit/testsystemaudit.sh` — подменяет `/etc/ssh/sshd_config` и `/etc/security/pwquality.conf`; требует root.

Запуск — только явно и только под root:

```bash
sudo bash tests/runalltests.sh --with-root
```

С `--with-root`, но без прав root, они всё равно пропускаются (с причиной `EUID != 0`).

## Запуск одного теста

Каждый тестовый файл — самостоятельный скрипт:

```bash
bash tests/unit/testloggerunit.sh        # из корня
cd tests/unit && bash testloggerunit.sh  # или из каталога теста
```

## Написание теста

Тестовые файлы подключают `tests/testframework.sh`, который предоставляет проверки и счётчики:

| Функция | Назначение |
|---|---|
| `testframework::init` | Сбросить счётчики и объявить старт фреймворка |
| `testframework::section "имя"` | Вывести заголовок раздела |
| `testframework::assert_true "усл" "имя"` | Проходит, если условие истинно (`"true"`/`"false"` или выражение `[[ ... ]]`) |
| `testframework::assert_false "команда" "имя"` | Проходит, если команда завершается с ошибкой |
| `testframework::assert_equal "ожид" "$факт" "имя"` | Равенство строк |
| `testframework::assert_file_exists "путь" "имя"` | Файл существует |
| `testframework::assert_command "команда" "имя"` | Команда завершается с кодом 0 |
| `testframework::skip "имя" "причина"` | Пропустить проверку, которую нельзя выполнить в этом окружении (root, нет утилиты); печатается, считается и попадает в список `runalltests.sh`, но не считается пройденной |
| `testframework::is_root` | Истина под root (права файлов root не останавливают) |
| `testframework::summary` | Вывести итоги; возвращает 0, если провалов нет |

Фреймворк также готовит окружение: в не-UTF-8-локали (POSIX/C, частой в
контейнерах и CI) он переключает `LC_CTYPE` на UTF-8-локаль и сообщает об этом
одной строкой, потому что проверкам символов и ширины рамок нужен подсчёт
символов; и отключает подпись git-коммитов во временных репозиториях тестов.

Типичный тест (шаблон реальных модульных тестов):

```bash
#!/usr/bin/env bs
set -euo pipefail

readonly TEST_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly BS_PROJECT_ROOT="$(cd "${TEST_SCRIPT_DIR}/../.." && pwd)"

source "${TEST_SCRIPT_DIR}/../testframework.sh"

export BS_SILENT=1
source "${BS_PROJECT_ROOT}/bootstrap/init.sh"
export BS_HOME="${BS_PROJECT_ROOT}"   # нужен lib-модулям

main() {
    print_header "My Tests"
    testframework::init

    testframework::section "Раздел"
    testframework::assert_true "true" "True condition"
    testframework::assert_false "false" "Command fails"
    testframework::assert_equal "expected" "${result}" "Equality"
    testframework::assert_file_exists "${BS_PROJECT_ROOT}/bs" "File exists"
    testframework::assert_command "ls /tmp" "Command succeeds"

    testframework::summary
}

main "$@"
```

Замечания:

- Счётчики инкрементируйте как `((++var))`: `((var++))` возвращает код 1 при нулевом значении и убивает скрипт с `set -e`.
- Если модуль пишет в `~/.config` или `~/Music`, экспортируйте изолированный `HOME=$(mktemp -d)` **до** подключения модуля — readonly-пути вычисляются из `HOME`.
- В собственных проверках используйте идиомы из `core/utils.sh` вместо «сырых» перенаправлений: `utils::has cmd` вместо `command -v cmd >/dev/null 2>&1`, `utils::quiet cmd` вместо `>/dev/null 2>&1`, `utils::quiet_err cmd` вместо `2>/dev/null`, `utils::ignore cmd` вместо `>/dev/null 2>&1 || true`.

## Тесты ярусов `@shell`

Модули с меткой `# @shell posix` должны работать в шести оболочках, поэтому их тесты гоняют код во всех установленных оболочках и сравнивают ответы.

- **Общий список оболочек** — `testframework::posix_shells`: `bash zsh dash ash ksh mksh`, по одному пути в строке. `ash` берётся настоящая, а при её отсутствии — апплет `busybox ash` через маленький лаунчер. Отсутствующая оболочка печатается как `skip: … не установлен` и попадает в отчёт «не проверено», а не пропускается молча.
- **Переносимый тест модуля** — `tests/unit/test<модуль>portableunit.sh` для каждого `posix`-файла `core/` (образцы: `testquietportableunit.sh`, `testfmtportableunit.sh`, `testloggerportableunit.sh`, `testcalcportableunit.sh`): разбор файла (`X -n`), `shellcheck -s sh`, поведение под `env -i` в каждой оболочке и псевдонимы `::` в bash и zsh.
- **`testposixtierunit.sh`** — запускает `check_posix_tier.sh` и требует, чтобы у каждого `posix`-файла `core/` был свой переносимый тест.
- **`check_posix_tier.sh`** (`.agents/skills/bs-shell-abstraction/scripts/`) — доказывает, что bash в ярусе `posix` не участвует: разбор в не-bash оболочках, запрет bash-конструкций, запуск яруса в dash с `PATH` без bash.
- **Оболочки в остальных тестах**: `testshellunit.sh`, `testtrampolineunit.sh`, `testshellstrictunit.sh`, `testshebangunit.sh`, `testcallbridgeunit.sh` используют тот же список; `probe_shells.sh` показывает, что умеет каждая оболочка.

Ловушки, найденные этими тестами: bash из Fedora читает `~/.bashrc` даже в `bash -c`, если его stdin — сокет, и тогда `PATH` портится (в тестах с `env -i bash -c` ставьте `</dev/null`); арифметика `$(( ))` в `mksh` 32-битная (большие числа считают в `awk`); `local -r a b` делает `b` тоже read-only; в скриптах `bs` строгий `IFS`, поэтому слова делят явно (`IFS=' ' read -ra`).

## Проверка синтаксиса

```bash
bash tests/validatesyntax.sh
```

Выполняет `bash -n` для обязательных точек входа (`bs`, `boot.sh`, `install.sh`, `bootstrap/init.sh`, `bootstrap/loader.sh`) и всех `*.sh` файлов в `core/`, `lib/`, `install/` и `tests/`. Код выхода `1` при любой ошибке синтаксиса или отсутствующем обязательном файле, иначе `0`.

## Проверка ShellCheck

```bash
bash tests/validateshellcheck.sh             # только ошибки
bash tests/validateshellcheck.sh --warnings  # + информационные предупреждения
```

Прогоняет `shellcheck -s bash` по всем `*.sh` файлам и скрипту `bs` (`-s bash`, потому что shebang `#!/usr/bin/env bs` неизвестен ShellCheck). Уровень error обязателен: любая ошибка — код выхода `1`. Предупреждения информационны и не роняют прогон. Если ShellCheck локально не установлен, скрипт честно пропускается с кодом `0` (в CI он устанавливается).

## CI

`.github/workflows/ci.yml` запускается на каждый push и pull request, два job:

- **lint** (`ubuntu-latest`) — устанавливает ShellCheck, затем выполняет `bash tests/validatesyntax.sh` и `bash tests/validateshellcheck.sh`.
- **tests** — выполняет `bash tests/runalltests.sh` в контейнерах дистрибутивов (`fail-fast: false`):

| Запись матрицы | Образ | Bash |
|---|---|---|
| ubuntu, bash 5.x | `ubuntu:latest` | 5.x |
| debian stable, bash 5.x | `debian:stable` | 5.x |
| almalinux 9, bash 5.1 | `almalinux:9` | 5.1 |
| almalinux 8, bash 4.4 (minimum) | `almalinux:8` | 4.4 — минимальная версия фреймворка |

В каждом контейнере сначала устанавливаются зависимости тестов (`git`, `procps`/`procps-ng`, `jq`, `curl`, `openssl`, `python3-yaml`/`python3-pyyaml`, `iproute2`/`iproute`, `nmap`, `rsync`, `openssh-client(s)`, `bc` и сопутствующие утилиты).

## Отладка

```bash
export BS_LOG_LEVEL=DEBUG
bash tests/runalltests.sh

bash -x tests/unit/testloggerunit.sh
```

Маркеры результатов: `✓ PASSED` (зелёный), `✗ FAILED` (красный), `⊘ SKIP` (жёлтый, с причиной), `▶ RUNNING` (синий).
