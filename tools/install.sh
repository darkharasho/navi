#!/usr/bin/env bash
# Runs the tests, then puts Navi and Navi_Maps into the game's AddOns folder, replacing any older copy, and moves
# the NaviSpike test addon to the trash. NAVI_ADDONS names another AddOns folder.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
addons=${NAVI_ADDONS:-"/var/mnt/data/Games/World of Warcraft/_forever_/Interface/AddOns"}
folders=(Navi Navi_Maps)

[[ -d $addons ]] || { echo "No AddOns folder at $addons" >&2; exit 1; }
nice -n 19 "$root/tests/run.sh" || { echo "Tests failed: nothing installed." >&2; exit 1; }

# Both are copied before either is swapped in, so a copy that fails leaves the old addon whole.
cleanup() {
	for name in "${folders[@]}"; do rm -rf "$addons/.$name.new"; done
}
trap cleanup EXIT
cleanup
for name in "${folders[@]}"; do
	cp -R "$root/$name" "$addons/.$name.new"
done
for name in "${folders[@]}"; do
	rm -rf "$addons/.$name.old"
	if [[ -e $addons/$name || -L $addons/$name ]]; then mv "$addons/$name" "$addons/.$name.old"; fi
	mv "$addons/.$name.new" "$addons/$name"
	rm -rf "$addons/.$name.old"
done

if [[ -e $addons/NaviSpike || -L $addons/NaviSpike ]]; then gio trash "$addons/NaviSpike"; fi
echo "Installed ${folders[*]} to $addons"
