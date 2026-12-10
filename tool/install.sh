#!/usr/bin/env bash
# Builds Brainstorm (release) and installs it for the current user:
#   ~/.local/share/brainstorm/app/        the app bundle
#   ~/.local/share/brainstorm/bin/        brainstorm_mcp (used by the agent)
#   ~/.local/bin/brainstorm               launcher (brainstorm [project-folder]; $BRAINSTORM_BIN_DIR overrides)
#   ~/.local/share/applications/brainstorm.desktop
#                                         menu entry (WSLg adds it to the Windows Start menu)
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
app_dir="$data/brainstorm/app"
bin_dir="$data/brainstorm/bin"
launcher_dir="${BRAINSTORM_BIN_DIR:-$HOME/.local/bin}"

echo "Building the app (release)…"
(cd "$repo" && flutter build linux --release)

echo "Building the MCP server…"
mkdir -p "$bin_dir"
(cd "$repo/packages/brainstorm_core" && dart pub get >/dev/null && dart compile exe bin/brainstorm_mcp.dart -o "$bin_dir/brainstorm_mcp")

echo "Installing to $app_dir…"
rm -rf "$app_dir"
mkdir -p "$app_dir"
cp -r "$repo/build/linux/x64/release/bundle/." "$app_dir/"

mkdir -p "$launcher_dir"
cat > "$launcher_dir/brainstorm" <<LAUNCH
#!/usr/bin/env bash
export BRAINSTORM_MCP="$bin_dir/brainstorm_mcp"
exec "$app_dir/brainstorm" "\$@"
LAUNCH
chmod +x "$launcher_dir/brainstorm"

mkdir -p "$data/applications"
cat > "$data/applications/brainstorm.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Brainstorm
Comment=Branch ideas, park questions, link everything, think it through with Claude
Exec=$launcher_dir/brainstorm %f
Icon=$app_dir/data/flutter_assets/assets/icon.png
Terminal=false
Categories=Office;
DESKTOP

echo "Done. Run: brainstorm [project-folder]  (or pick Brainstorm from the app menu)"
