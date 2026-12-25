#!/bin/sh
set -eu

repository=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ravenls-package.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
platform=$("$repository/editors/platform.sh")

expect() {
	name=$1
	shift
	if "$@" >/dev/null 2>&1; then
		echo "ok       $name"
	else
		echo "FAILED   $name"
		exit 1
	fi
}

runs_on_older_systems() {
	[ "$(uname)" != Darwin ] || otool -l "$1" | grep -qE 'minos 11\.0$'
}

check_server() {
	expect "$1 can run" test -x "$2"
	expect "$1 answers" "$2" --version
	expect "$1 runs on older systems" runs_on_older_systems "$2"
}

vsix=$repository/bin/ravenls-$platform.vsix
if [ -f "$vsix" ]; then
	unzip -q "$vsix" -d "$scratch/vsix"
	for file in LICENSE.txt readme.md changelog.md icon.png; do
		expect "the extension has $file" test -f "$scratch/vsix/extension/$file"
	done
	check_server "the server of the extension" "$scratch/vsix/extension/server/ravenls"
else
	echo "SKIPPED: there is no $vsix"
fi

zip=$repository/bin/ravenls-jetbrains.zip
if [ -f "$zip" ]; then
	unzip -q "$zip" -d "$scratch/zip"
	expect "the plugin has a licence" sh -c "unzip -l $scratch/zip/ravenls/lib/ravenls-*.jar | grep -q META-INF/LICENSE"
	expect "the plugin has an icon" sh -c "unzip -l $scratch/zip/ravenls/lib/ravenls-*.jar | grep -q META-INF/pluginIcon.svg"
	server=$scratch/zip/ravenls/server/$platform/ravenls
	expect "the plugin has a server for this computer" test -f "$server"
	chmod +x "$server"
	check_server "the server of the plugin" "$server"
else
	echo "SKIPPED: there is no $zip"
fi
