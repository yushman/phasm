<p align="center">
  <img src="Packaging/AppIcon.png" width="96" height="96" alt="Иконка Phasm">
</p>

<h1 align="center">Phasm</h1>

<p align="center">
  <a href="README.md">English</a> | Русский · <a href="https://yushman.github.io/phasm/ru/">Сайт</a> · <a href="docs/cookbook/README.md">Cookbook</a>
</p>

<p align="center">
  Нативная IDE для macOS 15+ на AppKit и Swift размером ~28 MB, созданная вокруг CLI AI-агентов: встроенный GPU-ускоренный терминал <a href="https://ghostty.org/">Ghostty</a>, подсветка TextMate для 45 форматов, встроенный Git с инлайн-ревью и единое пространство вкладок без Electron.
</p>

<p align="center">
  <img src="docs/assets/screenshot.png" alt="Скриншот Phasm">
</p>

## Почему Phasm

- **Минимальный вес, 100% нативность (~28 MB)** — чистый macOS 15+ AppKit и Swift со встроенным GPU-ускоренным терминалом Ghostty. Без Electron, Chromium и WebView — мгновенный запуск и практически нулевое потребление диска, RAM и CPU.
- **Интеграция с CLI AI-агентами через OSC 7501 и хуки** — нативная поддержка протокола `OSC 7501` (Program Status) из коробки без настройки, а также хуки для **Claude Code**, **Codex**, **Antigravity**, **OpenCode** и произвольных CLI-агентов через конфиг. Живые статусы (`Working` с прогрессом `%`, `Permission` / `Question` / `Auth` / `Needs Input`, `Done`, `Error`, `Idle`) с фирменными цветными иконками агентов и компактными иконками статусов на вкладках и в сайдбаре, встроенным **центром уведомлений** в правом верхнем углу и системными уведомлениями, переход к терминалу, требующему внимания (`⌘J`), плавающая **панель компаньона агента** (`⌘⇧E`) с журналом сессии, поиском и возобновлением прошлых сессий, `@`-файлами и `/ Skills`, отправка контекста по `⌘⇧L` (`@path:L10` или `@path`) и индикаторы файлов, изменённых агентом.
- **Встроенный VCS и подсветка синтаксиса для большинства форматов** — единая панель Git (`⌘9`) с переключателем в левом тулбаре между **Branches** (дерево веток и merge), **Changes** (unified и side-by-side диффы, чекбоксы мульти-стейджинга или классический режим, массовые действия по папкам, индексация и откат отдельных ханков, стэши, коммит/amend) и **History** (поиск по коммитам с группировкой по датам, раскрытием деталей и действиями `Checkout` / `Cherry-pick` / `Revert`), плюс **Git Blame** (`⌥⌘B`), предпросмотр диффа перед push, неблокирующие уведомления о статусах Git, статусы Git в дереве файлов и инлайн-комментарии к диффу с отправкой напрямую в активный терминал агента. Подсветка TextMate (`ShikiCore`) поддерживает 45 встроенных языков и форматов (Swift, TypeScript, Python, Go, Rust, Dockerfile, Terraform/HCL, Groovy, Gradle, Jenkinsfile, Kotlin, Scala, Protobuf, GraphQL, Nginx, Nix, Zig и др.) с автоопределением по имени файла и shebang.
- **Всё во вкладках — никакого legacy-загромождения** — без жёсткой раскладки «редактор сверху, терминал внизу». Файлы кода, Git-диффы, терминалы Ghostty и AI-агенты живут в одном пространстве вкладок с гибкими сплитами (`⌘\`, `⌘⇧\`), перетаскиванием между панелями, автоматической LRU-очисткой старых неизменённых вкладок и мультиворкспейсами в одном окне.

### Сравнение размера приложения

| Приложение | Размер `.app` |
| --- | ---: |
| **Phasm** | **~28 MB** |
| Sublime Text | ~120 MB |
| Warp | ~900 MB |
| VS Code | ~1.5 GB |

## Возможности

### В действии

Короткое демо рабочего процесса: воркспейсы, единые вкладки, терминалы Ghostty и инлайн-ревью в Git.

<p align="center">
  <img src="docs/assets/demo-workflow.gif" alt="Демо рабочего процесса Phasm">
</p>

### CLI AI-агенты, OSC 7501 и живые хуки

Нативный протокол `OSC 7501` (Program Status) работает из коробки без настройки для любых совместимых CLI-агентов и утилит (даже при `enable_agent_control = false`), дополняя нативные хуки для **Claude Code**, **Codex**, **Antigravity**, **OpenCode** и собственных CLI-агентов. Отслеживайте статусы `Working` (с прогрессом `%`), `Permission` / `Question` / `Auth` / `Needs Input`, `Done`, `Error` и `Idle` через фирменные цветные иконки агентов и компактные иконки статусов на вкладках и в сайдбаре, встроенный **центр уведомлений** с карточками (закрепление важных уведомлений настраивается в правом верхнем меню `⋮` **More Actions** или через `pin_important_notifications`) и уведомления macOS, переходите к следующему терминалу, требующему внимания, по `⌘J`, пользуйтесь плавающей 2-вкладочной **панелью компаньона агента** (`⌘⇧E` или кнопка в правом нижнем углу, настраивается через `show_prompt_button`) — **Compose** (журнал текущей сессии с поиском, сворачиваемыми промптами/ответами/блоками кода/инструментами, инлайн-подстановкой `@` файлов и `/ Skills` + MCP, вложениями `+`, `⌘V` скриншотами, **Paste** `⇧⌘↩` и **Send** `⌘↩`) и **Sessions** (поиск и просмотр прошлых сессий по датам и проектам с **Resume in TUI**) — и отправляйте `@path:L10` или `@path` агенту через `⌘⇧L` (**Send to Terminal**).

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/agent-hooks.png" width="360" alt="Терминалы и хуки агентов">
</p>

### Встроенный Git, инлайн-ревью и 45+ форматов

Используйте единую панель Git (`⌘9`) с переключением в левом тулбаре между **Branches**, **Changes** и **History**: работайте с деревом локальных и удалённых веток и merge, просматривайте unified и side-by-side диффы с подсветкой синтаксиса, сравнивайте любые два файла из дерева проекта, индексируйте, снимайте с индекса или откатывайте файлы, папки и отдельные ханки, смотрите историю строки через **Git Blame** (`⌥⌘B`), управляйте стэшами, выполняйте fetch/pull/push (с вкладкой предпросмотра диффа для Push и Force Push и неблокирующими уведомлениями о статусах в центре уведомлений) и раскрывайте детали коммитов в истории с действиями `Checkout`, `Cherry-pick` и `Revert`. Клик по любой строке диффа позволяет оставить инлайн-комментарий и отправить его напрямую в активный терминал агента с точным файлом и строкой. Подсветка работает на TextMate-грамматиках (`ShikiCore`) с автоопределением по имени файла и shebang.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/git-inline-review.png" alt="Git и инлайн-ревью кода">
</p>

### Всё во вкладках

Редакторы кода, Git-диффы, терминалы Ghostty и AI-агенты объединены в одной панели вкладок — без отдельного нижнего дока для терминала. Делите экран сплитами вправо (`⌘\`) или вниз (`⌘⇧\`), перетаскивайте вкладки между панелями, группируйте и сортируйте их по категориям (**Files**, **Agents**, **Terminals**, **CodeEditors**, **Diffs**, **Plugins**) через **Group Tabs** (включено по умолчанию) и **Sort Tabs** в меню `⋮` в шапке, пользуйтесь контекстным меню вкладки по правому клику (закрыть остальные/неизменённые, скопировать путь, показать в Finder, открыть в другом workspace, вынести в сплит), а автоматическая LRU-очистка сама убирает давно не используемые неизменённые вкладки.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/unified-tabs.png" alt="Единое пространство вкладок">
</p>

### Несколько воркспейсов в одном окне

Держите несколько репозиториев открытыми рядом в одном окне — у каждого своё дерево файлов, состояние Git и локальный `.phasm.toml`, а запущенные терминалы и задачи агентов отображаются вложенными с классическими соединителями дерева в сайдбаре **Workspaces**. Сворачивайте и разворачивайте воркспейсы кликом по иконке папки, управляйте ими через меню `•••` секции Workspaces (включая фильтр **Show Non-Agent Terminals**) и контекстные меню строк воркспейсов и терминалов. Связанные Git worktree (включая созданные агентами) автоматически обнаруживаются через `git worktree list`, отображаются вложенными со счётчиками изменений и `ahead`/`behind`, лениво открываются по клику и управляются через контекстное меню (**New Worktree…**, **Merge into `<branch>` & Remove**, **Remove Worktree**, **Prune Stale Worktrees**).

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/workspaces-terminal-works.png" width="360" alt="Воркспейсы и терминалы">
</p>

### Быстрая навигация и поиск

- **Search Everywhere (`⇧⇧`)** — единое плавающее окно поиска со вкладками **All** / **Classes** / **Files** (переключение по `Tab` или `⌘1`–`⌘3`), индексацией файлов с учётом `.gitignore` и нечётким поиском классов и типов в Swift, Kotlin, Java, TS/JS, Python, Go, Rust, C/C++ и др.
- **Find in Files (`⌘⇧F`)** — поиск по всему проекту (`rg` с фоллбэком на `git grep` и нативный Swift-поиск) с переключателем регистра **Match Case** (`Aa`, `⌥⌘C`), исключением бинарников по умолчанию (**Exclude binaries**), маской файлов (`*.swift, *.ts`, исключения вроде `!*.md`) и живым read-only предпросмотром кода с подсветкой синтаксиса под результатами.
- **Нативный редактор кода** — встроенный **Find & Replace** (`⌘F` / `⌘⌥F`, регистр, целое слово, Regex), **мультикурсор** (`⌘D`, `⌥Click`, `⌥⌘↑/↓`), **Smart Home** (`Home` / `⌘←`), **Go to Line** (`⌘L`) и **сворачивание кода** (`⌘⌥[` / `⌘⌥]`) с кастомным гаттером (номера строк, шевроны сворачивания и маркеры Git).

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/search-everywhere.png" alt="Search Everywhere (⇧⇧)">
      <br>
      <sub>Search Everywhere (<code>⇧⇧</code>)</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/find-in-files.png" alt="Find in Files (⌘⇧F)">
      <br>
      <sub>Find in Files (<code>⌘⇧F</code>)</sub>
    </td>
  </tr>
</table>

### Предпросмотр Markdown и свои темы

- **Предпросмотр Markdown (`⌘⇧V`) и Scratch-файлы (`⌘⇧N`)** — переключайтесь между кодом и предпросмотром GFM с офлайн-рендерингом диаграмм Mermaid (и отдельных файлов `.mmd`/`.mermaid`) в цветах текущей темы прямо из панели пути редактора (а HTML-файлы можно сразу открыть в браузере), и храните временные заметки в глобальных Scratch-файлах с автоочисткой пустых файлов и удалением через 30 дней.
- **One Monokai Dark, синхронизация с Ghostty и редактор тем** — тёмная палитра One Monokai Dark по умолчанию, автоматическая синхронизация **Ghostty (Auto)** и визуальный **редактор тем (`Custom...`)** с настройкой цветов интерфейса и синтаксиса в реальном времени.
- **Шрифт терминала, холодное возобновление и встроенные обновления** — настраивайте шрифт и размер терминала (`terminal_font_name`, `terminal_font_size`) поверх `~/.config/ghostty/config`, включайте `restore_terminals = true` для восстановления вкладок и сплитов терминалов с холодным возобновлением сессий поддерживаемых CLI-агентов, и обновляйтесь прямо из приложения (**Phasm → Check for Updates…**) с проверкой SHA-256.
- **WebView и TypeScript-вкладки плагинов (`[[views]]`)** — объявляйте `[[views]]` в `plugin.toml`, чтобы открывать интерактивные HTML/CSS/TypeScript-интерфейсы во вкладках `WKWebView` через Command Palette (`⇧⌘P`) с CSS-переменными текущей темы и JS-мостом `window.phasm` (контекст, файлы, вставка в терминал, `exec`, потоковый `spawn`; пример в [examples/plugins/android-logcat](examples/plugins/android-logcat)).

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/markdown-preview.png" alt="Предпросмотр Markdown">
      <br>
      <sub>Предпросмотр Markdown (<code>⌘⇧V</code>)</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/custom-theme.png" alt="Редактор своих тем">
      <br>
      <sub>Редактор тем (<code>Custom...</code>)</sub>
    </td>
  </tr>
</table>

## Требования

- macOS 15.0+ (Apple Silicon / `arm64`)
- Опционально: [`rg` (ripgrep)](https://github.com/BurntSushi/ripgrep) для **Find in Files**
- Для сборки из исходников: Xcode / тулчейн Swift 6.0+

## Установка

### Homebrew

```bash
brew install --cask yushman/tap/phasm
```

Устанавливает `Phasm.app` в `/Applications` и добавляет CLI-бинарник `phasm` без карантина Gatekeeper.

### Быстрая установка (рекомендуется)

```bash
curl -fsSL https://yushman.github.io/phasm/install.sh | bash
```

Скрипт скачивает последний релиз, проверяет контрольную сумму SHA-256 и устанавливает `Phasm.app` в `/Applications` без карантина Gatekeeper.

### Ручная установка

1. Скачайте `Phasm-0.4.41-arm64.zip` со страницы [GitHub Releases](../../releases).
2. Распакуйте архив и перетащите `Phasm.app` в `/Applications`.
3. Релизные сборки подписаны ad-hoc подписью. Если macOS Gatekeeper заблокирует первый запуск, снимите атрибут карантина:

```bash
xattr -cr /Applications/Phasm.app
```

## Сборка из исходников

```bash
swift test
./Scripts/build-app.sh --release --no-install
```

Передайте `--install` вместо `--no-install`, чтобы сразу скопировать собранный `dist/Phasm.app` в `/Applications/Phasm.app`.

## Конфигурация

Phasm читает глобальные настройки из `~/.config/phasm/config.toml` и необязательные локальные переопределения из `.phasm.toml` в корне воркспейса (темы, собственные CLI-агенты, форматтеры и плагины).

```toml
theme = "system" # "system", "dark", or "light"
editor_font_name = "SFMono-Regular"
editor_font_size = 13
tab_width = 4
restore_terminals = false

[[agents]]
name = "Claude Code"
command = "claude"

[[agents]]
name = "Codex"
command = "codex"
```

Встроенные пресеты агентов по умолчанию: `Claude Code` (`claude`), `Codex` (`codex`), `Antigravity` (`agy`) и `OpenCode` (`opencode`).

Подробные рецепты, полный справочник конфигурации, горячие клавиши, темы, плагины и решение проблем — в **[Phasm Cookbook](docs/cookbook/README.md)** (EN). Cookbook также встроен в приложение: **Help → Phasm Cookbook** или через **Command Palette** (`⌘⇧P`, префикс `?` для поиска по документации).

## Архитектура (Core vs Platform)

Phasm разделяет общее ядро и нативные платформенные оболочки:

- **`PhasmCore`** (`Sources/PhasmCore/`) — содержит весь доменный стейт, координаторы, сервисы, парсеры и платформо-независимые модели (`Config`, `Control`, `Editor`, `Git`, `Notifications`, `Platform`, `Search`, `Terminal`, `Updater`, `Workspace`). В `PhasmCore` запрещены импорты UI-фреймворков (`AppKit`, `QuartzCore`, `WebKit`, `STTextView`, `UserNotifications`, `GhosttyTerminal`).
- **Платформенные оболочки** (`Sources/PhasmApp/` на macOS, будущие оболочки Linux/Windows) — тонкие нативные адаптеры для окон, меню, вьюх, хостинга виджетов (`STTextView`, `WKWebView`, `GhosttyTerminal`) и системных API через протоколы `PhasmCore/Platform` и колбэки координаторов.

**Правило:** всю новую бизнес-логику, стейт-машины, координаторы и валидацию добавлять в `PhasmCore` (с тестами в `PhasmCoreTests`); платформенные таргеты использовать строго для рендеринга UI и интеграции с ОС.

## Лицензия

[MIT](LICENSE)
