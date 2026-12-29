---
name: bs-context-economy
description: Use when working in a large repo with a limited context window, when resuming after context compaction or a session restart, or when file reads and tool outputs threaten to overflow the context or waste the prompt cache
type: prompt
whenToUse: Any task in a large repo; after context compaction or session resume; before reading a large file or running an output-heavy command; when the context is filling up
tier: meta
arguments: []
---

# Экономия контекста / Context economy

Контекст — самый дефицитный ресурс сессии. Каждый прочитанный токен оплачивается
дважды: один раз при чтении и заново на каждом последующем ходе; после compaction
он сжимается с потерями. Экономия = читать меньше, не повторять, состояние держать
вне контекста.

/ Context is the scarcest resource: every token read is paid again on every later
turn and is lossily compressed away. Economy = read less, repeat less, keep state
outside the context.

## Правила / Rules (по убыванию влияния / in decreasing leverage)

1. **Точечное чтение.** Сначала `grep`/`glob`, потом `read` с `offset`/`limit` —
   только нужная часть файла. Целый большой файл — лишь когда часть не нашёлся
   поиском. Что уже есть в контексте — не перечитывать.
2. **Состояние вне контекста.** Длинная задача → файл
   `/home/ig/ai-context/<task>-state.md` (конвенция каталога:
   `/home/ig/ai-context/README.md`): git-состояние, решения, якоря строк, ловушки
   среды, Next Move. Обновлять на каждой ключевой вехе, не ждать конца задачи.
3. **Compaction-протокол** — см. раздел ниже.
4. **Дискавери вместо чтения (BS).** API модулей — `bs list`, `bs lang-doc`,
   `bs repl :doc` (скилл `bs-ai-toolchain`), а не чтение файла модуля. Репозиторий
   велик для контекста → давать только AGENTS.md + целевой модуль + его тесты +
   главу code-style-guide (AGENTS.md §9).
5. **Делегирование.** Широкий поиск по многим файлам → explore-субагент: он
   возвращает вывод, а не содержимое файлов. Независимые вызовы инструментов —
   одним параллельным блоком, не поочерёдно.
6. **Гигиена вывода.** Вывод команд фильтровать (`head`, `grep`) прежде чем он
   попадёт в контекст; в чат — вывод и падающие assert'ы, не 300 строк лога.
   Один `write` на файл вместо серии правок, если файл пишется целиком.
7. **Кеш промпта.** Стабильный префикс (системный промпт, AGENTS.md) должен
   оставаться байт-стабильным между ходами: ничего мимолётного в него не класть.
   Повторное чтение того же файла бьёт в prompt cache, но всё равно тратит
   токены — лучше не читать вовсе, чем прочитать дважды.

## Compaction-протокол / After compaction

Когда контекст сжат (compaction) или сессия перезапущена:

1. Первым делом прочитать state-файл задачи
   (`/home/ig/ai-context/<task>-state.md`), а не всё подряд.
2. Сверить с реальностью: `git status`, `git log -3` — состояние файла могло
   отстать.
3. Продолжать с «Next Move» файла: решения не выводить заново, они уже записаны;
   не подтверждать их у пользователя повторно.
4. **Автономия.** Пользователь дал право (2026-12-29) самому решать, что нужно
   сделать, чтобы продолжить задачу без потери качества: восстанавливать
   сломанное промежуточное состояние кода, доводить веху до валидного состояния,
   не дёргать пользователя вопросами, ответ на которые есть в state-файле.
5. State-файл отсутствует или устарел → минимально восстановить контекст
   (`git diff`, прогон упавших тестов), не перечитывая проект целиком.
6. Компакция не спрашивает разрешения: замечая, что контекст заполняется,
   закончить текущий атомарный шаг и записать веху в state-файл сразу.

## Быстрая ссылка / Quick reference

| Ситуация | Действие |
|---|---|
| Нужен факт из файла | `grep` → `read` секции |
| Compaction / новая сессия | state-файл → `git status` → Next Move |
| Длинная задача | state-файл; обновлять на каждой вехе |
| Поиск по многим файлам | explore-субагент |
| Тяжёлый вывод команды | фильтр до попадания в контекст |
| Контекст заполняется | закрыть атомарный шаг, записать веху |

## Частые ошибки / Common mistakes

- Прочитать 1500-строчный файл «на всякий случай» — читать нужную секцию.
- После compaction перечитать всё «с начала» — сначала state-файл, затем только
  то, что нужно задаче.
- Вывалить в чат 300 строк вывода тестов — только вывод и падения.
- Поочерёдовые независимые чтения — параллельным блоком.
- Обновить state-файл «в конце» — на каждой вехе; compaction не предупреждает.

> EN: read in a targeted way (`grep` → read sections, never re-read what is
> already in context); keep per-task state in `/home/ig/ai-context/<task>-state.md`
> and update it at every milestone; after compaction re-read the state file first,
> verify with `git status`, and resume from its Next Move without re-deriving
> decisions or re-asking the user — autonomy to do whatever is needed to continue
> without quality loss was granted on 2026-12-29; prefer discovery (`bs list`,
> `bs lang-doc`) over reading module files; delegate broad search to explore
> subagents; filter command output before it enters the context; keep the stable
> prompt prefix byte-stable for cache hits.