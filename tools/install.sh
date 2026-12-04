#!/bin/bash
# Installs Flight Sim on an Arch / Omarchy system: checks for Godot and git, and adds
# "Flight Sim" to the app launcher. Run it from inside the checkout:
#   git clone https://github.com/mp3928482/flight-sim.git ~/flight-sim
#   ~/flight-sim/tools/install.sh
# The game checks GitHub for a newer version each time it starts, and updates itself
# from the start menu.
set -e
dir="$(cd "$(dirname "$0")/.." && pwd)"

for cmd in godot git; do
	if ! command -v "$cmd" >/dev/null; then
		echo "Installing $cmd…"
		sudo pacman -S --needed --noconfirm "$cmd"
	fi
done
need="$(sed -n 's/.*config\/features=PackedStringArray("\([0-9.]*\)".*/\1/p' "$dir/project.godot")"
have="$(godot --version 2>/dev/null | cut -d. -f1-2)"
if [ -n "$need" ] && [ "$(printf '%s\n%s\n' "$need" "$have" | sort -V | head -1)" != "$need" ]; then
	echo "Warning: this game needs Godot $need or newer, and you have $have (sudo pacman -Syu godot)."
fi

apps="$HOME/.local/share/applications"
mkdir -p "$apps"
cat > "$apps/flight-sim.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Flight Sim
Comment=Flight sim over the Swiss Alps and the Virgin Islands (Godot)
Exec=godot --path $dir
Path=$dir
Icon=$dir/icon.svg
Terminal=false
Categories=Game;Simulation;
Keywords=flight;plane;aircraft;simulator;
DESKTOP
update-desktop-database "$apps" 2>/dev/null || true
echo "Installed: look for \"Flight Sim\" in the app launcher (Super+Space on Omarchy)."
