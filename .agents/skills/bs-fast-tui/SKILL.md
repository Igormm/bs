---
name: bs-fast-tui
description: Писать быстро рендерящийся bash-TUI для lib/tui (60fps в визарде). Use when touching lib/tui hot paths, writing a new draw_* function, or scheduling an interactive wizard. Concrete rules from locale_wizard commit d068aaf ("cache TUI frame strings"): 547 ms → 87 ms per frame.
license: MIT
metadata:
  derived_from: "BS tui perf commits + locale_wizard d068aaf"
  voice: "BS-tonal — bilingual, concrete, benchmarks named"
  version: 1.0.0
---

# Быстрый bash-TUI для lib/tui / Fast bash TUI on lib/tui

TUI-фреймворк на bash — это *интерпретируемый* движок. Каждая клетка — несколько
операций над bash-map; каждый кадр — тысячи таких клеток. Цель: 60fps в
визарде sshd / locale. Лимит: ~15ms на кадр (4800 put + render на 120×40).

## Правила (по убыванию влияния) / Rules (decreasing leverage)

1. **Кеш стилей на стороне пользователя, не функции.** Введите
   `tui::style_get NAME args...` один раз на смену ключа состояния (как
   `WIZ_STYLES[name]` в locale_wizard), а в draw-цикле читайте
   `${TUI_STYLES[name]}` без subshell. `var="$(tui::style …)"` — 80 µs
   за вызов (форк subshell); на 20 вызовов в кадре это 1.6 мс.

2. **Никаких `$(cmd)` в горячих циклах.** Аналог пункта 1: каждое
   `$(tui::style …)`/`$(something)` — это subshell. Если функция пишет
   в stdout — захватывайте её результат на cold path (state-key change),
   а на hot читайте из `TUI_STYLES[name]` через map.

3. **Движок построчный, не посимвольный.** Кадр живёт в `TUI_ROW_TEXT[r]`
   (текст строки) и `TUI_ROW_STY[r]` (посимвольная палитра стилей,
   `' '` = без стиля). `tui::put` делает два сращивания подстрок, а для
   пустой строки — две конкатенации без сращиваний; `tui::box` пишет
   боковые границы шаблоном, а не двумя `put` на строку. Не возвращайте
   посимвольные map'ы (`TUI_BUF`, `TUI_DIRTY`, `TUI_LAST`) — они были
   главной стоимостью кадра. Для чтения ячеек в тестах и старом коде:
   `tui::cell r c`, `tui::cell_style r c`, `tui::cell_keys`,
   `tui::cells_snapshot` (все — НЕ для draw-циклов).
   Не используйте `((cc++))` под `set -e`: на нулевом значении
   возвращает exit 1, скрипт умирает. Используйте `cc=$(( cc + 1 ))`.

4. **Render сравнивает строки, а не клетки.** Изменённая строка выводится
   целиком с первой колонки (`\e[r;1H`), со стилями по сериям:
   `${row%%[!$ch]*}` — ведущая серия одного символа палитры, поэтому
   строка с тремя участками стиля стоит три итерации, а не 120. Снимок
   (`TUI_LAST_TEXT`/`TUI_LAST_STY`) обновляется только для изменившихся
   строк. Из этого следует контракт тестов: dirty-кадр пересылает
   **строку**, а не одну клетку (проверяйте `\e[r;1H`, а не `\e[r;cH`).

5. **Стабильная эмиссия SGR.** Render уже отслеживает `cur_style` и
   эмитит `\e[0m<newst>` только при смене. Не сбрасывайте до потери —
   это +1 байт на каждую клетку.

6. **Empty-style cells ничего не пишут.** Когда стиль пустой, и в
   `tui::put`, и в `tui::render` действуйте как «нет цвета»: палитра не
   трогается, серия стиля — просто пробелы, SGR не эмитится. Render делает
   `${TUI_PAL[$ch]:-}` только для непробельных символов палитры.

7. **`printf -v` для повтора символов, не `$(printf …)`.**
   `tui::__repeat` уже использует `printf -v` (безфорковый fill).

8. **`local -i rr cc`** внутри цикла put — дорого. Используйте
   арифметический `((…))` для сравнений, обычный `var=$((…+1))` для
   инкремента, чтобы избежать subshell.

9. **Не forкайте, чтобы сделать lookup.** Все string ops (`${key%,*}`,
   `${key#*,}`, `printf '\e[%sm'`) — внутри процесса. Если хотите
   `sort` — пузырьковая сортировка на N≤8 элементах работает быстрее,
   чем `$(sort …)`.

## Измеряйте, прежде чем оптимизировать / Measure first

