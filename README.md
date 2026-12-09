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

### 💡 Tips
- Use a **gigabit cable** for NDI; on Wi‑Fi or a 100 Mbit link use 1080p / 30 fps and *saver mode*
- The **network light** in the window header shows link speed and how full the network is
- **UK / EN** button in the header switches the interface language

### 🚀 Features
- 🧩 **Multiple sources at once**: display, all windows of an app, or a single window — each one is its own NDI/Syphon output
- ⚡ FPS 10–120 (or custom), resolution 720p–4K, crop and cursor — all changeable live
- 🎞️ Steady NDI frame rate, UYVY saver mode
- 🖼️ **Canvases**: your own sources straight from video memory or any NDI source on the network; ⌃⌥⌘C hides all
- 🎚️ **Audio mixer**: all system audio or selected apps, a fader for each
- 🔴 **vMix**: tally (PROGRAM/PREVIEW), auto-add inputs, Cut / Fade / Record / Stream
- 🎛️ **Resolume / OBS**: OSC on start/stop, scene switching
- 📡 **OSC control** (Resolume, TouchOSC, Companion, Stream Deck)
- 📶 Network indicator (link speed, real traffic, link usage)
- 🇺🇦 / 🇬🇧 interface, menu bar icon, global hotkeys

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

### 💡 Поради
- Для NDI використовуйте **гігабітний кабель**; на Wi‑Fi чи 100 Мбіт ставте 1080p / 30 fps і *економний режим*
- **Індикатор мережі** в шапці вікна показує швидкість підключення й завантаження мережі
- Кнопка **UK / EN** у шапці перемикає мову інтерфейсу

### 🚀 Можливості
- 🧩 **Кілька джерел одночасно**: екран, усі вікна програми або окреме вікно — кожне окремим NDI/Syphon-виходом
- ⚡ FPS 10–120 (або свій), роздільність 720p–4K, кроп і курсор — змінюються прямо в ефірі
- 🎞️ Рівна частота кадрів у NDI, економний режим UYVY
- 🖼️ **Полотна**: свої джерела напряму з відеопам'яті або будь-яке NDI з мережі; ⌃⌥⌘C — сховати всі
- 🎚️ **Звуковий мікшер**: весь звук системи або обрані програми, фейдер для кожної
- 🔴 **vMix**: tally (PROGRAM/PREVIEW), автододавання входів, Cut / Fade / Запис / Стрім
- 🎛️ **Resolume / OBS**: OSC під час старту/стопу, перемикання сцен
- 📡 **Керування через OSC** (Resolume, TouchOSC, Companion, Stream Deck)
- 📶 Індикатор мережі (швидкість підключення, реальний трафік, завантаження каналу)
- 🇺🇦 / 🇬🇧 інтерфейс, іконка в рядку меню, гарячі клавіші

<details>
<summary>🛠️ Збірка з коду (для розробників)</summary>

Потрібні Command Line Tools (`xcode-select --install`) і [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/download/).
- `build.command` — подвійний клік: збирає `build/NDI Capture.app` (лог у `build_log.txt`)
- `package.command` — збирає й пакує `NDI Capture.zip` з інструкцією

Syphon скачується й збирається автоматично. NDI runtime вбудовується в програму під час збірки і в репозиторій не входить. Версія — файл `VERSION`, номер збірки збільшується автоматично.
</details>

---

<sub>NDI® is a registered trademark of Vizrt NDI AB · NDI® — зареєстрована торгова марка Vizrt NDI AB. Syphon is open source (BSD).</sub>
