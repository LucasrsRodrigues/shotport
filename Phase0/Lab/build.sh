#!/bin/zsh
# Compila o Shotport Lab e assina com o certificado local já usado pelo Meetport e pelo Clipport
# ("Meetport Local Development", chaveiro próprio). Assinatura estável = a permissão de Gravação
# de Tela continua valendo depois de recompilar (com ad-hoc o macOS a esquece).
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
IDENTITY="Meetport Local Development"
KC="$HOME/Library/Keychains/meetport-dev.keychain-db"
security unlock-keychain -p "$(cat "$HOME/Library/Application Support/Meetport-Lab/.dev-keychain-password")" "$KC"
xcodegen generate -q
xcodebuild -project ShotportLab.xcodeproj -scheme ShotportLab -configuration Release -derivedDataPath build.noindex -quiet
APP="build.noindex/Build/Products/Release/Shotport Lab.app"
codesign --force --deep --options runtime --entitlements Lab/Lab.entitlements --keychain "$KC" --sign "$IDENTITY" "$APP"
codesign -dr - "$APP" 2>&1 | grep designated
echo "$APP"
