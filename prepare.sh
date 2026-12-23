set -eu
cd "$(dirname "$0")"
if [ ! -f web/foliate-js/view.js ]; then
    temp=$(mktemp -d)
    trap 'rm -rf "$temp"' EXIT
    curl -fsSL https://codeload.github.com/johnfactotum/foliate-js/tar.gz/HEAD -o "$temp/library.tar.gz"
    mkdir "$temp/library"
    tar -xzf "$temp/library.tar.gz" --strip-components=1 -C "$temp/library"
    test -f "$temp/library/view.js"
    ditto "$temp/library" web/foliate-js
fi
