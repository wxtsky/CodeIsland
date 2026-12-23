#!/bin/bash
# Builds the two VSIX files into build/.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
build="$here/build"
rm -rf "$build"
mkdir -p "$build"
cp -R "$here/local" "$here/remote" "$build/"

# The remote hook as CodeIsland ships it, plus the one change the relay needs.
"$here/patch-hook.py" "$here/../../Sources/CodeIsland/Resources/codeisland-remote-hook.py" \
    "$build/remote/codeisland-remote-hook.py"

for half in remote local; do   # local carries remote
    if [ "$half" = local ]; then
        cp "$build/codeisland-spike-remote.vsix" "$build/local/remote.vsix"
        node -p "require('$here/remote/package.json').version" > "$build/local/remote-version"
        printf '!remote.vsix\n' > "$build/local/.vscodeignore"
    fi
    (cd "$build/$half" && npx --yes @vscode/vsce package --no-dependencies --skip-license \
        --allow-missing-repository -o "$build/codeisland-spike-$half.vsix")
    rm -rf "${build:?}/$half"
done
ls -l "$build"
