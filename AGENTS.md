# AGENTS.md — BS Framework: корневые правила ИИ-агентов / Root rules for AI agents in BS

> Точка входа для любого агента в этом репозитории. BS разрабатывается исключительно
> агентами: этот файл — контракт между человеком и агентом. Читай сверху вниз:
> §§1–4 — правила решений («что где читать, когда что делать»), §5 — рабочий
> процесс, §6 — шпаргалка ярусов, §§7–9 — каталоги (по мере надобности).
>
> Entry point for any agent working in this repository. BS is developed exclusively
> through agents; this file is the contract between the human and the agent. Read
> top to bottom: sections 1–4 are the decision rules, section 5 is the workflow,
> section 6 is the tier cheat sheet, sections 7–9 are catalogs (as needed).

## 0. Что такое BS за 30 секунд / What is BS in 30 seconds

BS — модульный фреймворк и стандартная библиотека Bash 4.2+: интерпретатор и CLI
`bs` (shebang `#!/usr/bin/env bs`), загрузчик с зависимостями
`bootstrap/loader.sh` (`load "lib/io/streams"`), posix-ядро `core/` (27 файлов,
`@shell posix`: работают в bash, zsh, dash, ash, ksh93, mksh), библиотека `lib/`
(все модули — bash4), тесты с собственным testframework (`tests/`). Внешних
зависимостей во время выполнения нет.

Полная картина: `README.md`; как всё загружается:
`documentation/{ru,en}/02-core-concepts/architecture.md`.

> BS is a modular Bash 4.2+ framework and standard library: the `bs`
> interpreter/CLI, the loader (`load "lib/io/streams"`), the POSIX kernel `core/`
> (27 files, running in any shell), the bash 4.2+ library `lib/`, tests with their
> own testframework. Full picture: `README.md` and
> `documentation/{ru,en}/02-core-concepts/architecture.md`.

## 1. Железные правила / Iron rules

1. **Сначала классифицируй, потом пиши** — что, в каком ярусе (`@shell`), куда
   ложится (§2). Входная точка любой кодовой задачи — скилл `bs-write-code`.
2. **Только через фреймворк**: `#!/usr/bin/env bs` + `load "..."`; не `source`-ить
   модули вручную; вместо сырых команд и редиректов — существующие абстракции
   (`utils::has`, `utils::quiet`, `is::*`, в posix — `bs_utils_*`, `bs_is_*`).
3. **Валидация после любого изменения** (§5, шаг 5). «Готово» без валидации — не факт.
4. **Новая публичная функция → тест + двуязычный DocBlock** (`@description`,
   `@param`, `@returns`, `@stdout`).
5. **Никакого строгого режима в модулях**: `set -euo pipefail` и `IFS` — только в
   точках входа (`strict::enable`).
6. **Минимальные изменения, атомарные коммиты** (Conventional Commits —
   `bs-commit-style`); **историю git не переписывать** (нет `rebase`, `reset`,
   `push --force` без явной просьбы).
7. **Доки en/ru синхронны**; текст запроса/промпта не протекать в код и доки;
   **докажи, потом утверждай** (оболочку без реального прогона помечай «не
   проверено», а не «поддерживается»).

> EN: classify before coding; work through the framework (`bs`, `load`, existing
> abstractions); validate every change; a new public function requires a test and a
> bilingual docblock; strict mode only in entry points; minimal atomic commits and
> never mutate git history; keep en/ru docs in sync; verify before claiming.

## 2. Куда положить код? / Where does the code go?

Три вопроса по порядку; ответ на каждый обязателен ДО кода.
Three questions in order; every answer is required BEFORE writing code.

### Вопрос 1. Кто пользователь результата? / Who consumes the result?

| Ответ | Куда |
|---|---|
| Один скрипт для себя | остаётся в самом скрипте: `examples/<name>.sh` |
| Переиспользуется несколькими скриптами | модуль библиотеки: `lib/<group>/<module>.sh` (bash4) |
| Нужно самому ядру или `lib/` | ядро: `core/<module>.sh` (posix) |
| Нужно до запуска загрузчика | `bootstrap/base.sh` (posix) или `bootstrap/bs.sh` (bash): без абстракций core/lib |
| Демонстрация функций ядра | `example_core/` |
| Установщик | `install/` + `install.sh` (работает без bash) |
| Тест | `tests/unit/` (автообнаружение) или иная директория `tests/` |

