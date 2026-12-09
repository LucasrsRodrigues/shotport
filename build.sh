#!/bin/zsh
# Compila o Shotport e assina com o certificado local "Meetport Local Development"
# (chaveiro ~/Library/Keychains/meetport-dev.keychain-db). Assinatura estável = a permissão de
# Gravação de Tela sobrevive a rebuilds (ad-hoc zera a cada build; provado na Fase 0).
# Uso: ./build.sh [Debug|Release]   → build/Build/Products/<config>/Shotport.app
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
CONFIG="${1:-Debug}"
IDENTITY="Meetport Local Development"
KC="$HOME/Library/Keychains/meetport-dev.keychain-db"
security unlock-keychain -p "$(cat "$HOME/Library/Application Support/Meetport-Lab/.dev-keychain-password")" "$KC"
xcodegen generate -q
xcodebuild -project Shotport.xcodeproj -scheme Shotport -configuration "$CONFIG" -destination "platform=macOS,arch=arm64" -derivedDataPath build -quiet
APP="build/Build/Products/$CONFIG/Shotport.app"
codesign --force --deep --options runtime --entitlements App/Shotport.entitlements --keychain "$KC" --sign "$IDENTITY" "$APP"
codesign -dr - "$APP" 2>&1 | grep designated
echo "$APP"
