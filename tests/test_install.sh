#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 Ding Zheng Yuan
# Only install into a disposable plugin directory.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME="$root/fake home" XDG_CONFIG_HOME="$root/config dir"
dest="$XDG_CONFIG_HOME/xournalpp/plugins/LineSpacing"

mkdir -p "$dest"
printf 'keep me' > "$dest/notes.txt"
for option in --copy --uninstall ""; do
  if scripts/install.sh "$option" >/dev/null 2>&1; then
    echo "Replaced an unrelated directory" >&2
    exit 1
  fi
  grep -qx 'keep me' "$dest/notes.txt"
done
mv "$dest" "$root/original"

scripts/install.sh --copy >/dev/null
diff -r LineSpacing "$dest"
touch "$dest/ui/.local-notes"
if scripts/install.sh --uninstall >/dev/null 2>&1; then exit 1; fi
test -f "$dest/ui/.local-notes"
mv "$dest/ui/.local-notes" "$root/"
scripts/install.sh >/dev/null
test -L "$dest"
scripts/install.sh --uninstall >/dev/null
test ! -L "$dest"
test -f LineSpacing/main.lua
echo "Installer checks passed"
