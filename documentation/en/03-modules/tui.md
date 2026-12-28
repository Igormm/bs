[↑ Table of contents](../README.md)

# Module `tui` — `lib/tui/`

Pure-bash TUI layer: double-buffered diff renderer, truecolor styles, key/mouse
parser, widgets, modal stack — plus the theme system, layout math, focusable
panels and the declarative application layer.

Sources:

- [lib/tui/tui.sh](../../../lib/tui/tui.sh) — engine: buffers, `tui::put`,
  `tui::box`, widgets, modals, themes, key parser.
- [lib/tui/app.sh](../../../lib/tui/app.sh) — high-level application layer:
  windows, buttons, bindings, statusbar, main loop, widgets.
- [lib/tui/layout.sh](../../../lib/tui/layout.sh) — integer frame geometry
  (clamp/inner/anchor/split/pane/fit).
- [lib/tui/panel.sh](../../../lib/tui/panel.sh) — focusable panels.
- [lib/tui/clean.sh](../../../lib/tui/clean.sh) — the `bs clean` command.

## Loading

```bash
#!/usr/bin/env bs

load "lib/tui/app"        # pulls in tui.sh, layout.sh, panel.sh
# or selectively:
load "lib/tui/tui"
load "lib/tui/layout"
load "lib/tui/panel"
```

## Coordinates

Two conventions, do not mix them up:

- `tui::put`, `tui::box`, `tui::app::window/button` and content callbacks —
  **1-based** row/column;
- `tui::cell`, `tui::cell_style`, `tui::cell_keys` — **0-based** (buffer reads).

A frame is always the string `"R C W H"` (row, column, width, height).

## Borders and labels: `tui::box`

```bash
tui::box R C W H [title] [style] [labelpos] [label_style] [variant]
```

- `labelpos` — `left` (default), `center`, `right`;
- `label_style` — title style words (empty — the border style);
- `variant` — border characters: `rounded` (default, ╭─╮│), `single`
  (┌─┐│), `double` (╔═╗║), `dashed` (┌┄┆), `thick` (┏━┓┃), `none` (side
  borders │ without corners). An unknown variant keeps the current border.

The variant is swapped in locals — the `TUI_BORDER_*` globals are never
mutated, so nested and neighbouring boxes do not interfere, fork-free.

## Themes (`tui::theme::*`)

The `TUI_THEME` registry holds semantic slots and states: key
`"slot,state"` → style words. A slot is a role (`border`, `title`, `label`,
`sel`, `menu`, `menu_sel`, `modal`, `cursor`, `button`, `ok`, `warn`, `err`,
`accent`, `dim`, `bar`, `thumb`), a state is `normal` / `focus` /
`disabled` (an unknown state is treated as `normal`).

```bash
tui::theme::set border focus bold red     # one slot+state
tui::theme::use light                     # preset: default | light
tui::theme::reset                         # framework defaults
tui::theme::get border focus              # SGR string (subshell; setup code)
tui::theme::out st border focus           # SGR into a nameref, fork-free (draw loops)
```

The state `normal` / `focus` / `disabled` is decided by the second argument;
the remaining arguments are style words (`bold`, `reverse`, colors).
An empty set of words removes the slot (including the fallback to `normal`).

In draw loops, read only through `tui::theme::out`: the result is cached in
`TUI_STYLES` keyed by `TUI_THEME_EPOCH`; theme changes/resets increment the
epoch and the cache is recomputed. Widgets (buttons, panels, windows, modals)
take their styles exclusively from the theme — there is no hardcoded widget
color in the drawing code.

The `light` preset — darker accents for light terminals (experimental).

## Layout: `tui::layout::*`

Integer math without subshells; the result is written to a nameref
(`$1`). All values are non-negative integers.

```bash
tui::layout::clamp v 17 0 12                    # v=12
tui::layout::inner  f "0 0 80 24"               # content inside a one-cell border
tui::layout::anchor f "0 0 80 24" br 20 5 1     # 20x5 box bottom-right, 1-cell margin
tui::layout::split  s "1:2" 10                  # s="3 7"
tui::layout::split  s "1:1" 5 1                 # with a gap: s="2 2"
tui::layout::pane   f "0 0 80 24" "1:2" 0 0 v   # top pane, 1/3 height
tui::layout::fit    f "18 76 8 4"               # fit into the screen (TUI_LINES/TUI_COLS)
```

- `anchor`: positions `tl tc tr cl cc cr bl bc br`; the margin is added to
  every touched edge and the result is clamped inside the parent.
