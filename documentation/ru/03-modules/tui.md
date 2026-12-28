[↑ Оглавление](../README.md)

# Модуль `tui` — `lib/tui/`

Чистый bash TUI-слой: двойной буфер с diff-рендером, truecolor-стили, парсер
клавиш/мыши, виджеты, стек модалок — плюс тематическая система, математика
раскладки, фокусируемые панели и декларативный слой приложений.

Исходники:

- [lib/tui/tui.sh](../../../lib/tui/tui.sh) — движок: буферы, `tui::put`,
  `tui::box`, виджеты, модалки, темы, парсер клавиш.
- [lib/tui/app.sh](../../../lib/tui/app.sh) — высокоуровневый слой
  приложений: окна, кнопки, биндинги, статус-бар, главный цикл.
- [lib/tui/layout.sh](../../../lib/tui/layout.sh) — целочисленная геометрия
  фреймов (clamp/inner/anchor/split/pane/fit).
- [lib/tui/panel.sh](../../../lib/tui/panel.sh) — фокусируемые панели.
- [lib/tui/clean.sh](../../../lib/tui/clean.sh) — команда `bs clean`.

## Загрузка

```bash
#!/usr/bin/env bs

load "lib/tui/app"        # тянет за собой tui.sh, layout.sh, panel.sh
# или точечно:
load "lib/tui/tui"
load "lib/tui/layout"
load "lib/tui/panel"
```

## Координаты

Две конвенции, не путать:

- `tui::put`, `tui::box`, `tui::app::window/button` и колбэки контента —
  **1-основные** строка/колонка;
- `tui::cell`, `tui::cell_style`, `tui::cell_keys` — **0-основные** (чтение
  буфера).

Фрейм везде — строка `"R C W H"` (строка, колонка, ширина, высота).

## Рамки и лейблы: `tui::box`

```bash
tui::box R C W H [title] [style] [labelpos] [label_style] [variant]
```

- `labelpos` — `left` (по умолчанию), `center`, `right`;
- `label_style` — слова стиля заголовка (пусто — стиль рамки);
- `variant` — символы рамки: `rounded` (по умолчанию, ╭─╮│), `single`
  (┌─┐│), `double` (╔═╗║), `dashed` (┌┄┆), `thick` (┏━┓┃), `none` (боковики
  │ без углов). Неизвестный вариант оставляет текущую рамку.

Вариант подменяется в локалах — глобалы `TUI_BORDER_*` не мутируются,
вложенные и соседние box'ы не влияют друг на друга, без субшеллов.

## Темы (`tui::theme::*`)

Реестр `TUI_THEME` — семантические слоты и состояния: ключ
`"slot,state"` → слова стиля. Слот — роль (`border`, `title`, `label`, `sel`,
`menu`, `menu_sel`, `modal`, `cursor`, `button`, `ok`, `warn`, `err`,
`accent`, `dim`, `bar`, `thumb`), состояние — `normal` / `focus` /
`disabled` (неизвестное состояние трактуется как `normal`).

```bash
tui::theme::set border focus bold red     # один слот+состояние
tui::theme::use light                     # пресет: default | light
tui::theme::reset                         # значения фреймворка
tui::theme::get border focus              # SGR-строка (субшелл; setup-код)
tui::theme::out st border focus           # SGR в nameref, без форка (циклы отрисовки)
```

Состояние `normal` / `focus` / `disabled` определяется вторым аргументом;
остальные аргументы — слова стиля (`bold`, `reverse`, цвета).
Пустой набор слов удаляет слот (включая fallback на `normal`).

Чтение в циклах отрисовки — только `tui::theme::out`: результат keшируется в
`TUI_STYLES` по ключу с `TUI_THEME_EPOCH`; смена темы/сброс инкрементируют
epoch, и кеш пересчитывается. Виджеты (кнопки, панели, окна, модалки) берут
стили только из темы — хардкод-цветов в отрисовке виджетов нет.

Пресет `light` — тёмные акценты для светлых терминалов (экспериментально).

## Раскладка: `tui::layout::*`

Целочисленная математика без субшеллов; результат пишется в переменную-сылку
(`$1`). Все значения — неотрицательные целые.

