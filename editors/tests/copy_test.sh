#!/bin/sh
set -eu

if [ "$(uname)" != Darwin ]; then
	echo "SKIPPED: only macOS needs a copy of VS Code"
	exit 0
fi
tests=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ravenls-copy.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

fake_application() {
	mkdir -p "$1/Contents/MacOS"
	cp /usr/bin/true "$1/Contents/MacOS/Code"
	information=$1/Contents/Info.plist
	plutil -create xml1 "$information"
	plutil -insert CFBundleExecutable -string Code "$information"
	plutil -insert CFBundleIdentifier -string "$2" "$information"
	plutil -insert CFBundleShortVersionString -string "$3" "$information"
	plutil -insert CFBundleURLTypes -array "$information"
	plutil -insert CFBundleDocumentTypes -array "$information"
}

expect() {
	name=$1
	shift
	if "$@"; then
		echo "ok       $name"
	else
		echo "FAILED   $name"
		exit 1
	fi
}

mkdir "$scratch/bin"
fake_application "$scratch/Code.app" com.example.code 1.0.0
fake_application "$scratch/bin/vscode-mine.app" com.example.code 0.1.0
first=$("$tests/copy_without_focus.sh" "$scratch/Code.app" "$scratch/bin")
expect "makes a copy" test -d "$first"
expect "keeps the application as it is" test "$(plutil -extract CFBundleIdentifier raw "$scratch/Code.app/Contents/Info.plist")" = com.example.code

plutil -replace CFBundleShortVersionString -string 2.0.0 "$scratch/Code.app/Contents/Info.plist"
second=$("$tests/copy_without_focus.sh" "$scratch/Code.app" "$scratch/bin")
expect "makes a copy of the next version" test -d "$second"
expect "deletes the copy of the last version" test ! -e "$first"
expect "deletes nothing else" test -d "$scratch/bin/vscode-mine.app"
