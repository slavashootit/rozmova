## Що нового в 0.16.0

- **Новий вигляд.** Темна тема, фіолетовий акцент, нова іконка з двома репліками й кольоровий значок у рядку меню. Налаштування тепер розкладені по розділах, а ключі API у вікні більше не показуються.
- **Сторінка дзвінка.** Свій плеєр з доріжкою розмови, де видно, хто коли говорив. Важливі моменти зібрані в окрему колонку й не зсувають розшифровку.
- **«Спитай свої дзвінки».** Велике поле, приклади й останні питання. Відповідь з'являється окремою карткою, а номери в ній ведуть до місця в розмові, звідки це взято.
- **Огляд, Календар, Люди.** На Огляді можна перемкнути період і подивитися хвилини по днях. У Календарі записані дзвінки підсвічені. У «Людях» видно, хто скільки говорив, і можна послухати голос.
- **Важливі моменти** (⌃⌥M) тепер підтверджуються карткою й тихим звуком.
- **Оновлення без зайвих питань.** Релізи підписані одним постійним сертифікатом, тож macOS більше не питає дозволи щоразу. Програма ставить лише підписані оновлення, а якщо перевірка не вдалась, пише чому. Після цього оновлення macOS ще раз попросить пароль до ключів, і це востаннє.
- Виправлено: програма не зависає й не губить розшифровку, поки macOS показує вікно дозволу чи пароля.

## What's new in 0.16.0

- **A new look.** Dark theme, violet accent, a new two-bubble icon and a coloured menu bar sign. Settings are split into sections, and the window never shows your API keys.
- **Call page.** Its own player with a talk track that shows who spoke when. Important moments sit in a column of their own and no longer push the transcript away.
- **Ask your calls.** A large field, examples and recent questions. The answer comes as a card, and its numbers jump to the place in the call it came from.
- **Overview, Calendar, People.** Switch the period on Overview and see minutes by day. Recorded calls stand out in Calendar. People shows each person's share of the talk, with a voice sample to play.
- **Important moments** (⌃⌥M) are confirmed with a card and a soft sound.
- **Updates without the nagging.** Releases are signed with one permanent certificate, so macOS stops asking for permissions after every update. The app installs only signed updates and says why when a check fails. After this update macOS asks for the keychain password one last time.
- Fixed: the app no longer freezes or loses a transcript while macOS shows a permission or password window.

**Install:** drag Rozmova into Applications, or run `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`. The app is not notarized: on first launch open System Settings → Privacy & Security → Open Anyway.

## Встановлення

1. Завантаж `Rozmova.dmg` нижче й відкрий його. Або одним рядком у Терміналі: `curl -fsSL https://slavashootit.github.io/rozmova/install.sh | bash`
2. Перетягни **Rozmova** у **Програми** (Applications).
3. Перший запуск: програма не нотаризована Apple, тож macOS її спершу заблокує.
   Відкрий **Системні параметри → Приватність і безпека**, прогорни вниз і натисни **«Усе одно відкрити»**.
   Або одною командою в Терміналі: `xattr -dr com.apple.quarantine /Applications/Rozmova.app`

Потрібні macOS 14+ і Mac на Apple Silicon (M1 і новіші).
