#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=$1
base=c83f8f726ace2cba9458c62a5d70bcb34d8ce208
mkdir -p .build-bin/settings
out="$PWD/.build-bin/settings"
scratch=$(mktemp -d "$out/compile.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

flags=(-swift-version 5)
include=$(cd "$(dirname "$(xcrun -f swiftc)")/../include/swift" && pwd)
if [[ -f "$include/module.modulemap" && -f "$include/bridging.modulemap" ]]; then
    : > "$scratch/empty.modulemap"
    cat > "$scratch/overlay.yaml" <<EOF
{"version":0,"case-sensitive":false,"roots":[{"type":"file","name":"$include/module.modulemap","external-contents":"$scratch/empty.modulemap"}]}
EOF
    flags+=(-vfsoverlay "$scratch/overlay.yaml")
fi
sources=()
while IFS= read -r -d '' source; do
    sources+=("$source")
done < <(find Sources/FlowerHUD -name '*.swift' ! -name main.swift -print0)
product=("${sources[@]}" Sources/FlowerHUD/main.swift)

typecheck() {
    for arch in arm64 x86_64; do
        echo "Typechecking Flower for $arch, macOS 13, Swift 5"
        xcrun swiftc "${flags[@]}" -target "$arch-apple-macosx13.0" -typecheck "${product[@]}"
    done
}

whitespace() {
    git diff --check HEAD
    while IFS= read -r -d '' path; do
        git -c color.ui=false diff --no-index --check /dev/null "$path" || {
            result=$?
            [[ $result == 1 ]] || exit "$result"
        }
        awk '/[[:blank:]]$/ {exit 2} END {if (NR && !length($0)) exit 2}' "$path"
        echo "Whitespace OK $path"
    done < <(git ls-files --others --exclude-standard -z -- Sources/FlowerHUD/Settings Tests)
    echo 'Tracked whitespace OK'
}

case "$mode" in
    typecheck) typecheck; exit ;;
    whitespace) whitespace; exit ;;
    items|compatibility|persistence|rollback|catalog|lifetime|selection|controls|ui|full) ;;
    *) exit 2 ;;
esac

# The fixture uses the product presenter, never the live launch/permission paths.
if grep -En 'PetalLauncher[.]|DockReader[.]read|PresetStore[.]shared|AppDelegate[(]|ScreenRecording[.]|Accessibility[.]|LoginItem[.]|NSWorkspace[.]shared[.]open' \
    Tests/FlowerSettings.swift Sources/FlowerHUD/Settings/{AppCatalog,AppPicker,CommandEditor,SettingsPresenter,TriggerRecorder}.swift \
    Sources/FlowerHUD/Permissions/{AccessibilityPrompt,Onboarding}.swift; then
    echo 'Unexpected live entry point in fixture or presentation code' >&2
    exit 1
fi

# Namespace the old types; never construct the old singleton or touch its file.
git show "$base:Sources/FlowerHUD/Apps/PresetStore.swift" |
    sed -e 's/PresetStore/BaselineStore/g' -e 's/SourceMode/BaselineSource/g' > "$scratch/Baseline.swift"
cat >> "$scratch/Baseline.swift" <<'SWIFT'

extension BaselineStore {
    static func decode(_ bytes: Data) throws -> (String, [PetalItem], Trigger, String) {
        let value = try JSONDecoder().decode(Config.self, from: bytes)
        return (value.sourceMode.rawValue, value.customItems, value.trigger, value.themeID)
    }

    static func resave(_ bytes: Data, theme: String) throws -> Data {
        var value = try JSONDecoder().decode(Config.self, from: bytes)
        value.themeID = theme
        return try JSONEncoder().encode(value)
    }
}
SWIFT

# A test-only bundle identity lets macOS target the fixture for native input.
bundle="$out/FlowerSettings.app/Contents"
host="$out/FlowerSettings"
key=$( { xcrun swiftc -version; xcrun --show-sdk-path; shasum -a 256 "$0" "${sources[@]}" Tests/FlowerSettings.swift; cat "$scratch/Baseline.swift"; } | shasum -a 256 | cut -d' ' -f1)
echo "Fixture host arm64, inputs $key, legacy decoder $base"
if [[ ! -x "$host" || ! -f "$out/key" || $(cat "$out/key") != "$key" ]]; then
    xcrun swiftc "${flags[@]}" -target arm64-apple-macosx13.0 -D FLOWER_SETTINGS_TEST \
        -whole-module-optimization -num-threads 4 "${sources[@]}" Tests/FlowerSettings.swift \
        "$scratch/Baseline.swift" -o "$scratch/FlowerSettings"
    mkdir -p "$bundle/MacOS"
    cat > "$scratch/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FlowerSettings</string>
<key>CFBundleIdentifier</key><string>test.flower.settings-fixture</string>
<key>CFBundleName</key><string>FlowerSettings</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
    mv "$scratch/Info.plist" "$bundle/Info.plist"
    mv "$scratch/FlowerSettings" "$bundle/MacOS/FlowerSettings"
    printf '#!/bin/bash\nexec "%s" "$@"\n' "$bundle/MacOS/FlowerSettings" > "$scratch/launcher"
    chmod +x "$scratch/launcher"
    mv -f "$scratch/launcher" "$host"
    echo "$key" > "$out/key"
fi
if [[ "$mode" == full ]]; then
    bash -n Tests/check-settings.sh
    for group in items compatibility persistence catalog lifetime selection controls ui rollback; do
        "$host" "$group"
    done
    typecheck
    whitespace
    for arch in arm64 x86_64; do
        xcrun swiftc "${flags[@]}" -target "$arch-apple-macosx13.0" -O "${product[@]}" -o "$scratch/Flower-$arch"
        xcrun lipo -archs "$scratch/Flower-$arch"
        xcrun lipo "$scratch/Flower-$arch" -verify_arch "$arch"
    done
    bash Tests/check-motion.sh full
else
    "$host" "$mode"
fi
