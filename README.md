<p align="center">
  <img src="Resources/AppIcon-1024.png" width="160" alt="NDI Capture icon">
</p>

<h1 align="center">NDI Capture</h1>

<p align="center">
  Created by Artem Z. · 💬 <a href="https://t.me/artem2309">Telegram</a>
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇️ Download the latest version / Завантажити останню версію</b></a>
</p>

<p align="center">
  🇬🇧 <a href="#english">English</a> &nbsp;|&nbsp; 🇺🇦 <a href="#ukrainian">Українська</a>
</p>

---

<a name="english"></a>
## 🇬🇧 English

Native Mac app for Apple Silicon (M1–M4, macOS 14+): capture screens, apps and windows and send them to
**NDI** (vMix, OBS, Resolume over the network), **Syphon** (Resolume/OBS on the same Mac) and to
**canvases** — fullscreen outputs on external displays (including an ATEM input via HDMI).
It can also create **virtual displays** — extra screens for PowerPoint, Keynote or PDFs that go straight out over Syphon and NDI.

### 📦 Step 1 — Download and install
1. Open the [latest release](../../releases/latest) and download **NDI.Capture.zip** (under *Assets*)
2. Double-click the zip — the **NDI Capture** folder appears
3. Drag **NDI Capture.app** into the **Applications** folder

> Needs a Mac with Apple Silicon (M1–M4) and macOS 14 Sonoma or newer. NDI is built in — nothing else to install.

### 🔓 Step 2 — First launch
The app is not from the App Store, so macOS blocks it the first time:
- **macOS 14 Sonoma:** right-click the app → **Open** → **Open**
- **macOS 15 Sequoia and newer:** try to open it, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**
- If neither works, open **Terminal** and run:
  ```
  xattr -dr com.apple.quarantine "/Applications/NDI Capture.app"
  ```

### 🎬 Step 3 — Allow screen recording
1. On first launch the app asks for permission — or open **System Settings → Privacy & Security → Screen & System Audio Recording**
2. Turn on **NDI Capture**
3. **Quit the app and open it again** (macOS applies the permission only after a restart)

### ▶️ Step 4 — Start streaming
1. **Sources** tab: in *Capture* pick a display, an app or a window; set FPS and resolution
2. Press **Start** — the source is live
3. Receive it:
   - **vMix / OBS / another computer:** add the NDI source **`YOUR-MAC (Mac Capture)`**
   - **Resolume / OBS on the same Mac:** use **Syphon** → *NDI Capture – Mac Capture*
4. Need more? Press **＋ Add** for another source, use **Canvases** for external monitors / ATEM, **Audio** for sound

### 🖥️ Virtual displays (presentations)
1. **Virtual displays** tab → **＋ Add display** → turn on **Display on**
2. Pick the resolution (1920×1080 by default) and the **project frame rate** — the same as in Resolume, OBS, vMix, ProPresenter or OpenMix (25p · 29.97p · 30p · 50p · 59.94p · 60p)
3. Click a square around your main display to choose where the new screen sits
4. Drag PowerPoint / Keynote / a PDF onto it — it's already live as **Syphon** and **NDI** with the display's name
5. Displays exist while NDI Capture is open (it keeps running in the menu bar); they come back by themselves at the next launch

### 💡 Tips
- Use a **gigabit cable** for NDI; on Wi‑Fi or a 100 Mbit link use 1080p / 30 fps and *saver mode*
- The **network light** in the window header shows link speed and how full the network is
- **UK / EN** button in the header switches the interface language
- Set the **project frame rate** of a virtual display to your production rate (e.g. 50p) — motion stays perfectly even
- Updates: click the version in the header → **Update now**

