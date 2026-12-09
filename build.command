#!/bin/bash
# Double-click in Finder: builds NDI Capture and saves the full log to build_log.txt next to this file.
cd "$(dirname "$0")"
chmod +x build.sh
echo "Сборка NDI Capture… (лог: build_log.txt)"
./build.sh 2>&1 | tee build_log.txt
status=${PIPESTATUS[0]}
echo "EXIT_CODE=$status" >> build_log.txt
if [ "$status" = 0 ]; then
    echo ""
    echo "✅ Готово. Программа: build/NDI Capture.app"
    open -R "build/NDI Capture.app"
else
    echo ""
    echo "❌ Ошибка сборки. Напиши Claude «готово» — он прочитает build_log.txt и исправит."
fi
echo ""
read -n 1 -s -r -p "Нажми любую клавишу, чтобы закрыть окно…"
