#!/bin/zsh
# Installs Sky Widget to ~/Applications and starts it at every login.
#
#   One line:       curl -fsSL https://raw.githubusercontent.com/thecodingstar/sky-widget/main/install.sh | zsh
#   From a clone:   ./install.sh --from-source        (builds it; needs the Xcode Command Line Tools)
#   Uninstall:      curl -fsSL https://raw.githubusercontent.com/thecodingstar/sky-widget/main/install.sh | zsh -s -- --uninstall
set -euo pipefail

REPO=thecodingstar/sky-widget
LABEL=io.github.thecodingstar.sky-widget
DEST="$HOME/Applications/SkyWidget.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
MODE=${1:-}

if (( $(sw_vers -productVersion | cut -d. -f1) < 26 )); then
    echo "Sky Widget needs macOS 26 or later (this Mac has $(sw_vers -productVersion))."
    exit 1
fi

# Stop a running copy first (also how an update replaces itself).
launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
pkill -x SkyWidget 2>/dev/null || true

if [[ $MODE == --uninstall ]]; then
    rm -rf "$DEST" "$PLIST"
    echo "Sky Widget removed."
    echo "Its settings and today's stats stay until you delete them:"
    echo "  defaults delete $LABEL; rm -rf ~/Library/Application\\ Support/SkyWidget"
    exit 0
fi

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ $MODE == --from-source ]]; then
    cd "${0:A:h}"
    ./build.sh
    rm -rf "$DEST"
    cp -R build/SkyWidget.app "$DEST"
else
    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT
    echo "Downloading the latest Sky Widget…"
    curl -fsSL "https://github.com/$REPO/releases/latest/download/SkyWidget.zip" -o "$TMP/SkyWidget.zip"
    ditto -x -k "$TMP/SkyWidget.zip" "$TMP"
    rm -rf "$DEST"
    mv "$TMP/SkyWidget.app" "$DEST"
fi

# launchd runs the app itself (not `open`), so it comes back if it ever crashes.
# "Quit Sky Widget" exits cleanly and is respected until the next login.
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$DEST/Contents/MacOS/SkyWidget</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
PLIST

launchctl bootstrap "gui/$UID" "$PLIST"   # RunAtLoad also starts it now
echo "Installed: $DEST"
echo "Sky Widget is on your desktop and starts at every login. Right-click it for options."
