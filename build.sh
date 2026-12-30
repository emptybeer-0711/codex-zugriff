set -eu
cd "$(dirname "$0")"
out=$(mktemp -d /private/tmp/CodexZugriff.XXXXXXXX)
a="$out/Codex Zugriff.app"
mkdir -p "$a/Contents/MacOS"
cat > "$a/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.codexzugriff.menu</string>
<key>CFBundleName</key><string>Codex Zugriff</string>
<key>CFBundleExecutable</key><string>CodexZugriff</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.9</string>
<key>CFBundleVersion</key><string>10</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc -module-cache-path "$out/cache" -O main.swift Status.swift Approval.swift Audit.swift -o "$a/Contents/MacOS/CodexZugriff"
codesign -s - "$a"
codesign --verify --strict "$a"
"$a/Contents/MacOS/CodexZugriff" --self-test
"$a/Contents/MacOS/CodexZugriff" --check-menu
echo "$a"
