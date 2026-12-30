#!/usr/bin/env bash
# Runs every spec, at most 8 side by side, or NAVI_JOBS; exits non-zero if any fails. Each file's output is printed whole.
cd "$(dirname "$0")/.." || exit 1
out=$(mktemp -d) || exit 1
jobs=${NAVI_JOBS:-8}
trap 'rm -rf "$out"' EXIT

# these assert wall-clock time, so they run after the others
long=tests/floors_spec.lua
alone=(tests/engine_spec.lua tests/line_spec.lua tests/planning_spec.lua tests/quests_spec.lua)

run() {
	local began=$SECONDS
	echo "== $1"
	nice -n 19 luajit "$1" 2>&1 || : >"$out/failed"
	echo "-- $1 took $((SECONDS - began)) s"
}

# the slowest first, so that none is left to finish on its own; then every other
first=(tests/{ledges,glide_ledges,records,travel,terrain,landing,faults,corpse,play,deathwalk,steady,glide}_spec.lua)
together=()
for spec in "${first[@]}" tests/*_spec.lua; do
	[[ " $long ${alone[*]} ${together[*]} " == *" $spec "* ]] && continue
	together+=("$spec")
	while (($(jobs -rp | wc -l) >= jobs)); do wait -n; done
	run "$spec" >"$out/$(basename "$spec").log" &
done
wait
for spec in "${together[@]}"; do cat "$out/$(basename "$spec").log"; done
# the longest beside the rest: two at a time, on cores of their own
run "$long" >"$out/long.log" &
((jobs > 1)) || wait
for spec in "${alone[@]}"; do run "$spec"; done
wait
cat "$out/long.log"
[[ ! -e $out/failed ]]
