[↑ Оглавление](../README.md)

# Модуль `util::journal` — `lib/util/journal.sh`

NDJSON-журнал действий инструментов: только дозапись, по одной структуре-
строке на действие, в каталоге состояния пользователя (XDG) — не рядом со
скриптом. Читается `jq`/`cat`/`grep` без магии; ротация — забота внешнего
инструмента.

Исходник: [lib/util/journal.sh](../../../lib/util/journal.sh)

## Загрузка

```bash
#!/usr/bin/env bs

load "lib/util/journal"
```

## Хранение

Каталог журнала: `${BS_JOURNAL_DIR}` (полное переопределение) или
`${XDG_STATE_HOME:-${HOME}/.local/state}/bs/journal` — та же конвенция, что
у `core/cache.sh` и `lib/network/vpn/store.sh`. У каждого инструмента свой
`<tool>.jsonl` (имя: латиница/цифры/`.`/`_`/`-`, начинается с буквы или
цифры). Только дозапись (`>>`); без HOME/XDG используется текущий каталог —
путь всегда абсолютный.

## API

```bash
journal::dir                       # эффективный каталог журнала
journal::path deploy               # путь <dir>/deploy.jsonl (ничего не создаёт)
journal::log deploy start "server01" "v2.1.0" 0   # добавить одно действие
journal::tail deploy 5             # последние 5 строк (по умолчанию 20)
```

- `journal::log TOOL ACTION [TARGET] [DETAIL] [RC]` — строка NDJSON
  `{"ts","tool","action","target","detail","rc"}`; `ts` — UTC ISO-8601,
  `rc` по умолчанию 0. Каталог создаётся по требованию (`mkdir -p`).
  Вызывающий не падает никогда: при сбое — предупреждение и код
  (`E_INVALID` для плохих имён/действия/rc, `E_ERROR` для mkdir/записи).
- `journal::tail TOOL [N]` — последние N строк, старые сверху. Отсутствующий
  журнал — не ошибка: пусто и `E_SUCCESS`.

Значения экранируются для JSON (backslash и кавычки), CR/LF/TAB
заменяются пробелами — запись всегда одна строка.

## Пример

```bash
load "lib/util/journal"

journal::log deploy start "server01" "v2.1.0" 0
# ... работа ...
journal::log deploy finish "server01" "" 0

journal::tail deploy            # что делал этот инструмент
jq -r '.action' "$(journal::path deploy)" | sort | uniq -c
```

## Тесты

`tests/unit/testjournalunit.sh` — 38 проверок: путь/каталог, валидация имён,
формат строки, экранирование, дозапись, tail, работа без HOME/XDG.

## См. также

- [tui.md](tui.md) — TUI-слой (журнал создан для следов действий визардов)
- [core-utils.md](core-utils.md) — идиомы core-утилит