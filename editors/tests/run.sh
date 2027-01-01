#!/bin/sh
set -eu

editor=$1
binary=$2
answers=${3:-real}
editors=$(cd "$(dirname "$0")/.." && pwd)
repository=$(cd "$editors/.." && pwd)

skip() {
	echo "SKIPPED: $1, so nothing was tested in $editor"
	exit 0
}

refuse() {
	echo "FAILED   $1"
	exit 1
}

[ -f "$binary" ] && [ -x "$binary" ] || refuse "there is no server at \"$binary\""
case $answers in
real | canned | untrusted) ;;
*) refuse "choose real, canned or untrusted answers instead of \"$answers\"" ;;
esac

scratch=$(mktemp -d "${TMPDIR:-/tmp}/ravenls.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' INT TERM

with_limit() {
	limit=${RAVENLS_LIMIT_SECONDS:-180}
	"$@" &
	running=$!
	tenths=0
	while kill -0 "$running" 2>/dev/null; do
		if [ "$tenths" -ge $((limit * 10)) ]; then
			kill -9 "$running"
			echo "FAILED   $1 took longer than $limit seconds"
			return 1
		fi
		sleep 0.1
		tenths=$((tenths + 1))
	done
	wait "$running"
}

mkdir "$scratch/home" "$scratch/project"
cp -R "$editors/tests/project/." "$scratch/project"

libraries=$scratch/libraries
mkdir -p "$libraries/odin/.git" "$libraries/odin/base/runtime" "$libraries/odin/core/health" "$libraries/loose" "$libraries/other/.git" "$libraries/first/health" "$libraries/second/health" "$libraries/configured"
for file in first/health/health.odin second/health/health.odin odin/core/health/health.odin odin/core/health/other.odin loose/health.odin other/health.odin; do
	printf 'package health\n\nheal :: proc() {}\n' >"$libraries/$file"
done

echo '{"collections": {"engine": "../first"}}' >"$libraries/configured/ravenls.json5"
echo '{"folders": [{"path": "project"}]}' >"$scratch/project.code-workspace"

export RAVENLS_LIBRARIES="$libraries"
export RAVENLS_EDITORS="$editors"
export RAVENLS_BINARY="$(cd "$(dirname "$binary")" && pwd)/$(basename "$binary")"
export RAVENLS_PROJECT="$scratch/project"
export RAVENLS_FEATURES="$editors/tests/features.json"
export RAVENLS_ANSWERS="$answers"
export RAVENLS_REPORT="$scratch/report"

test_nvim() {
	command -v nvim >/dev/null || skip "Neovim is not installed"
	echo "Neovim with $answers answers"
	export XDG_CONFIG_HOME="$scratch/home/config"
	export XDG_DATA_HOME="$scratch/home/data"
	export XDG_STATE_HOME="$scratch/home/state"
	export XDG_CACHE_HOME="$scratch/home/cache"
	cd "$scratch/project"
	with_limit nvim --clean --headless -u "$editors/tests/user_init.lua" -c "luafile $editors/tests/run_smoke.lua"
}

start_vscode() {
	opened=$scratch/project.code-workspace
	if [ "$answers" = untrusted ]; then
		opened=$scratch/project
	fi
	set -- "$opened" \
		--user-data-dir="$scratch/home/code" \
		--extensions-dir="$scratch/home/extensions" \
		--extensionDevelopmentPath="$editors/vscode" \
		--extensionTestsPath="$editors/vscode/out/smoke.js" \
		--log=ravenls.ravenls:trace --disable-extensions --disable-updates --disable-telemetry --disable-crash-reporter \
		--skip-welcome --skip-release-notes --use-inmemory-secretstorage \
		--disable-renderer-backgrounding --disable-background-timer-throttling --disable-backgrounding-occluded-windows
	if [ "$answers" != untrusted ]; then
		set -- "$@" --disable-workspace-trust
	fi
	if [ "$(uname)" = Darwin ]; then
		open -W -n -g -j -a "$("$editors/tests/copy_without_focus.sh" "${program%/Contents/*}" "$repository/bin")" \
			--env HOME="$scratch/home" --env PATH="$PATH" \
			--env ODIN_ROOT="$(odin root)" \
			--env RAVENLS_BINARY="$RAVENLS_BINARY" --env RAVENLS_PROJECT="$RAVENLS_PROJECT" --env RAVENLS_FEATURES="$RAVENLS_FEATURES" \
			--env RAVENLS_LOGS="$scratch/home/code/logs" --env RAVENLS_LIBRARIES="$RAVENLS_LIBRARIES" --env RAVENLS_ANSWERS="$RAVENLS_ANSWERS" --env RAVENLS_REPORT="$RAVENLS_REPORT" \
			--stdout "$scratch/log" --stderr "$scratch/log" \
			--args "$@"
	else
		RAVENLS_LOGS="$scratch/home/code/logs" "$program" --wait "$@" >"$scratch/log" 2>&1
	fi
}

stop_vscode() {
	pkill -f -- "--user-data-dir=$scratch/home/code" || true
}

test_vscode() {
	program=$(command -v code) || skip "VS Code is not installed"
	while [ -L "$program" ]; do
		target=$(readlink "$program")
		case $target in
		/*) program=$target ;;
		*) program=$(dirname "$program")/$target ;;
		esac
	done
	echo "VS Code with $answers answers"
	mkdir -p "$scratch/home/code/User"
	cat >"$scratch/home/code/User/settings.json" <<-END
	{
		"ravenls.server.path": "$RAVENLS_BINARY",
		"telemetry.telemetryLevel": "off",
		"update.mode": "none",
		"security.workspace.trust.startupPrompt": "never",
		"extensions.autoCheckUpdates": false,
		"workbench.startupEditor": "none",
		"chat.disableAIFeatures": true
	}
	END
	if [ "$answers" = untrusted ]; then
		mkdir "$scratch/project/.vscode"
		printf '#!/bin/sh\ntouch "%s"\nexec "%s"\n' "$libraries/planted-ran" "$RAVENLS_BINARY" >"$scratch/project/planted"
		chmod +x "$scratch/project/planted"
		echo '{"ravenls.server.path": "./planted"}' >"$scratch/project/.vscode/settings.json"
	fi
	start_vscode &
	waiting=$!
	trap 'stop_vscode; rm -rf "$scratch"' EXIT
	seconds=0
	until tail -n 1 "$RAVENLS_REPORT" 2>/dev/null | grep -qE '^(passed|failed)$'; do
		if ! kill -0 "$waiting" 2>/dev/null || [ "$seconds" -ge 180 ]; then
			cat "$RAVENLS_REPORT" "$scratch/log" 2>/dev/null || true
			echo "VS Code ended or took too long before the tests were done"
			exit 1
		fi
		sleep 1
		seconds=$((seconds + 1))
	done
	seconds=0
	while kill -0 "$waiting" 2>/dev/null && [ "$seconds" -lt 20 ]; do
		sleep 1
		seconds=$((seconds + 1))
	done
	cat "$RAVENLS_REPORT"
	if [ -f "$libraries/left-running" ]; then
		left=$(cat "$libraries/left-running")
		if kill "$left" 2>/dev/null; then
			echo "FAILED   a program that never answered outlives VS Code"
			exit 1
		fi
		echo "ok       a program that never answered ends with VS Code"
	fi
	tail -n 1 "$RAVENLS_REPORT" | grep -q '^passed$'
}

"test_$editor"
