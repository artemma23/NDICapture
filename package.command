#!/bin/bash
# Double-click: builds the latest NDI Capture and packs it with instructions into "NDI Capture.zip".
cd "$(dirname "$0")"
chmod +x build.sh
echo "1/2 Збірка… (лог: build_log.txt)"
./build.sh 2>&1 | tee build_log.txt
status=${PIPESTATUS[0]}
echo "EXIT_CODE=$status" >> build_log.txt
if [ "$status" != 0 ]; then
    echo "❌ Збірка не вдалася. Напиши Claude «готово» — він прочитає build_log.txt."
    read -n 1 -s -r -p "Натисни будь-яку клавішу…"; exit 1
fi

echo "2/2 Пакування…"
PKG="build/package/NDI Capture"
rm -rf build/package "NDI Capture.zip"
mkdir -p "$PKG"
cp -R "build/NDI Capture.app" "$PKG/"
cp "Інструкція.txt" "$PKG/"
codesign --verify --deep "$PKG/NDI Capture.app" && echo "   підпис ок"
# ditto keeps the app bundle, permissions and signature intact (unlike some zip tools).
ditto -c -k --sequesterRsrc --keepParent "$PKG" "NDI Capture.zip"
echo "PACKAGE_OK $(du -h "NDI Capture.zip" | cut -f1)" >> build_log.txt
echo ""
echo "✅ Готово: NDI Capture.zip ($(du -h "NDI Capture.zip" | cut -f1)) — можна надсилати."
open -R "NDI Capture.zip"
read -n 1 -s -r -p "Натисни будь-яку клавішу, щоб закрити вікно…"
