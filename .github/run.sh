#!/bin/bash
set -uo pipefail

log=$(mktemp)
"$@" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
if [ "$status" != 0 ]; then
	lines=$(grep -vE 'leak|^\[INFO|^\[WARN|^\[DEBUG' "$log")
	for part in "$(grep -E -A25 '\[ERROR\]|\[FATAL\]|^FAILED|Error:|error:|signal|not found' <<<"$lines" | head -c 3500)" "$(tail -c 3500 <<<"$lines")"; do
		part=${part//'%'/'%25'}
		part=${part//$'\r'/'%0D'}
		part=${part//$'\n'/'%0A'}
		echo "::error title=$*::$part"
	done
fi
exit "$status"
