#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$REPO_ROOT/Sources/PhasmApp/Resources/Grammars"
BASE_URL="https://raw.githubusercontent.com/shikijs/textmate-grammars-themes/main/packages/tm-grammars/grammars"

GRAMMARS=(
    c
    cpp
    csharp
    css
    diff
    docker
    dotenv
    elixir
    go
    graphql
    groovy
    hcl
    html
    ini
    java
    javascript
    json
    jsonc
    jsx
    kotlin
    lua
    make
    markdown
    nginx
    nix
    objective-c
    objective-cpp
    perl
    php
    prisma
    proto
    python
    ruby
    rust
    scala
    shellscript
    sql
    swift
    terraform
    toml
    tsx
    typescript
    xml
    yaml
    zig
)

mkdir -p "$OUT_DIR"

for name in "${GRAMMARS[@]}"; do
    echo "Fetching ${name}.tmLanguage.json..."
    curl -fsSL "${BASE_URL}/${name}.json" -o "${OUT_DIR}/${name}.tmLanguage.json"
done

echo "Updated ${#GRAMMARS[@]} grammars in ${OUT_DIR}."