### Вопрос 2. Какая оболочка это исполняет? / Which shell runs it?

| Ответ | Ярус | Что даёт |
|---|---|---|
| Любая (bash, zsh, dash, ash, ksh93, mksh) | `@shell posix` | `core/`, слой `bootstrap/`, `install/`, прологи: `#!/bin/sh`, `bs_*`, без `local`/`[[ ]]`/массивов |
| Только bash 4.2+ | `@shell bash4` | вся `lib/`, `bootstrap/bs.sh`: `module::func`, `local`, массивы |
| bash или zsh | `@shell bash4,zsh` | список = «или»: zsh-шим (`setopt KSH_ARRAYS SH_WORD_SPLIT no_nomatch`) и доказательство: `zsh -n` + прогон |

Новый файл без метки = `bash4`. Метка `# @shell <tier> — причина` — в первых 14
строках, двуязычно. Не пиши `posix`, пока файл не разбирается `dash -n`.

### Вопрос 3. «В коде есть нюанс» — чек-лист / "The code has a subtlety" checklist

ИИ написал код, но что-то дало сбой или звучит подозрительно — проверяй по
порядку; это и есть развилки «расширение ядра / абстракция / lib»:

1. **Уже есть во фреймворке?** `bs list`, `bs repl` (`:list`, `:doc <func>`),
   доки `03-modules/`, `04-api-reference/`. Не пиши второй `quiet`/`has`.
2. **Использованы bash-конструкции** (`[[ ]]`, массивы, `local`, `=~`, ANSI-C-строки)?
   → это `bash4`: в `core/` такое нельзя. Нужен POSIX — переписывать по главе 12
   code-style-guide (скилл `bs-kernel-code`): скретч-глобалы `__bs_<модуль>_*`,
   `case`, подстановки параметров.
3. **Проверки оболочки/версии** (`BASH_SOURCE`, `$SHELL`, `BASH_VERSINFO`)? →
   вне слоя абстракции запрещено: `bs::is_main`, `bs::script_dir`, `bs::shell::*`,
   `bootstrap/shell.sh`, трамплин (скилл `bs-shell-abstraction`).
4. **Новая примитива ядра?** → `core/` + регистрация (`bootstrap/kernel.sh` или
   on-demand `load`) + `bs doctor`; функции в `bs_*` + `::`-алиасы через
   `bs_shell_alias` (скилл `bs-new-core-module`).
5. **Новый модуль библиотеки?** → `lib/<group>/` + `# @depends` + `bs::guard` +
   `bs::source_relative` + юнит-тест (скилл `bs-new-lib-module`).
6. **Класс/объект?** → модель `core/object.sh` (скилл `bs-object-class`, глава 13).
   **Регулярки?** → скилл `bs-regex`: `bs_re_*` (posix ERE) vs `regex::*` (bash4).
7. **Вывод/CLI/логирование?** → `bs-cli-style`, `bs-logging`; ввод-вывод и возврат
   значений в posix — `bs-posix-output` (code-style-guide §12.8–12.9).

**Эвристика: сомневаешься — бери ярус ниже.** Сначала скрипт, потом `lib/`; `core/`
— только когда это нужно самому ядру или `lib/` и код выражим в POSIX. Абстракция
добавляется, только когда есть второй потребитель или реальная разница оболочек/
платформ, а не «на будущее».

> EN: three questions before coding: (1) who consumes the result — a one-off stays
> in `examples/`, reusable code goes to `lib/`, kernel-needed code to `core/`,
> pre-loader code to `bootstrap/`; (2) which shell runs it — the `@shell` tier;
> (3) when the written code has a subtlety: search for an existing primitive first,
> bash constructs forbid `core/`, shell checks belong to the abstraction layer, a
> new kernel primitive needs registration, a new library module needs `@depends` +
> guard + test. When in doubt, prefer the lower layer; abstractions only for a real
> second consumer or a real shell/platform difference.

## 3. Что где читать / What to read where

