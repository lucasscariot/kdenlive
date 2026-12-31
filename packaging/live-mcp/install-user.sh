#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Kdenlive contributors
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ! -x "$1/bin/kdenlive" || ! -d "$1/share/kdenlive" ]]; then
  echo "Usage: $0 <installed-CMake-prefix> [matching-Qt-library-directory]" >&2
  exit 2
fi

source_tree=$(realpath -- "$1")
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
live_prefix="$HOME/.local/opt/kdenlive-live"
desktop_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
desktop_file="$desktop_dir/org.kde.kdenlive.live.desktop"
command_path="$HOME/.local/bin/kdenlive-live"

# Desktop-entry quoting needs additional escaping for these unusual home paths.
case "$HOME" in
  *[\$\`\"\\%]*|*$'\n'*|*$'\r'*) echo 'Unsupported characters in HOME' >&2; exit 2 ;;
esac
if [[ "$source_tree" == "$live_prefix" || "$source_tree" == "$live_prefix/"* ]]; then
  echo 'The source installation must be outside the destination' >&2
  exit 2
fi
if [[ -e "$command_path" && ! -L "$command_path" ]]; then
  echo "Refusing to replace an existing command: $command_path" >&2
  exit 1
fi

# Check the complete candidate before changing the installed editor. Preserve
# existing files, including bundled modules when no replacement is supplied.
staging_root=$(mktemp -d "${TMPDIR:-/tmp}/kdenlive-live-install.XXXXXX")
trap 'rm -rf -- "$staging_root"' EXIT
staged_tree="$staging_root/install"
mkdir -p "$staged_tree"
if [[ -d "$live_prefix" ]]; then
  cp -a "$live_prefix/." "$staged_tree/"
fi
cp -a --remove-destination "$source_tree/." "$staged_tree/"
if [[ $# == 2 ]]; then
  # Bundle only the optional modules, using the same Qt version as the system.
  mkdir -p "$staged_tree/lib"
  for module in HttpServer WebSockets; do
    library="$2/libQt6$module.so.6"
    [[ -f "$library" ]] || { echo "Missing Qt module: $library" >&2; exit 1; }
    cp -L --remove-destination "$library" "$staged_tree/lib/libQt6$module.so.6"
  done
fi
# Finding every library does not prove compatibility: Qt modules also use
# version-specific private symbols. Resolve all symbols in a headless launch.
if ! version_output=$(LD_LIBRARY_PATH="$staged_tree/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    LD_BIND_NOW=1 QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORMTHEME= QT_STYLE_OVERRIDE=Fusion \
    XDG_CONFIG_HOME="$staging_root/config" XDG_DATA_HOME="$staging_root/data" XDG_CACHE_HOME="$staging_root/cache" \
    "$staged_tree/bin/kdenlive" --version 2>&1); then
  echo 'Editor failed its runtime dependency check; installation unchanged.' >&2
  printf '%s\n' "$version_output" >&2
  echo 'Supply Qt HttpServer and WebSockets libraries matching the current system Qt version.' >&2
  exit 1
fi
install -m 755 "$script_dir/kdenlive-live" "$staged_tree/bin/kdenlive-live"
install -m 755 "$script_dir/kdenlive-mcp-stdio.py" "$staged_tree/bin/kdenlive-mcp-stdio"
mkdir -p "$live_prefix" "$HOME/.local/bin" "$desktop_dir"
# Replacing directory entries also allows updating an executable that is running.
cp -a --remove-destination "$staged_tree/." "$live_prefix/"
ln -sfn "$live_prefix/bin/kdenlive-live" "$command_path"
cat > "$desktop_file" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Kdenlive PRO
GenericName=Video Editor
Comment=Kdenlive PRO: Kdenlive with a modern interface and live MCP editing
Exec="$command_path" %F
Icon=$live_prefix/share/icons/hicolor/256x256/apps/kdenlive.png
Terminal=false
StartupNotify=true
StartupWMClass=org.kde.kdenlive.live
Categories=Qt;KDE;AudioVideo;AudioVideoEditing;
MimeType=application/x-kdenlive;
Keywords=video;editing;MCP;
DESKTOP
if command -v desktop-file-validate >/dev/null; then
  desktop-file-validate "$desktop_file"
fi
if command -v update-desktop-database >/dev/null; then
  update-desktop-database "$desktop_dir"
fi
printf 'Installed %s\nLauncher: %s\nMCP stdio shim: %s/bin/kdenlive-mcp-stdio\n' "$live_prefix" "$desktop_file" "$live_prefix"