### 🚀 Features
- 🧩 **Multiple sources at once**: display, all windows of an app, or a single window — each one is its own NDI/Syphon output
- ⚡ FPS 10–120 (or custom), resolution 720p–4K, crop and cursor — all changeable live
- 🎞️ Steady NDI frame rate, UYVY saver mode
- 🖼️ **Canvases**: your own sources straight from video memory or any NDI source on the network; ⌃⌥⌘C hides all
- 🖥️ **Virtual displays**: extra screens up to 4K, project frame rate 25–60p, position map, captured to Syphon + NDI automatically
- 🖱️ Smooth mouse pointer drawn by the app (doesn't vanish on virtual displays)
- 🎚️ **Audio mixer**: all system audio or selected apps, a fader for each
- 🔴 **vMix**: tally (PROGRAM/PREVIEW), auto-add inputs, Cut / Fade / Record / Stream
- 🎛️ **Resolume / OBS**: OSC on start/stop, scene switching
- 📡 **OSC control** (Resolume, TouchOSC, Companion, Stream Deck)
- 📶 Network indicator (link speed, real traffic, link usage)
- 🇺🇦 / 🇬🇧 interface, menu bar icon, global hotkeys
- ⬆️ Built-in updates from GitHub, permanent signature (screen permission survives updates)

<details>
<summary>🛠️ Build from source (for developers)</summary>

Requires Command Line Tools (`xcode-select --install`) and the [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/download/).
- `build.command` — double-click: builds `build/NDI Capture.app` (log in `build_log.txt`)
- `package.command` — builds and packs `NDI Capture.zip` with instructions

Syphon is downloaded and built automatically. The NDI runtime is embedded into the app at build time and is not part of the repository. Version: `VERSION` file; the build number increases automatically.
</details>

---

<a name="ukrainian"></a>
## 🇺🇦 Українська

Нативна програма для Mac на Apple Silicon (M1–M4, macOS 14+): захоплення екранів, програм і вікон
з виходом у **NDI** (vMix, OBS, Resolume по мережі), **Syphon** (Resolume/OBS на цьому ж Маці)
і на **полотна** — повноекранні виходи на зовнішні монітори (зокрема на вхід ATEM через HDMI).
А ще вона створює **віртуальні екрани** — додаткові екрани для PowerPoint, Keynote чи PDF, які одразу йдуть по Syphon та NDI.

### 📦 Крок 1 — Завантажте й встановіть
1. Відкрийте [останній реліз](../../releases/latest) і завантажте **NDI.Capture.zip** (розділ *Assets*)
2. Двічі клацніть по zip — з'явиться папка **NDI Capture**
3. Перетягніть **NDI Capture.app** у папку **«Програми»**

> Потрібен Mac на Apple Silicon (M1–M4) і macOS 14 Sonoma або новіша. NDI вже вбудований — нічого додатково встановлювати не треба.

### 🔓 Крок 2 — Перший запуск
Програма не з App Store, тому першого разу macOS її блокує:
- **macOS 14 Sonoma:** правий клік по програмі → **«Відкрити»** → **«Відкрити»**
- **macOS 15 Sequoia і новіші:** спробуйте відкрити, потім **Системні параметри → Конфіденційність і безпека**, прокрутіть вниз і натисніть **«Усе одно відкрити»**
- Якщо не виходить — відкрийте **Термінал** і виконайте:
  ```
  xattr -dr com.apple.quarantine "/Applications/NDI Capture.app"
  ```

### 🎬 Крок 3 — Дозвольте запис екрана
1. Під час першого запуску програма попросить дозвіл — або відкрийте **Системні параметри → Конфіденційність і безпека → Записування системного звуку й екрана**
2. Увімкніть **NDI Capture**
3. **Закрийте програму й відкрийте знову** (macOS застосовує дозвіл лише після перезапуску)

### ▶️ Крок 4 — Почніть трансляцію
1. Вкладка **«Джерела»**: у пункті *«Що захоплювати»* оберіть екран, програму чи вікно; виставте FPS і роздільність
2. Натисніть **«Запустити»** — джерело в ефірі
3. Прийміть його:
   - **vMix / OBS / інший комп'ютер:** додайте NDI-джерело **`ІМ'Я-МАКА (Mac Capture)`**
   - **Resolume / OBS на цьому ж Маці:** використовуйте **Syphon** → *NDI Capture – Mac Capture*
4. Потрібно більше? **＋ Додати** — ще одне джерело, **«Полотна»** — вихід на монітори / ATEM, **«Звук»** — звук

### 🖥️ Віртуальні екрани (презентації)
1. Вкладка **«Віртуальні екрани»** → **«＋ Додати екран»** → увімкніть **«Екран увімкнено»**
2. Оберіть роздільність (за замовчуванням 1920×1080) і **частоту проекту** — ту саму, що в Resolume, OBS, vMix, ProPresenter чи OpenMix (25p · 29.97p · 30p · 50p · 59.94p · 60p)
3. Клацніть квадратик навколо основного екрана — туди стане новий екран
4. Перетягніть на нього PowerPoint / Keynote / PDF — він уже в ефірі як **Syphon** і **NDI** з назвою екрана
5. Екрани працюють, поки відкрита NDI Capture (вона живе в рядку меню); наступного запуску з'являються самі

### 💡 Поради
- Для NDI використовуйте **гігабітний кабель**; на Wi‑Fi чи 100 Мбіт ставте 1080p / 30 fps і *економний режим*
- **Індикатор мережі** в шапці вікна показує швидкість підключення й завантаження мережі
- Кнопка **UK / EN** у шапці перемикає мову інтерфейсу
- Ставте віртуальному екрану **частоту проекту** таку ж, як у вашій програмі (напр. 50p) — рух буде ідеально рівним
- Оновлення: клацніть на версію в шапці → **«Оновити зараз»**

### 🚀 Можливості
- 🧩 **Кілька джерел одночасно**: екран, усі вікна програми або окреме вікно — кожне окремим NDI/Syphon-виходом
- ⚡ FPS 10–120 (або свій), роздільність 720p–4K, кроп і курсор — змінюються прямо в ефірі
- 🎞️ Рівна частота кадрів у NDI, економний режим UYVY
- 🖼️ **Полотна**: свої джерела напряму з відеопам'яті або будь-яке NDI з мережі; ⌃⌥⌘C — сховати всі
- 🖥️ **Віртуальні екрани**: додаткові екрани до 4K, частота проекту 25–60p, схема розташування, автоматичне захоплення в Syphon + NDI
- 🖱️ Плавний курсор, який малює сама програма (не зникає на віртуальних екранах)
- 🎚️ **Звуковий мікшер**: весь звук системи або обрані програми, фейдер для кожної
- 🔴 **vMix**: tally (PROGRAM/PREVIEW), автододавання входів, Cut / Fade / Запис / Стрім
- 🎛️ **Resolume / OBS**: OSC під час старту/стопу, перемикання сцен
- 📡 **Керування через OSC** (Resolume, TouchOSC, Companion, Stream Deck)
- 📶 Індикатор мережі (швидкість підключення, реальний трафік, завантаження каналу)
- 🇺🇦 / 🇬🇧 інтерфейс, іконка в рядку меню, гарячі клавіші
- ⬆️ Вбудовані оновлення з GitHub, постійний підпис (дозвіл на запис екрана не злітає після оновлень)

<details>
<summary>🛠️ Збірка з коду (для розробників)</summary>

Потрібні Command Line Tools (`xcode-select --install`) і [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/download/).
- `build.command` — подвійний клік: збирає `build/NDI Capture.app` (лог у `build_log.txt`)
- `package.command` — збирає й пакує `NDI Capture.zip` з інструкцією

Syphon скачується й збирається автоматично. NDI runtime вбудовується в програму під час збірки і в репозиторій не входить. Версія — файл `VERSION`, номер збірки збільшується автоматично.
</details>

---

<sub>NDI® is a registered trademark of Vizrt NDI AB · NDI® — зареєстрована торгова марка Vizrt NDI AB. Syphon is open source (BSD).</sub>