| Вопрос | Где читать |
|---|---|
| Стили, naming, документация функций, posix-ядро (гл. 12), объекты (гл. 13) | `documentation/{ru,en}/code-style-guide.md` |
| Как всё загружается: точки входа, трамплин, загрузчик, ярусы | `documentation/{ru,en}/02-core-concepts/architecture.md` |
| Оболочки, ярусы `@shell`, что реально запускалось | `documentation/{ru,en}/08-development/shell-portability.md` |
| Написание модуля: `@depends`, скелет, тесты, pre-commit | `documentation/{ru,en}/08-development/README.md` |
| Core API: `log::*`, `error::*`, `cleanup::*`, коды выхода | `documentation/{ru,en}/04-api-reference/core-api.md` |
| Конкретный lib-модуль | `documentation/{ru,en}/03-modules/` + сам модуль + его тесты |
| Цветной вывод CLI | `documentation/{ru,en}/08-development/cli-output-colour.md` |
| Тесты, testframework | `documentation/{ru,en}/07-testing/` |
| Общие рекомендации | `documentation/{ru,en}/best-practices.md` |
| Работа через ИИ | `documentation/{ru,en}/08-development/ai-development.md`, `.agents/guides/using-with-ai.md` |

**Перед правкой любого модуля**: прочитай сам модуль, его `tests/unit/test<name>unit.sh`
и соседние модули той же группы. Доки en/ru синхронны — правь оба (скилл `bs-docs-sync`).

> EN: read the code-style guide for conventions, the architecture doc for loading
> and tiers, shell-portability for `@shell` claims, the development guide for module
> writing, and always the target module plus its tests before editing. Keep en/ru
> documentation in sync.

## 4. Роутер: ситуация → скилл / Router: situation → skill

Полный каталог с описаниями и tier: `.agents/skills/README.md`. Входная точка
любого кода — `bs-write-code`: классифицирует ярус и место, даёт скелеты,
делегрует профильным скиллам.

**Написать код / Write code**

| Ситуация | Скиллы |
|---|---|
| Любой «напиши скрипт/модуль/компонент/функцию» | `bs-write-code` (вход) |
| Новый lib-модуль (bash4) | `bs-new-lib-module` + промпт `.agents/prompts/lib-prompt.md` |
| Новый core-модуль (posix) | `bs-new-core-module` + промпт `.agents/prompts/core-prompt.md` |
| Функция ядра, перевод в posix | `bs-kernel-code` |
| Ввод-вывод posix: возврат значений, диагностика | `bs-posix-output` |
| Класс на объектной модели | `bs-object-class` |
| Регулярные выражения | `bs-regex` |
| Устройство/железо (evdev/sysfs) | `bs-device-module` |
| Код до загрузчика (`bootstrap/bs.sh`, прологи) | `bs-pre-kernel-namespace`, `bs-pre-kernel-boundary` |
| Тест | `bs-write-test` |
| Метаданные переменных (`@var`, `@ops`, `@global`) | `bs-variable-metadata`, `bs-variable-docs` |
| Дизайн-цепочка целиком | `bs-code-design` (brainstorm → map → plan → TDD → verify) |

**Ревью и аудит / Review and audit**

| Ситуация | Скиллы |
|---|---|
| Ревью модуля (bash-ловушки, чек-лист ядра, §11) | `bs-review-module` |
| Security-ревью (инъекции, кавычки, пути, temp) | `bs-code-review-security` |
| Аудит логики по сценариям | `bs-scenario-audit` |
| Полный аудит проекта | `bs-audit` |
| Скептическое ревью по персонам | `named-persona-adversarial-review` (импортирован) |

**Процесс / Process**

| Ситуация | Скиллы |
|---|---|
| Цикл валидации | `bs-validate` |
| Экономия контекста, compaction, продолжение сессии | `bs-context-economy` |
| Бамп версии (`core/version.sh` + CHANGELOG + доки) | `bs-version-bump` |
| Синхронизация en/ru | `bs-docs-sync` |
| Сниппеты доков против реальности кода | `bs-check-docs-code` |
| Следы AI-генерации, утечки промптов | `bs-check-artifacts` |
| Коммит | `bs-commit-style`, `bs-commit-pro` |
| Отладка (root-cause), интерактивные скрипты | `systematic-debugging`, `bs-debug-logging` |
| TUI тормозит / 60 fps | `bs-fast-tui` |
| Стиль CLI-вывода, флаги, «нечего делать», markdown | `bs-cli-style`, `bs-cli-flags-style`, `bs-cli-noop-output`, `bs-cli-markdown-style` |
| Логирование, ANSI | `bs-logging`, `bs-check-ansi` |

