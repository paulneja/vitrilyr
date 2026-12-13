#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if xcode-select -p | grep -q CommandLineTools; then
    frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
    libraries=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
    exec swift test -Xswiftc -F -Xswiftc "$frameworks" \
        -Xlinker -F -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$libraries" "$@"
fi
exec swift test "$@"