```bash
tui::layout::clamp v 17 0 12                    # v=12
tui::layout::inner  f "0 0 80 24"               # контент внутри рамки 1 клетка
tui::layout::anchor f "0 0 80 24" br 20 5 1     # бокс 20x5 впр. снизу-справа, отступ 1
tui::layout::split  s "1:2" 10                  # s="3 7"
tui::layout::split  s "1:1" 5 1                 # с зазором: s="2 2"
tui::layout::pane   f "0 0 80 24" "1:2" 0 0 v   # верхняя панель 1/3 высоты
tui::layout::fit    f "18 76 8 4"               # вписать в экран (TUI_LINES/TUI_COLS)
```

- `anchor`: позиции `tl tc tr cl cc cr bl bc br`; margin прибавляется к
  каждому задетому краю, результат зажимается внутри родителя.
- `split`: спека отношений `"w1:w2[:w3…]"`; GAP-клетки вычитаются между
  частями; остаток целого деления уходит первым частям.
- `pane`: сплит родителя по оси (`v`/`h`) и фрейм панели INDEX.
- `fit`: зажимает фрейм в `[rows]x[cols]` (по умолчанию экран).

## Панели: `tui::panel::*`

Фокусируемые панели — рамка с заголовком и колбэком контента; фокус
циклически ходит по порядку объявления.

```bash
tui::panel::define side "Файлы" 2 2 40 20      # id, [title], [R C W H], [style]
tui::panel::define main "Просмотр" 2 44 80 20
tui::panel::content side tui_demo::draw_side   # колбэк получает «R C W H» внутренний
tui::panel::focus main
tui::panel::next                               # циклически вперёд
tui::panel::prev                               # циклически назад
tui::panel::state                              # id фокусируемой панели
tui::panel::state side                         # фокус или пусто
tui::panel::draw                               # нарисовать все панели
```

Фокусируемая панель рисуется двойной рамкой (`double`) и лейблом в теме-слоте
`label`; остальные — обычной рамкой. Порядок фокуса = порядок объявления;
переопределение id перезаписывает данные, но сохраняет позицию.

## Приложения: `tui::app::*`

Декларативный слой: окна и кнопки, биндинги клавиш, модалки
сообщения/ввода/подтверждения, статус-бар, `draw_hook` и главный цикл.

```bash
load "lib/tui/app"

tui::app::window info "Инфо" 2 2 40 8
tui::app::button info ok "OK" 2 2              # abs = позиция окна + смещение
tui::app::on ok my_ok_cb                       # колбэк — имя функции-команды
tui::app::bind "q|escape" tui::app::quit
tui::app::focus ok                             # начальный фокус
tui::app::statusbar "TAB - фокус, ENTER - нажать, q - выход"
tui::app::draw_hook my_hook
tui::app::run
```

Фокус в приложении — общий порядок `[окна…, кнопки…]` (порядок объявления
внутри каждой группы). Клавиши: `TAB`/вправо/вниз — вперёд, `shift-TAB`/
влево/вверх — назад; цикл замкнут. Фокус пустого списка: следующий → первый,
предыдущий → последний. Фокусированному окну/кнопке — двойная рамка и тема
`button,focus` / слот `label`; не-focused — байт-в-байт как раньше.

Порядок отрисовки окон = порядок объявления (детерминированное накрытие);
переопределение окна/кнопки перезаписывает данные и не дублирует запись.

Колбэки (`tui::app::on`, `tui::app::bind`, close-cb модалок) исполняются
как команда — передавайте имя функции, не многострочный текст.

## Тесты

- Юнит-наборы: `tests/unit/testtuiunit.sh`, `testthemeunit.sh`,
  `testlayoutunit.sh`, `testpanelunit.sh`, `testappunit.sh`.
- E2E через настоящий pty: харнесс [tests/tui_pty.sh](../../../tests/tui_pty.sh)
  (`tui_pty::available/run/dump/plain`, поверх util-linux `script(1)`),
  витрина [examples/tui_showcase.sh](../../../examples/tui_showcase.sh),
  тесты [tests/e2e/testtuiptye2e.sh](../../../tests/e2e/testtuiptye2e.sh).
  Тесты gracefully пропускаются, если `script`/`timeout` недоступны.

## См. также

- [lib-modules-overview.md](lib-modules-overview.md) — обзор lib-модулей
- [util-journal.md](util-journal.md) — NDJSON-журнал действий инструментов
- [system-sshd.md](system-sshd.md) — мастер sshd на `tui::app`
- Скилл `bs-fast-tui` — доктрина производительности отрисовки