#!/usr/bin/env bash
# Runs the engine's own specs from a checkout of the pinned commit, with ForeverCore beside it.
cd "$(dirname "$0")/.." || exit 1
pin=7f1ae769716c79d08562c2b92cdee5d31dec1212
core=v1.18.13
upstreams=$HOME/dev/navi-upstream
source=${NAVI_SPF_SOURCE:-$upstreams/shortest-path-forever}

if [ -z "$NAVI_SPF_SOURCE" ] && [ ! -e "$upstreams" ]; then
	echo "skipped: no checkout of the original engine at $source (set NAVI_SPF_SOURCE)"
	exit 0
fi

[ "$(git -C "$source" rev-parse HEAD)" = "$pin" ] || { echo "$source is not at $pin" >&2; exit 1; }
[ "$(git -C "$source/../forever-core" describe --tags 2>/dev/null)" = "$core" ] ||
	{ echo "$source/../forever-core is not at $core" >&2; exit 1; }

cd "$source" || exit 1
failed=0
for spec in route_truth hazards planner floor taxi_known_client; do
	echo "== ${spec}_spec"
	nice -n 19 luajit "tests/${spec}_spec.lua" || failed=1
done
exit "$failed"
