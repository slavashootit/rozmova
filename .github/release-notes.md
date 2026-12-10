## Що нового в 0.15.0

- **Звіт про дзвінок може писати різна нейронка.** Anthropic (як і раніше, типово), xAI Grok, OpenAI або будь-який OpenAI-сумісний сервер, зокрема локальний. Налаштування → «Розпізнавання» → «Звіт про дзвінок», у кожного провайдера свій ключ.

## What's new in 0.15.0

- **Pick who writes the call report.** Anthropic (still the default), xAI Grok, OpenAI, or any OpenAI-compatible server, local ones included. Settings → Speech → Call report; each provider keeps its own key.

**Install:** drag Rozmova into Applications, or run `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`. The app is not notarized: on first launch open System Settings → Privacy & Security → Open Anyway.

## Встановлення

1. Завантаж `Rozmova.dmg` нижче й відкрий його. Або одним рядком у Терміналі: `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`
2. Перетягни **Rozmova** у **Програми** (Applications).
3. Перший запуск: програма не нотаризована Apple, тож macOS її спершу заблокує.
   Відкрий **Системні параметри → Приватність і безпека**, прогорни вниз і натисни **«Усе одно відкрити»**.
   Або одною командою в Терміналі: `xattr -dr com.apple.quarantine /Applications/Rozmova.app`

Потрібні macOS 14+ і Mac на Apple Silicon (M1 і новіші).