```bash
# Hot-path micro-bench для lib/tui — без реального терминала, в памяти
LC_NUMERIC=C bash tests/perf/bench-tui-render.sh --frames 200
# --frames 200 / --cols N / --lines N / --json FILE (json для diff между ветками)
# LC_NUMERIC=C обязателен в ru_RU: EPOCHREALTIME печатает дробную часть через
# запятую, иначе awk обрезает время до целых секунд и замеры врут.
# LC_CTYPE при этом должен оставаться UTF-8: подстроки в C-локали считаются
# байтами, и рамки из ╭─╮ разваливаются.
```

`bench-tui-render.sh` запускает четыре сценария:
**render_full_put** — 4800 ячеек с buf::clear → put → render (worst case);
**render_diff_only** — те же ячейки без изменений (diff должен быть no-op);
**render_wizard** — `box + list + statusbar`, типичный кадр визарда;
**style_subshell×200** — каждая `$(tui::style …)` это 80 µс.

Целевые показатели (120×40 baseline bash 4.2):
- `render_full_put` mean ≤ 17 ms / кадр
- `render_wizard` mean ≤ 3.5 ms / кадр (60fps цель)
- `style_subshell×200` mean ≤ 1.0 ms (200 вызовов × 5 µс каждый)

Замеры на реальной машине (bash 5.3, 120×40, после перехода на построчный
движок): `render_wizard` ≈ 39 ms; кадр locale_wizard — 164 → 36 ms при
навигации и 538 → 42 ms при смене поля клавиатуры (кеш подписей/стилей
отделён от кеша значений). Форк на этой машине стоит ~5–10 ms, поэтому
**одна лишняя командная подстановка на нажатие дороже, чем весь кадр**:
читайте `TUI_MODAL_TOP` вместо `$(tui::modal::top)` и не считайте
переводы/пресеты/grep-списки в draw-цикле.

Если `render_wizard` вышел за 5 ms — значит draw_refresh теряет
кеширование; первое подозрение — `$(tui::style …)` в draw-цикле.

## Red flag: «это уже работает нормально»

Не заменяйте горячие пути вслепую. Если `render_wizard` уже 3 ms:
- не трогайте;
- не добавляйте новый `$(…)` без комментария «cold path»;
- не вводите новый `local -A` в render;
- не заводите асинхронный subagent для per-frame work.

## Когда НЕ оптимизировать / When NOT to optimize

- Простые одноразовые `tui::box 1 1 40 8 "title"` — уже кешируются по
  именованным стилям, переход на двух-стильный slot ничего не даст.
- ASCII-artистика или нестандартные рамки — оставьте себе `tui::put`,
  разница миллисекундная.
- `tui::key_read` — read syscall, не оптимизируется в bash.
- `tui::render_diff_only` уже no-op после первого кадра, пока
  `TUI_BUF` не менялся; не добавляйте ранний exit (он уже есть).

## Verification / Верификация

```bash
# синтаксис и shellcheck
bash tests/validatesyntax.sh
bash tests/validateshellcheck.sh
# юнит-тесты — это покрывает все ветки tui::render (full + diff)
bash tests/unit/testtuiunit.sh
bash tests/unit/testsshdwizardunit.sh
# micro-bench — для измерения constant factor
bash tests/perf/bench-tui-render.sh --frames 200
# если меняли AGENTS.md / docs — в docs-sync
```

## Примеры паттернов в коде / Code patterns

```bash
# draw_refresh как в locale_wizard:
wiz::draw_refresh() {
    local -r ck="${WIZ_LANG}|${BASE}|${ENCODING}|${LAYOUT}|${MODEL}|..."
    [[ "${ck}" == "${WIZ_CACHE_KEY}" ]] && return 0
    WIZ_CACHE_KEY="${ck}"
    WIZ_STYLES[title]="$(tui::style bold bg_blue white)"   # cold path - OK to fork
    WIZ_STYLES[sel_cyan]="$(tui::style bold reverse cyan)"
    # ...
}

# draw_*, который использует cache:
wiz::draw_pane() {
    tui::put 1 1 "Section" "${WIZ_STYLES[title]}"           # hot path - no fork
    tui::put 3 3 "selected" "${WIZ_STYLES[sel_cyan]}"
}
```

После того как однажды оптимизировали wizard таким путём, не
пишите `WIZ_STYLES[title]=…` в draw-цикле (hot path) и не
пишите `tui::put … "$(tui::style bold cyan)"` в draw_refresh
(который сам становится cold, но всё равно: пусть single source
of truth будет TUI_STYLES, не WIZ_STYLES).
