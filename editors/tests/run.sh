#!/bin/sh
set -eu

editor=$1
binary=$2
answers=${3:-real}
if [ "$editor" = nvim ] && ! command -v nvim >/dev/null; then
	echo "SKIPPED: nvim is not installed, so nothing was tested in Neovim"
	exit 0
fi

echo "Neovim with $answers answers"
editors=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/odinls.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' INT TERM

mkdir "$scratch/home" "$scratch/project"
cp -R "$editors/tests/project/." "$scratch/project"

export ODINLS_EDITORS="$editors"
export ODINLS_BINARY="$(cd "$(dirname "$binary")" && pwd)/$(basename "$binary")"
export ODINLS_PROJECT="$scratch/project"
export ODINLS_FEATURES="$editors/tests/features.json"
export ODINLS_ANSWERS="$answers"

case $editor in
nvim)
	export XDG_CONFIG_HOME="$scratch/home/config"
	export XDG_DATA_HOME="$scratch/home/data"
	export XDG_STATE_HOME="$scratch/home/state"
	export XDG_CACHE_HOME="$scratch/home/cache"
	cd "$scratch/project"
	nvim --clean --headless -u "$editors/tests/user_init.lua" -c "luafile $editors/tests/smoke.lua"
	;;
esac
