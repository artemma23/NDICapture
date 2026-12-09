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

### 📦 Install
1. Download **NDI.Capture.zip** from the [latest release](../../releases/latest), unzip, drag the app to Applications
2. First launch: right-click → Open
   (macOS 15 Sequoia: System Settings → Privacy & Security → Open Anyway)
3. Allow Screen Recording and restart the app

NDI is built in — nothing else to install. A Windows 10/11 version is planned.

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

### 🛠️ Build from source
Requires only Command Line Tools (`xcode-select --install`) and the [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/download/).
- `build.command` — double-click: builds `build/NDI Capture.app` (log in `build_log.txt`)
- `package.command` — builds and packs `NDI Capture.zip` with instructions

Syphon is downloaded and built automatically. The NDI runtime (`libndi.dylib`) is embedded into the app at build time and is not part of the repository.
The version lives in `VERSION`; the build number increases automatically.

---

<a name="ukrainian"></a>
## 🇺🇦 Українська

Нативна програма для Mac на Apple Silicon (M1–M4, macOS 14+): захоплення екранів, програм і вікон
з виходом у **NDI** (vMix, OBS, Resolume по мережі), **Syphon** (Resolume/OBS на цьому ж Маці)
і на **полотна** — повноекранні виходи на зовнішні монітори (зокрема на вхід ATEM через HDMI).

### 📦 Встановлення
1. Завантажте **NDI.Capture.zip** з [останнього релізу](../../releases/latest), розпакуйте й перетягніть програму в «Програми»
2. Перший запуск: правий клік → «Відкрити»
   (macOS 15 Sequoia: Системні параметри → Конфіденційність і безпека → «Усе одно відкрити»)
3. Дозвольте «Запис екрана» і перезапустіть програму

NDI вже вбудований — нічого додатково встановлювати не треба. Версія для Windows 10/11 — у планах.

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

### 🛠️ Збірка з коду
Потрібні лише Command Line Tools (`xcode-select --install`) і [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/download/).
- `build.command` — подвійний клік: збирає `build/NDI Capture.app` (лог у `build_log.txt`)
- `package.command` — збирає й пакує `NDI Capture.zip` з інструкцією

Syphon скачується й збирається автоматично. NDI runtime (`libndi.dylib`) вбудовується в програму під час збірки і в репозиторій не входить.
Версія — у файлі `VERSION`, номер збірки збільшується автоматично.

---

<sub>NDI® is a registered trademark of Vizrt NDI AB · NDI® — зареєстрована торгова марка Vizrt NDI AB. Syphon is open source (BSD).</sub>
