# NDI Capture

Created by Artem Z. · Зворотний зв'язок: [Telegram](https://t.me/artem2309)

### ⬇️ [Завантажити останню версію](../../releases/latest)

Mac на Apple Silicon (M1–M4), macOS 14 Sonoma або новіша. NDI вже вбудований.
Перший запуск: правий клік → «Відкрити» (на Sequoia: Системні параметри → Конфіденційність і безпека → «Усе одно відкрити»),
потім дозвольте «Запис екрана». Версія для Windows 10/11 — у планах.

Нативна програма для Mac на Apple Silicon (M1–M4, macOS 14+): захоплення екранів, програм і вікон
з виходом у **NDI** (vMix, OBS, Resolume по мережі), **Syphon** (Resolume/OBS на цьому ж Маці)
і на **полотна** — повноекранні виходи на зовнішні монітори (у тому числі на вхід ATEM через HDMI).

## Можливості

- **Багато джерел одночасно**: екран, усі вікна програми або окреме вікно; кожне — окремий NDI/Syphon-вихід
- FPS 10–120 (або свій), роздільність 720p–4K, кроп і курсор — змінюються прямо в ефірі
- Рівна частота кадрів у NDI, економний режим UYVY
- **Полотна (Canvas)**: свої джерела напряму з відеопам'яті або будь-яке NDI з мережі; ⌃⌥⌘C — сховати всі
- **Звуковий мікшер**: весь звук системи або обрані програми, фейдер для кожної
- **vMix**: tally (PROGRAM/PREVIEW), автододавання входів, Cut / Fade / Запис / Стрім
- **Resolume / OBS**: OSC під час старту/стопу, перемикання сцен
- **Керування через OSC** (Resolume, TouchOSC, Companion, Stream Deck)
- Індикатор мережі (швидкість підключення, реальний трафік, завантаження каналу)
- Інтерфейс українською та англійською, іконка в рядку меню, гарячі клавіші

## Збірка

Потрібні лише Command Line Tools (`xcode-select --install`) і [NDI SDK for Apple](https://ndi.video/for-developers/ndi-sdk/download/).

- `build.command` — подвійний клік: збирає `build/NDI Capture.app` (лог у `build_log.txt`)
- `package.command` — збирає й пакує `NDI Capture.zip` з інструкцією для передачі іншим

Syphon скачується й збирається автоматично. NDI runtime (`libndi.dylib`) вбудовується в програму під час збірки
і в репозиторій не входить.

Версія — у файлі `VERSION`, номер збірки збільшується автоматично.

## Структура

| Файл | Що всередині |
|---|---|
| `Sources/App.swift` | інтерфейс (вкладки, мікшер, полотна, інтеграції) |
| `Sources/CaptureEngine.swift` | захоплення ScreenCaptureKit, NDI/Syphon-вихід |
| `Sources/Channels.swift` | джерела та їхні налаштування |
| `Sources/Canvas.swift` | полотна, приймання NDI |
| `Sources/AudioMixer.swift` | звуковий мікшер |
| `Sources/Controller.swift` | логіка, OSC-команди, гарячі клавіші |
| `Sources/Integrations.swift` | OSC, vMix, OBS |
| `Sources/NetworkMonitor.swift` | індикатор мережі |
| `Sources/Lang.swift` | перемикач мови UK/EN |
| `Sources/ndi_loader.c` | завантаження NDI runtime |
| `Sources/syphon_bridge.m` | Syphon-сервер |

---

NDI® — зареєстрована торгова марка Vizrt NDI AB. Syphon — відкритий фреймворк (BSD).
