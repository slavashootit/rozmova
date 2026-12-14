## Що нового в 0.16.1

- **Твій голос не губиться, коли сідають навушники.** Раніше, якщо посеред дзвінка розряджались або відключались AirPods, дзвінок переходив на мікрофон Мака, а Rozmova далі «слухала» мертві навушники й писала тишу. Тепер вона сама перепідключається, а якщо від мікрофона кілька секунд іде порожнеча, переходить на мікрофон Мака. Повернулись навушники або вибрав інший мікрофон — запис іде з нього.

## What's new in 0.16.1

- **Your voice survives flat headphones.** If AirPods ran out or disconnected mid-call, the call moved to the Mac's microphone while Rozmova kept listening to the dead headphones and recorded silence. Now it reconnects on its own, and if the microphone gives nothing for a few seconds it moves to the Mac's built-in microphone. When the headphones come back or you pick another microphone, recording follows.

**Install:** drag Rozmova into Applications, or run `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`. The app is not notarized: on first launch open System Settings → Privacy & Security → Open Anyway.

## Встановлення

1. Завантаж `Rozmova.dmg` нижче й відкрий його. Або одним рядком у Терміналі: `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`
2. Перетягни **Rozmova** у **Програми** (Applications).
3. Перший запуск: програма не нотаризована Apple, тож macOS її спершу заблокує.
   Відкрий **Системні параметри → Приватність і безпека**, прогорни вниз і натисни **«Усе одно відкрити»**.
   Або одною командою в Терміналі: `xattr -dr com.apple.quarantine /Applications/Rozmova.app`

Потрібні macOS 14+ і Mac на Apple Silicon (M1 і новіші).
