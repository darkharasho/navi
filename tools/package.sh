#!/usr/bin/env bash
# Makes dist/Navi-<version>.zip of the last commit, to unzip into the game's AddOns folder: both addons with the licence,
# the notices and a note for whoever tries it. Give a version to put it in the addons' own files in the zip as well.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
[[ -z $(git status --porcelain -- Navi Navi_Maps LICENSE NOTICE.md tools/TESTERS.txt) ]] ||
	{ echo "There are changes not committed: nothing packaged." >&2; exit 1; }
version=${1:-$(sed -n 's/^## Version: *//p' Navi/Navi.toc | tr -d '\r')}
[[ $version =~ ^[0-9A-Za-z.-]+$ ]] || { echo "Not a version: $version" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git archive HEAD Navi Navi_Maps LICENSE NOTICE.md tools/TESTERS.txt | tar x -C "$work"
mv "$work/LICENSE" "$work/Navi/LICENSE.txt"
mv "$work/NOTICE.md" "$work/Navi/NOTICE.md"
mv "$work/tools/TESTERS.txt" "$work/Navi/READ ME FIRST.txt"
rmdir "$work/tools"
sed -i "s/^## Version: .*/## Version: $version/" "$work/Navi/Navi.toc" "$work/Navi_Maps/Navi_Maps.toc"

# every file the addons load is there, and nothing in them says whose computer they were made on
for toc in "$work"/Navi/Navi.toc "$work"/Navi_Maps/Navi_Maps.toc; do
	while IFS= read -r file; do
		[[ -e $(dirname "$toc")/${file//\\//} ]] || { echo "Missing: $file" >&2; exit 1; }
	done < <(grep -v '^#' "$toc" | tr -d '\r' | grep -v '^ *$')
done
if grep -rlE "/home/|$(id -un)" "$work"; then echo "These name this computer: nothing packaged." >&2; exit 1; fi

mkdir -p dist
rm -f "dist/Navi-$version.zip"
(cd "$work" && zip -qr9 "$root/dist/Navi-$version.zip" Navi Navi_Maps)
echo "dist/Navi-$version.zip  $(du -h "dist/Navi-$version.zip" | cut -f1)"
