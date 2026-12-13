#!/usr/bin/env bash
set -euo pipefail

CODE_DIR="${CODE_DIR:-$HOME/code}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

mkdir -p "$CODE_DIR" "$BIN_DIR"

for repo in cast dast feral; do
    if [[ ! -d "$CODE_DIR/$repo/.git" ]]; then
        git clone "https://github.com/meleneth/$repo.git" \
            "$CODE_DIR/$repo"
    fi
done

cd "$CODE_DIR/cast"
bundle install

cd "$CODE_DIR/dast"
bundle install

cd "$CODE_DIR/feral"

bundle config set --local local.cmake-ast "$CODE_DIR/cast"
bundle config set --local local.dast "$CODE_DIR/dast"
bundle config set --local disable_local_branch_check true
bundle config set --local disable_local_revision_check true

bundle config set --local bin "$BIN_DIR"
bundle install
bundle binstubs feral --force

for executable in feral feral_bare; do
    test -x "$BIN_DIR/$executable"
done

if command -v rbenv >/dev/null 2>&1; then
    rbenv rehash
fi

printf '\nInstalled development executables:\n'
printf '  %s/feral\n' "$BIN_DIR"
printf '  %s/feral_bare\n' "$BIN_DIR"

if [[ "$(command -v feral || true)" != "$BIN_DIR/feral" ]]; then
    printf '\nPrepend %s to your PATH after rbenv initialization.\n' "$BIN_DIR"
    printf '  export PATH="%s:$PATH"\n' "$BIN_DIR"
fi