**Доктрина ярусов / Tier doctrine**: `bs-shell-portability`, `bs-shell-abstraction`,
`bs-docs-shell-claims`. **Toolchain**: `bs-ai-toolchain`.

## 5. Как делать: рабочий процесс / Workflow

1. **Классифицируй** (§2): что, ярус, место. Любой код — начинай со скилла
   `bs-write-code`.
2. **Прочитай** (§3): главу code-style-guide, модуль, его тесты.
3. **Реализуй**: скелет по ярусу (bs-write-code §3), конвенции (§6).
4. **Протестируй**: новая публичная функция → `tests/unit/test*unit.sh`
   (автообнаружение в `tests/runalltests.sh`); assert-ы — `testframework::assert_*`.
5. **Прогони валидацию** (обязательно ДО «готово»):

   ```bash
   bash tests/validatesyntax.sh
   bash tests/validateshellcheck.sh          # гейт: shellcheck --severity=error
   bash tests/runalltests.sh
   # для @shell posix дополнительно:
   bash .agents/skills/bs-shell-abstraction/scripts/check_posix_tier.sh
   bash .agents/skills/bs-shell-portability/scripts/tier_scan.sh --check
   # для @shell bash4,zsh:
   zsh -n FILE && реальный прогон под zsh
   ```

6. **Обнови доки**: публичный API изменился → en/ru доки + `CHANGELOG.md`;
   версия — скилл `bs-version-bump` (единый источник `core/version.sh`).
7. **Закоммить**: Conventional Commits, атомарно, история безопасна
   (`bs-commit-style`, `bs-commit-pro`). Шутка в коммите — только по просьбе.

> EN: classify → read → implement → test → validate (always the three validators,
> plus the posix-tier scripts for `@shell posix` and a real zsh run for
> `bash4,zsh`) → sync docs and CHANGELOG → commit atomically. Long test runs go to
> the background; a change is "done" only after validation passes.

## 6. Шпаргалка ярусов / Tier cheat sheet

Подробно: `.agents/skills/README.md` (таблица «Настройки по ярусам») и глава 12
`code-style-guide.md`. Ярусы имеют разные, местами противоположные настройки —
применяй колонку своего яруса, а не один набор к обоим.

| Настройка | `@shell posix` (core/, слой bootstrap/) | `@shell bash4` (lib/, bootstrap/bs.sh) |
|---|---|---|
| Shebang + строка 2 | `#!/bin/sh`, `# shellcheck shell=sh` | `#!/usr/bin/env bs`, `# shellcheck shell=bash` |
| Метка яруса | `# @shell posix — причина` (первые 14 строк) | `# @shell bash4 — причина` |
| Неймспейс | настоящие `bs_*`; `::` только через `bs_shell_alias` | `module::function`; приватные `module::__helper` |
| `local` / `[[ ]]` / массивы | **запрещены** (скретч-глобалы `__bs_*`) | разрешены (`local -r`, assoc-массивы) |
| Source Guard | `bs_guard MODULE \|\| return 0` | `bs::guard "MODULE" \|\| return 0` |
| Зависимости | `bs_source_relative` | `bs::source_relative` + `# @depends` |
| Строгий режим | никогда в модулях (только точки входа) | никогда в модулях (только точки входа) |
| Логирование / ошибки | `bs_log_*`; до логгера `printf >&2` | `log::*`; `error::throw`; `utils::quiet` |
| Строки / коллекции | `bs_str_*`, `bs_arr_*`/`bs_map_*` (core/data.sh) | `str::*`, `arr::*`/`map::*` |

zsh исполняет posix-ярус: не делит `$var` на слова, `readonly` внутри `load`
становится локальным, EXIT-ловушка из функции срабатывает при возврате, `${#s}`
в dash/mksh считает байты. Ни один файл `core/` не является bash4 — все 27 posix;
bash-примитивы (`str::*`, `arr::*`, `map::*`, `deps::missing_tools`,
`ARGS_PARAMS`/`ARGS_FLAGS`/`ARGS_REST`) живут в мостах `lib/compat/*`.

