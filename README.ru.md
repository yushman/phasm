<p align="center">
  <img src="Packaging/AppIcon.png" width="96" height="96" alt="Иконка Phasm">
</p>

<h1 align="center">Phasm</h1>

<p align="center">
  <a href="README.md">English</a> | Русский · <a href="https://yushman.github.io/phasm/ru/">Сайт</a>
</p>

<p align="center">
  Лёгкая, полностью нативная IDE для macOS 15+ на AppKit и Swift, построенная вокруг CLI AI-агентов: встроенный GPU-ускоренный терминал <a href="https://ghostty.org/">Ghostty</a>, редактор <a href="https://github.com/krzyzanowskim/STTextView">STTextView</a> с подсветкой Tree-sitter, мультиворкспейсы, быстрая клавиатурная навигация и inline-ревью в Git.
</p>

<p align="center">
  <img src="docs/assets/screenshot.png" alt="Скриншот Phasm">
</p>

## Почему Phasm

- **Лёгкость и нативность** — 100% нативный стек macOS 15+ на AppKit и Swift без Electron и WebView. Мгновенный запуск, GPU-ускоренный встроенный терминал Ghostty, редактор STTextView с подсветкой синтаксиса Tree-sitter и автоматическая LRU-очистка немодифицированных вкладок.
- **Быстрая и удобная навигация** — всё под рукой с клавиатуры: Quick Open (`⌘⇧O`), недавние и изменённые агентами файлы (`⌘E`), поиск по файлам через ripgrep (`⌘⇧F`), Command Palette (`⌘⇧P`), единое пространство вкладок с гибкими сплитами (`⌘\`, `⌘⇧\`) и drag-and-drop между панелями, переключение боковых панелей (`⌘1` Files, `⌘2` Terminals, `⌘9` Git) и мгновенный переход (`⌘J`) к следующему терминалу или агенту, ждущему внимания.
- **Несколько воркспейсов одновременно** — открывайте несколько репозиториев рядом в одном окне, отслеживайте все терминалы и задачи агентов в реальном времени по всем проектам и задавайте локальные переопределения через `.phasm.toml`.
- **Глубокая интеграция с CLI AI-агентами** — нативная поддержка хуков для **Claude Code**, **Codex** и **Antigravity**, встроенный пресет для **OpenCode**, произвольные CLI-агенты через конфиг, живые статусы активности (`Working`, `Needs Input`, `Done`, `Error`, `Idle`), `⌘⇧L` / **Send to Terminal** (`@path:L10` или `@path`), отправка inline-комментариев к диффу Git напрямую в активный терминал агента и live-бейджи на изменённых агентом файлах.

## Возможности

### Мультиворкспейсы и живой мониторинг терминалов

Открывайте несколько репозиториев в одном окне и работайте с ними параллельно. Боковая панель отображает состояние всех запущенных терминалов и AI-агентов во всех воркспейсах в реальном времени, а `⌘J` сразу переносит к следующему терминалу, требующему ответа.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/workspaces-terminal-works.png" width="360" alt="Воркспейсы и терминалы">
</p>

### Единые вкладки и навигация с клавиатуры

Файлы проекта, редакторы кода с Tree-sitter, диффы Git и терминалы с агентами живут в общем пространстве вкладок с гибким разделением панелей (`⌘\` вправо, `⌘⇧\` вниз), перетаскиванием вкладок между сплитами и автоматической LRU-очисткой давно не используемых немодифицированных вкладок. Боковые панели переключаются по `⌘1` (Files), `⌘2` (Terminals) и `⌘9` (Git).

| Шорткат | Действие |
| --- | --- |
| `⌘⇧O` | Quick Open |
| `⌘E` | Recent & Agent Files |
| `⌘⇧F` | Find in Files (`ripgrep`) |
| `⌘⇧P` | Command Palette |
| `⌘J` | Следующий терминал, ждущий внимания |
| `⌘⇧L` | Отправить выделение агенту |
| `⌘\` / `⌘⇧\` | Разделить панель вправо / вниз |

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/unified-tabs.png" alt="Единое пространство вкладок">
</p>

### CLI AI-агенты и хуки

Следите за активностью агентов во всех воркспейсах с нативной поддержкой хуков для **Claude Code**, **Codex** и **Antigravity**, встроенным пресетом для **OpenCode**, а также поддержкой любых собственных CLI-агентов:

- **Working** — агент выполняет задачу
- **Needs Input** — ожидает подтверждения или ответа (янтарная строка; переход по `⌘J`)
- **Done** — задача завершена
- **Error** — команда или хук сообщили об ошибке
- **Idle** — готов к следующему запросу

Нажмите `⌘⇧L` или выберите в контекстном меню выделения в редакторе, диффе, дереве файлов или списке Git пункт **Send to Terminal**, чтобы вставить `@path:L10` или `@path` прямо в терминал агента. Файлы, изменённые агентом, отмечаются live-бейджами.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/agent-hooks.png" width="360" alt="Терминалы и хуки агентов">
</p>

### Git и inline-ревью кода

Просматривайте диффы, индексируйте или откатывайте отдельные ханки, работайте со stash, переключайте ветки и выполняйте fetch/pull/push прямо из панели Git (`⌘9`). Клик по любой строке диффа позволяет написать inline-комментарий и отправить его напрямую в активный терминал агента с точным контекстом файла и строки.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/git-inline-review.png" alt="Git и inline-ревью кода">
</p>

### Конфигурация, плагины и темы

Настраивайте глобальные параметры в `~/.config/phasm/config.toml` или локальные правила проекта в `.phasm.toml`: добавляйте собственных CLI-агентов, форматтеры при сохранении, декларативные действия плагинов и встроенные или пользовательские темы (включая живую синхронизацию тем Ghostty).

> Полный список горячих клавиш всегда доступен в приложении через **Help → Keyboard Shortcuts**.

## Требования

- macOS 15.0+ (Apple Silicon / `arm64`)
- Опционально: [`rg` (ripgrep)](https://github.com/BurntSushi/ripgrep) для **Find in Files**
- Для сборки из исходников: Xcode / тулчейн Swift 6.0+

## Установка

### Быстрая установка (рекомендуется)

```bash
curl -fsSL https://yushman.github.io/phasm/install.sh | bash
```

Скрипт скачивает последний релиз, проверяет контрольную сумму SHA-256 и устанавливает `Phasm.app` в `/Applications` без карантина Gatekeeper.

### Ручная установка

1. Скачайте `Phasm-0.4.7-arm64.zip` со страницы [GitHub Releases](../../releases).
2. Распакуйте архив и перетащите `Phasm.app` в `/Applications`.
3. Релизные сборки подписаны ad-hoc подписью. Если при первом запуске macOS Gatekeeper заблокирует приложение, снимите атрибут карантина:

```bash
xattr -cr /Applications/Phasm.app
```

## Сборка из исходников

```bash
swift test
./Scripts/build-app.sh --release --no-install
```

Передайте `--install` вместо `--no-install` (или опустите флаг), чтобы сразу скопировать собранный `dist/Phasm.app` в `/Applications/Phasm.app`.

## Конфигурация

Phasm читает глобальные настройки из `~/.config/phasm/config.toml` и необязательные переопределения для конкретного проекта из `.phasm.toml` в корне воркспейса.

```toml
theme = "system" # "system", "dark", or "light"
editor_font_name = "SFMono-Regular"
editor_font_size = 13
tab_width = 4
left_sidebar_width = 250
right_terminal_width = 420
ignored_directories = [".DS_Store", ".build", ".git", ".swiftpm", "node_modules"]
large_file_threshold_bytes = 1048576

[[agents]]
name = "Claude Code"
command = "claude"

[[agents]]
name = "Codex"
command = "codex"
```

Встроенные пресеты агентов по умолчанию: `Claude Code` (`claude`), `Codex` (`codex`), `Antigravity` (`agy`) и `OpenCode` (`opencode`).

## Лицензия

[MIT](LICENSE)
