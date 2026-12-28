#!/usr/bin/env bash
# Runs every spec; exits non-zero if any fails.
cd "$(dirname "$0")/.." || exit 1
failed=0
for spec in tests/*_spec.lua; do
	echo "== $spec"
	luajit "$spec" || failed=1
done
exit "$failed"