## 7. Каталог скиллов / Skills catalog

Канонический каталог с описаниями и tier — **`.agents/skills/README.md`**;
плоская раскладка `.agents/skills/<name>/SKILL.md` намеренна (обнаружение).
Группы по ярусам:

- **posix (ядро)**: `bs-kernel-code`, `bs-new-core-module`, `bs-posix-output`
- **bash4 (lib/)**: `bs-new-lib-module`, `bs-device-module`, `bs-debug-logging`, `bs-fast-tui`
- **pre-kernel**: `bs-pre-kernel-namespace`, `bs-pre-kernel-boundary`
- **доктрина**: `bs-shell-portability`, `bs-shell-abstraction`, `bs-docs-shell-claims`
- **оба яруса**: `bs-object-class`, `bs-function-contract`, `bs-regex`, `bs-write-test`,
  `bs-review-module`, `bs-variable-docs`, `bs-variable-metadata`, `bs-logging`,
  `bs-check-ansi`, `bs-cli-style`, `bs-cli-flags-style`, `bs-cli-noop-output`,
  `bs-cli-markdown-style`, `bs-scenario-audit`
- **meta (процесс)**: `bs-write-code`, `bs-validate`, `bs-version-bump`, `bs-docs-sync`,
  `bs-commit-style`, `bs-commit-pro`, `bs-audit`, `bs-check-docs-code`, `bs-check-artifacts`,
  `bs-ai-toolchain`, `bs-code-design`, `bs-context-economy`

Новый скилл → `SKILL.md` с frontmatter (`name/description/type/whenToUse/arguments`,
поле `tier:`) + регистрация в `.agents/skills/README.md` и в этом списке.

## 8. Промпты и гиды / Prompts and guides

- `.agents/prompts/core-prompt.md` — реализация/изменение модулей `core/` (ru+en).
- `.agents/prompts/lib-prompt.md` — реализация/изменение модулей `lib/`.
- `.agents/guides/using-with-ai.md` — как человек работает с BS через агентов.
- `.agents/guides/mcp-integration.md` — MCP-сервер, API-провайдеры, CI.
- `.agents/guides/toolchain.md` — BS как AI-toolbox.
- `.agents/guides/ts-development.md` — BS как операционный слой локального TS-стека.

## 9. Импортированные скиллы и MCP / Imported skills and MCP

Импортированные скиллы (verbatim, не редактируются; классификация и лицензии —
в `.agents/skills/README.md` и `UPSTREAM.md` каждого скилла):

- **оболочки**: `posix-shell` (posix), `bash-defensive-patterns` (bash4), `shell` (both)
- **методические**: `brainstorming`, `writing-plans`, `executing-plans`,
  `test-driven-development`, `requesting-code-review`, `receiving-code-review`,
  `systematic-debugging`, `verification-before-completion`, `writing-skills`,
  `using-superpowers`, `dispatching-parallel-agents`, `subagent-driven-development`,
  `using-git-worktrees`, `finishing-a-development-branch`
- **инженерные**: `zero-hallucination-coder`, `named-persona-adversarial-review`,
  `pr-review-expert`, `changelog-generator`, `write-a-skill`, `grill-me`, `handoff`,
  `git-worktree-manager`, `doc-coauthoring`

Правила импортированных скиллов уступают правилам BS (например, строгий режим —
только точки входа; ASCII-only из `posix-shell` не распространяется на двуязычные
комментарии BS).

**MCP / API**: выставляй как инструменты команды `bs` (`doctor`, `list`, `run`) и
валидаторы из `tests/`; любой LLM с function-calling может верифицировать
генерацию этими инструментами. Когда репозиторий велик для контекста, давай
только: этот `AGENTS.md`, целевой модуль, его тесты и главу `code-style-guide.md`.

> EN: imported skills are kept verbatim from upstream (licenses in the per-skill
> `UPSTREAM.md`); where they conflict with BS rules, BS wins. Expose the `bs` CLI
> and the test validators as MCP tools so any LLM can verify generated code. When
> the repo is too large for context, provide only this file, the target module,
> its tests, and the relevant code-style-guide chapter.
