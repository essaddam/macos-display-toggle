#!/bin/bash
set -euo pipefail

case "$#:$*" in
    0:|1:--build-only) ;;
    *) echo "Usage : $0 [--build-only]" >&2; exit 2 ;;
esac

cd "$(dirname "$0")"
build_app="build/Display Toggle.app"
mkdir -p "$build_app/Contents/MacOS"

/usr/bin/xcrun clang -O2 -Wall -Wextra -Werror -fobjc-arc -mmacosx-version-min=14.0 \
    -c VirtualDisplay.m -o build/VirtualDisplay.o
/usr/bin/xcrun swiftc -O -warnings-as-errors -target arm64-apple-macosx14.0 \
    -import-objc-header VirtualDisplay.h DisplayToggle.swift DisplayControls.swift build/VirtualDisplay.o \
    -o "$build_app/Contents/MacOS/macos-display-toggle"
/usr/bin/install -m 644 Info.plist "$build_app/Contents/Info.plist"

if [[ "$#" -eq 1 ]]; then
    exit 0
fi

label=com.macos-display-toggle.hotkey
domain="gui/$(id -u)"
app="$HOME/Applications/Display Toggle.app"
binary="$app/Contents/MacOS/macos-display-toggle"
command="$HOME/.local/bin/macos-display-toggle"
agent="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/macos-display-toggle.log"
plist="build/$label.plist"

mkdir -p "$(dirname "$binary")" "$(dirname "$command")" "$(dirname "$agent")" "$(dirname "$log")"
/usr/bin/plutil -create xml1 "$plist"
/usr/bin/plutil -insert Label -string "$label" "$plist"
/usr/bin/plutil -insert ProgramArguments -array "$plist"
/usr/bin/plutil -insert ProgramArguments.0 -string "$binary" "$plist"
/usr/bin/plutil -insert ProgramArguments.1 -string --listen "$plist"
/usr/bin/plutil -insert RunAtLoad -bool true "$plist"
/usr/bin/plutil -insert AbandonProcessGroup -bool true "$plist"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$plist"
/usr/bin/plutil -insert StandardErrorPath -string "$log" "$plist"
/usr/bin/plutil -lint "$plist"

if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
fi
/usr/bin/install -m 755 "$build_app/Contents/MacOS/macos-display-toggle" "$binary"
/usr/bin/install -m 644 Info.plist "$app/Contents/Info.plist"
ln -sfn "$binary" "$command"
/usr/bin/install -m 644 "$plist" "$agent"
launchctl bootstrap "$domain" "$agent"
