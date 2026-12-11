#!/bin/bash
# Puts the release signing certificate into a throwaway keychain, so every release carries the same
# signature and macOS keeps the Microphone and audio-recording permissions across updates.
# Needs ROZMOVA_SIGN_P12 (base64), ROZMOVA_SIGN_PASSWORD and a folder for the keychain.
set -euo pipefail

DIR="${1:?usage: import-signing.sh <folder>}"
KEYCHAIN="$DIR/rozmova-signing.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"

trap 'rm -f "$DIR/rozmova-signing.p12"' EXIT
printf '%s' "$ROZMOVA_SIGN_P12" | base64 --decode > "$DIR/rozmova-signing.p12"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$DIR/rozmova-signing.p12" -k "$KEYCHAIN" -P "$ROZMOVA_SIGN_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" > /dev/null
# codesign only finds identities in keychains on the search list.
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')