- `split`: ratio spec `"w1:w2[:w3…]"`; GAP cells are removed between parts;
  the integer-division remainder goes to the first parts.
- `pane`: splits the parent along an axis (`v`/`h`) and returns the frame of
  pane INDEX.
- `fit`: clamps the frame into `[rows]x[cols]` (the screen by default).

## Panels: `tui::panel::*`

Focusable panels — a titled box with a content callback; focus cycles through
the declaration order.

```bash
tui::panel::define side "Files" 2 2 40 20      # id, [title], [R C W H], [style]
tui::panel::define main "Preview" 2 44 80 20
tui::panel::content side draw_side             # callback receives the inner «R C W H»
tui::panel::focus main
tui::panel::next                               # cyclically forward
tui::panel::prev                               # cyclically backward
tui::panel::state                              # the focused panel id
tui::panel::state side                         # focus state, or empty
tui::panel::draw                               # draw all panels
```

The focused panel is drawn with a double border (`double`) and the theme
`label` slot on its title; the others use the normal border. The focus order
is the declaration order; redefining an id overwrites the data but keeps its
position.

## Applications: `tui::app::*`

The declarative layer: windows and buttons, key bindings, message/input/
confirm modals, statusbar, `draw_hook`, the main loop and widgets (picker,
table, form, command palette, tabs — see below).

```bash
load "lib/tui/app"

tui::app::window info "Info" 2 2 40 8
tui::app::button info ok "OK" 2 2              # abs = window position + offset
tui::app::on ok my_ok_cb                       # the callback is a function name
tui::app::bind "q|escape" tui::app::quit
tui::app::focus ok                             # initial focus
tui::app::statusbar "TAB - focus, ENTER - press, q - quit"
tui::app::draw_hook my_hook
tui::app::run
```

Application focus is one combined order `[windows…, buttons and tab strips…]`:
first the windows in declaration order (a table is a window too), then the
buttons and tab strips as one list in declaration order. Keys: `TAB`/right/
down — next, `shift-TAB`/left/up — previous; the cycle is closed. From an
empty focus: next → first, previous → last. The default quit key is `q`
(also `Q`/`й`/`Й` — the Cyrillic layout). A focused window/button gets a
double border and the theme `button,focus` / `label` slot; unfocused ones
are byte-identical to before.

The window draw order is the declaration order (deterministic overlap);
redefining a window/button overwrites the data without duplicating the entry.

Callbacks (`tui::app::on`, `tui::app::bind`, modal close callbacks) are run
as a command — pass a function name, not multi-line text.

### Modals

```bash
tui::app::message_modal "Done" "Operation finished" [close_cb]
tui::app::input_modal "Name?" my_submit [cancel_cb] [prefill]
tui::app::confirm_modal "Delete?" "The file will be lost" my_yes [cancel_cb]
tui::app::close_modal          # close the active modal
```

- `message_modal`: `Enter`/`Esc`/`q` close it, then the optional close
  callback runs.
- `input_modal`: on `Enter` the submit callback receives the text in `$1`;
  on `Esc` the cancel callback (if any) runs; `$4` is the prefill text.
- `confirm_modal`: `Enter`/`y` activate the selected option, `Esc`/`n`
  cancel, `←`/`→`/`Tab` switch Yes/No.

## Widgets: picker, table, form, palette, tabs

### Picker — `tui::app::picker_modal`

```bash
tui::app::picker_modal "Pick tasks" my_submit my_cancel alpha beta gamma
```

The third argument counts as the cancel callback only when it names an
existing function; otherwise it is the first item. `SPACE` toggles the item
under the cursor, arrows/`PGUP`/`PGDN`/`HOME`/`END` navigate the list, `/`
enters filter mode (`ESC` clears the filter and stays in the picker), `ENTER`
confirms — the callback receives the selected values as arguments in the
original order; `ESC`/`q` (also `Q`/`й`/`Й`) cancel (the cancel callback runs
when set).

### Table — `tui::app::table`

```bash
tui::app::table t1 "Files" 2 2 60 12 name size    # columns
tui::app::table::add t1 etc 4K
tui::app::table::cmd t1 ls -la                    # command source (TSV)
tui::app::on t1 row_selected                      # ENTER — the row's cells
```

While a table has focus, `UP`/`DOWN`/`PGUP`/`PGDN`/`HOME`/`END` move the row
cursor (scrolling kicks in automatically), `ENTER` sends the selected row's
cells as arguments to the callback, `F5` reloads a command-backed table.
Explicit bindings still win. `tui::app::table::cmd` splits TSV output into
cells; the first TSV line becomes the headers when no columns are declared.

### Form — `tui::app::form`

