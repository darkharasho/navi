#!/usr/bin/env bash
# Runs every spec, at most 4 side by side; exits non-zero if any fails. Each file's output is printed whole.
cd "$(dirname "$0")/.." || exit 1
out=$(mktemp -d) || exit 1
trap 'rm -rf "$out"' EXIT

# these assert wall-clock time, so they run alone, after the others
alone=(tests/engine_spec.lua tests/floors_spec.lua tests/line_spec.lua tests/planning_spec.lua tests/quests_spec.lua)

run() {
	echo "== $1"
	nice -n 19 luajit "$1" 2>&1 || : >"$out/failed"
}

together=()
for spec in tests/*_spec.lua; do
	[[ " ${alone[*]} " == *" $spec "* ]] && continue
	together+=("$spec")
	while (($(jobs -rp | wc -l) >= 4)); do wait -n; done
	run "$spec" >"$out/$(basename "$spec").log" &
done
wait
for spec in "${together[@]}"; do cat "$out/$(basename "$spec").log"; done
for spec in "${alone[@]}"; do run "$spec"; done
[[ ! -e $out/failed ]]
