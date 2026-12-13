#!/bin/sh
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
repo=$(cd "$here/.." && pwd)
version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' "$repo/Cargo.toml" | head -n1)
build=$(git -C "$repo" rev-list --count HEAD 2>/dev/null || echo 1)
dist="$repo/dist"
app="$dist/Vitrilyr.app"
zip=0
for argument in "$@"; do
    case "$argument" in
        --zip) zip=1 ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

cd "$here"
arch_flags=""
if [ "${UNIVERSAL:-0}" = 1 ]; then
    arch_flags="--arch arm64 --arch x86_64"
fi
swift build -c release $arch_flags
bin=$(swift build -c release $arch_flags --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Vitrilyr" "$app/Contents/MacOS/Vitrilyr"
sed -e "s/@VERSION@/$version/" -e "s/@BUILD@/$build/" Resources/Info.plist > "$app/Contents/Info.plist"
cp "$repo/data/translations.json" Resources/translations-macos.json "$app/Contents/Resources/"
cp scripts/vitrilyr "$app/Contents/Resources/vitrilyr"

iconset=$(mktemp -d)/AppIcon.iconset
swift scripts/make-icon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$iconset")"

xattr -cr "$app"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    runtime="--options runtime --timestamp"
else
    runtime="--timestamp=none"
fi
codesign --force $runtime --entitlements Resources/Vitrilyr.entitlements \
    --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"

if [ "$zip" = 1 ]; then
    archive="$dist/Vitrilyr-$version-macos.zip"
    rm -f "$archive"
    ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$archive"
    (cd "$dist" && shasum -a 256 "$(basename "$archive")" > "$(basename "$archive").sha256")
    echo "$archive"
fi
echo "$app"