```bash
tui::app::form::validate my_validate               # rc≠0 — keep the form open
tui::app::form "New task" my_submit my_cancel \
    "text:name:Name" "password:pass:Password" \
    "select:prio:Priority:low,high" "checkbox:notify:Notify me"
```

Fields are passed as arguments after the callbacks (the third argument is the
cancel callback only when it names an existing function). A field spec is
`type:name:label[:extra]`, where `type` = `text`|`password`|`select`|
`checkbox`; `extra` holds the select options or the initial value.
`ENTER` collects `name=value` pairs and passes them to the submit callback in
field order (the submit helper needs `local IFS=' '`); validation runs before
the callback, and on `rc≠0` the form stays open with an error message (the
callback may set `TUI_APP_FORM_ERR`; unset — «validation failed»).

`TAB`/`BTAB` move between fields (`UP`/`DOWN` do the same outside a
`select`; in a `select` they cycle its options instead of moving); in text
fields `LEFT`/`RIGHT`/`HOME`/`END` move the caret, `SPACE` inserts a
character and `BACKSPACE` deletes; in a `select` the options cycle with
`LEFT`/`RIGHT`/`UP`/`DOWN` (the first option
is the initial value); a `checkbox` toggles with `SPACE`, `LEFT` clears it
and `RIGHT` sets it (initially off). The `q` character is typed into text
instead of quitting. `ESC` closes the form; field values stay readable later
via `tui::app::form::value` (until the next `form` call). `tui::app::form::set
name value` sets a field value (unknown field — a warning and `E_BAD_ARG`).

### Command palette — `Ctrl-P`

```bash
tui::app::palette::add new-file "Create a new file" my_new_file
tui::app::palette::add build    "Build the project" my_build
tui::app::palette::open "Commands"   # open programmatically (title optional)
```

`Ctrl-P` opens the palette modal listing the registered commands; typing
always goes into the filter (there is no separate filter mode). The filter
is a case-insensitive subsequence; results rank by an earlier first match,
ties broken by declaration order. `UP`/`DOWN`/`PGUP`/`PGDN`/`HOME`/`END`
navigate the list, `BACKSPACE` deletes a character, `ENTER` runs the command
under the cursor (the callback receives the command name as an argument),
`ESC` closes. The command registry survives closing; redefining a name keeps
its list position. Explicit bindings on `Ctrl-P` win over the palette.

### Tabs — `tui::app::tabs`

```bash
tui::app::tabs main 1 1 "Files" "Edit" "Help"       # row, col, labels
tui::app::on main tab_changed                       # tab switch and ENTER
```

A tab strip is declared at an absolute screen position and joins the shared
focus order with buttons (`TAB`/`BTAB`); redefining an id keeps its position,
does not duplicate the entry and resets the active tab to the first one.
The active tab draws in the `sel` style, the others in `dim`, separator
`│`; when focused, a `▌` marker in the `accent` style stands before the
first label. While the strip has focus, `LEFT`/`RIGHT` (`h`/`l`) move the
active tab clamped at the ends (the callback fires
only on change, with the tab label as the argument), digits `1-9` jump to a
tab by number, and `ENTER` re-fires the callback with the active tab's label.
The current label reads via `tui::app::tabs::active id` and is set via
`tui::app::tabs::set id label` (unknown label — a warning and `E_INVALID`).

## Tests

- Unit suites: `tests/unit/testtuiunit.sh`, `testthemeunit.sh`,
  `testlayoutunit.sh`, `testpanelunit.sh`, `testappunit.sh`.
- E2E through a real pty: the harness
  [tests/tui_pty.sh](../../../tests/tui_pty.sh) (`tui_pty::available/run/dump/plain`
  on top of util-linux `script(1)`), the showcase
  [examples/tui_showcase.sh](../../../examples/tui_showcase.sh) and the tests
  [tests/e2e/testtuiptye2e.sh](../../../tests/e2e/testtuiptye2e.sh); for the
  widgets — the showcase
  [examples/widgets_showcase.sh](../../../examples/widgets_showcase.sh) and
  the e2e
  [tests/e2e/testwidgetsptye2e.sh](../../../tests/e2e/testwidgetsptye2e.sh).
  The tests skip gracefully when `script`/`timeout` are unavailable.

## See also

- [lib-modules-overview.md](lib-modules-overview.md) — lib modules overview
- [util-journal.md](util-journal.md) — NDJSON journal of tool actions
- [system-sshd.md](system-sshd.md) — the sshd wizard on `tui::app`
- the `bs-fast-tui` skill — the draw performance doctrine