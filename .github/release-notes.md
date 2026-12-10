## Що нового в 0.14.0

- **Англійський інтерфейс.** Мова перемикається в Налаштування → «Записи» → «Мова інтерфейсу». Типово береться з мови macOS.
- Звіт про дзвінок в англійському інтерфейсі пишеться англійською.
- Звіт став коротшим: теми, хто що робить, відкриті питання.

## What's new in 0.14.0

- **English interface.** Settings → Recordings → Interface language. By default it follows your macOS language.
- With the English interface, call reports are written in English.
- Reports are shorter: topics, who does what, open questions.

**Install:** drag Rozmova into Applications, or run `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`. The app is not notarized: on first launch open System Settings → Privacy & Security → Open Anyway.

## Встановлення

1. Завантаж `Rozmova.dmg` нижче й відкрий його. Або одним рядком у Терміналі: `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`
2. Перетягни **Rozmova** у **Програми** (Applications).
3. Перший запуск: програма не нотаризована Apple, тож macOS її спершу заблокує.
   Відкрий **Системні параметри → Приватність і безпека**, прогорни вниз і натисни **«Усе одно відкрити»**.
   Або одною командою в Терміналі: `xattr -dr com.apple.quarantine /Applications/Rozmova.app`

Потрібні macOS 14+ і Mac на Apple Silicon (M1 і новіші).
