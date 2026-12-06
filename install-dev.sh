#!/usr/bin/env bash
set -euo pipefail

CODE_DIR="${CODE_DIR:-$HOME/code}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

mkdir -p "$CODE_DIR" "$BIN_DIR"

for repo in cast feral; do
    if [[ ! -d "$CODE_DIR/$repo/.git" ]]; then
        git clone "https://github.com/meleneth/$repo.git" \
            "$CODE_DIR/$repo"
    fi
done

cd "$CODE_DIR/cast"
bundle install

cd "$CODE_DIR/feral"

bundle config set --local local.cmake-ast "$CODE_DIR/cast"
bundle config set --local disable_local_branch_check true
bundle config set --local disable_local_revision_check true

bundle install
bundle binstubs feral --path "$BIN_DIR" --force

printf '\nInstalled development executables:\n'
printf '  %s/feral\n' "$BIN_DIR"
printf '  %s/feral_bare\n' "$BIN_DIR"

if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    printf '\nAdd %s to your PATH.\n' "$BIN_DIR"
fi#!/usr/bin/env bash
set -euo pipefail

CODE_DIR="${CODE_DIR:-$HOME/code}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

mkdir -p "$CODE_DIR" "$BIN_DIR"

for repo in cast feral; do
    if [[ ! -d "$CODE_DIR/$repo/.git" ]]; then
        git clone "https://github.com/meleneth/$repo.git" \
            "$CODE_DIR/$repo"
    fi
done

cd "$CODE_DIR/cast"
bundle install

cd "$CODE_DIR/feral"

bundle config set --local local.cmake-ast "$CODE_DIR/cast"
bundle config set --local disable_local_branch_check true
bundle config set --local disable_local_revision_check true

bundle install
bundle binstubs feral --path "$BIN_DIR" --force

printf '\nInstalled development executables:\n'
printf '  %s/feral\n' "$BIN_DIR"
printf '  %s/feral_bare\n' "$BIN_DIR"

if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    printf '\nAdd %s to your PATH.\n' "$BIN_DIR"
fi
