#!/bin/sh
set -eu

editors=$(cd "$(dirname "$0")/.." && pwd)
binary=$1
command -v nvim >/dev/null || {
	echo "SKIPPED: Neovim is not installed, so its test runner was not tested"
	exit 0
}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ravenls-runner.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' INT TERM
export TMPDIR="$scratch"
export RAVENLS_LIMIT_SECONDS=20
failures=0

expect_failure() {
	name=$1
	words=$2
	"$scratch/broken/tests/run.sh" nvim "${3:-$binary}" "${4:-canned}" >"$scratch/log" 2>&1 &
	run=$!
	tenths=0
	while kill -0 "$run" 2>/dev/null && [ "$tenths" -lt 400 ]; do
		sleep 0.1
		tenths=$((tenths + 1))
	done
	if kill -0 "$run" 2>/dev/null; then
		pkill -9 -f "$scratch/broken/tests/user_init.lua" || true
		problem="it hangs"
	elif wait "$run"; then
		problem="it passes"
	elif ! grep -q "$words" "$scratch/log"; then
		problem="it does not say \"$words\""
	else
		echo "ok       fails for $name"
		return
	fi
	echo "FAILED   fails for $name: $problem"
	tail -n 5 "$scratch/log"
	failures=$((failures + 1))
}

break_a_copy() {
	rm -rf "$scratch/broken"
	mkdir "$scratch/broken"
	cp -R "$editors/nvim" "$editors/tests" "$scratch/broken"
}

break_a_copy
expect_failure "a server that does not exist" "there is no server at \"$scratch/nowhere canned\"" "$scratch/nowhere canned"
expect_failure "a folder instead of a server" "there is no server at" "$scratch"
expect_failure "unknown answers" "choose real, canned or untrusted answers instead of \"cannd\"" "$binary" cannd

break_a_copy
echo '[{"check": ' >"$scratch/broken/tests/features.json"
expect_failure "malformed features" "Expected value"

break_a_copy
echo 'local local' >>"$scratch/broken/tests/smoke.lua"
expect_failure "a syntax error in the tests" "smoke.lua"

break_a_copy
cat >>"$scratch/broken/tests/user_init.lua" <<'END'
vim.api.nvim_create_autocmd('LspAttach', { callback = function() error('broken on attach') end })
END
expect_failure "an error while the server attaches" "broken on attach"

break_a_copy
echo 'while true do end' >"$scratch/broken/tests/smoke.lua"
RAVENLS_LIMIT_SECONDS=3
expect_failure "tests that never end" "took longer than 3 seconds"
RAVENLS_LIMIT_SECONDS=20

break_a_copy
echo 'local local' >>"$scratch/broken/nvim/lua/ravenls/suggested.lua"
expect_failure "a syntax error in the suggestions" "suggested.lua"

break_a_copy
sed -i.bak 's#textDocument/definition#textDocument/nonsense#' "$scratch/broken/nvim/lua/ravenls/suggested.lua"
expect_failure "a mapping to an unknown method" "gd"

[ "$failures" -eq 0 ]
