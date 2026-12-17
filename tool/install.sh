#!/usr/bin/env bash
# Builds Stormcenter (release) and installs it for the current user:
#   ~/.local/share/stormcenter/app/        the app bundle
#   ~/.local/share/stormcenter/bin/        stormcenter_mcp (the MCP server for Claude Code)
#   ~/.local/bin/stormcenter               launcher (stormcenter [project-folder]; $STORMCENTER_BIN_DIR overrides)
#   ~/.local/share/applications/stormcenter.desktop
#                                         menu entry (WSLg adds it to the Windows Start menu)
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
app_dir="$data/stormcenter/app"
bin_dir="$data/stormcenter/bin"
launcher_dir="${STORMCENTER_BIN_DIR:-$HOME/.local/bin}"

echo "Building the app (release)…"
(cd "$repo" && flutter build linux --release)

echo "Building the MCP server…"
mkdir -p "$bin_dir"
(cd "$repo/packages/stormcenter_core" && dart pub get >/dev/null && dart compile exe bin/stormcenter_mcp.dart -o "$bin_dir/stormcenter_mcp")

echo "Installing to $app_dir…"
rm -rf "$app_dir"
mkdir -p "$app_dir"
cp -r "$repo/build/linux/x64/release/bundle/." "$app_dir/"

mkdir -p "$launcher_dir"
cat > "$launcher_dir/stormcenter" <<LAUNCH
#!/usr/bin/env bash
exec "$app_dir/stormcenter" "\$@"
LAUNCH
chmod +x "$launcher_dir/stormcenter"

mkdir -p "$data/applications"
cat > "$data/applications/stormcenter.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Stormcenter
Comment=Branch ideas, park questions, link everything, think it through with Claude
Exec=$launcher_dir/stormcenter %f
Icon=$app_dir/data/flutter_assets/assets/icon.png
Terminal=false
Categories=Office;
DESKTOP

echo "Done. Run: stormcenter [project-folder]  (or pick Stormcenter from the app menu)"
echo "MCP server for Claude Code: $bin_dir/stormcenter_mcp"
