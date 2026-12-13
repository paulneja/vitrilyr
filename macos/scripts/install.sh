#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
target="$HOME/Applications"
for argument in "$@"; do
    case "$argument" in
        --system) target=/Applications ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

"$here/build-app.sh" >/dev/null
app="$here/../../dist/Vitrilyr.app"
osascript -e 'tell application id "io.github.paulneja.Vitrilyr" to quit' >/dev/null 2>&1 || true
mkdir -p "$target"
rm -rf "$target/Vitrilyr.app"
ditto "$app" "$target/Vitrilyr.app"
mkdir -p "$HOME/.local/bin"
ln -sf "$target/Vitrilyr.app/Contents/Resources/vitrilyr" "$HOME/.local/bin/vitrilyr"
open "$target/Vitrilyr.app"
echo "Installed $target/Vitrilyr.app"
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) echo "Add ~/.local/bin to PATH to use the vitrilyr command." ;;
esac
