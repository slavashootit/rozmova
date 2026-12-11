#!/bin/bash
# Fails unless the built app is signed with a certificate the in-app updater accepts (the list in
# AppDelegate.swift). A release signed with anything else could not be installed by anyone.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${1:-build/Rozmova.app}"
for HASH in $(grep -oE '"[0-9a-f]{40}"' Sources/Rozmova/AppDelegate.swift | tr -d '"'); do
    if codesign --verify --deep --strict -R="identifier \"com.slava.rozmova\" and certificate leaf = H\"$HASH\"" "$APP" 2>/dev/null; then
        echo "Release signature accepted by the updater: $HASH"
        exit 0
    fi
done
echo "::error::$APP is not signed with a certificate the updater accepts"
codesign -dvv -r- "$APP" 2>&1 || true
exit 1
