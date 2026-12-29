#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 Ding Zheng Yuan
# Install the LineSpacing plugin for the current user.
#   scripts/install.sh            symlink (development: edits take effect on restart)
#   scripts/install.sh --copy     copy files instead
#   scripts/install.sh --uninstall
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
src="$here/LineSpacing"

flatpak_dir="$HOME/.var/app/com.github.xournalpp.xournalpp/config/xournalpp/plugins"
native_dir="${XDG_CONFIG_HOME:-$HOME/.config}/xournalpp/plugins"
if command -v xournalpp >/dev/null 2>&1 || [[ ! -d "$(dirname "$flatpak_dir")" ]]; then
  dest_dir="$native_dir"
else
  dest_dir="$flatpak_dir"
fi
dest="$dest_dir/LineSpacing"

safe_destination() (
  # A link can be unlinked without touching its target. For a copy, check
  # the plugin marker and reject extra files, including hidden ones.
  [[ -L "$dest" || ! -e "$dest" ]] && return 0
  [[ -d "$dest" && -r "$dest" && -x "$dest" && ! "$dest" -ef "$src" ]] || return 1
  shopt -s dotglob nullglob
  local item rel
  local entries=("$dest"/*)
  [[ ${#entries[@]} == 0 ]] && return 0
  [[ ! -L "$dest/ui" ]] || return 1
  for item in "${entries[@]}" "$dest"/ui/*; do
    rel=${item#"$dest"/}
    [[ ! -L "$item" ]] || return 1
    if [[ "$rel" == ui ]]; then
      [[ -d "$item" && -r "$item" && -x "$item" ]] || return 1
    else
      [[ -f "$item" && -f "$src/$rel" ]] || return 1
    fi
  done
  grep -q '^mainfile=main\.lua[[:space:]]*$' "$dest/plugin.ini" && grep -q lineSpacing "$dest/main.lua"
)

if ! safe_destination; then
  echo "Refusing to remove $dest. Check for unrelated files or move it aside first." >&2
  exit 1
fi

case "${1:-}" in
  --uninstall)
    rm -rf "$dest"
    echo "Removed $dest (presets in plugin-settings/LineSpacing are kept)"
    exit 0 ;;
  --copy|"") ;;
  *) echo "usage: $0 [--copy|--uninstall]" >&2; exit 2 ;;
esac

mkdir -p "$dest_dir"
stage=$(mktemp -d "$dest_dir/.LineSpacing.XXXXXXXX")
cleanup() {
  if [[ -e "$stage/old" || -L "$stage/old" ]]; then
    if [[ -e "$dest" || -L "$dest" ]] || ! mv "$stage/old" "$dest"; then
      echo "Previous plugin kept at $stage/old" >&2
      return
    fi
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
if [[ ${1:-} == --copy ]]; then
  cp -R "$src" "$stage/new"
else
  ln -s "$src" "$stage/new"
fi
if [[ -e "$dest" || -L "$dest" ]]; then mv "$dest" "$stage/old"; fi
mv "$stage/new" "$dest"
rm -rf "$stage/old"
echo "Installed to $dest"

if [[ "$dest_dir" == "$native_dir" ]] && ! lua -e 'require("lgi")' >/dev/null 2>&1; then
  echo "Note: lua-lgi not found; the plugin will use its simpler fallback dialog."
  echo "      For the full settings window: sudo dnf install lua-lgi   (Debian/Ubuntu: sudo apt install lua-lgi)"
fi
echo "Restart Xournal++ and look in the Plugin menu for \"Line spacing: Configure…\" (Ctrl+Alt+S)."
