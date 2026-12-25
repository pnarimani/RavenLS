#!/bin/sh
set -eu

application=$1
folder=$2
identifier=ravenls.tests.vscode

version=$(plutil -extract CFBundleShortVersionString raw "$application/Contents/Info.plist")
copy=$folder/vscode-$version.app
if [ ! -d "$copy" ]; then
	scratch=$(mktemp -d "$folder/copy.XXXXXX")
	trap 'rm -rf "$scratch"' EXIT
	cp -Rc "$application" "$scratch/copy.app"
	information=$scratch/copy.app/Contents/Info.plist
	plutil -replace LSBackgroundOnly -bool YES "$information"
	plutil -replace CFBundleIdentifier -string "$identifier" "$information"
	plutil -remove CFBundleURLTypes "$information"
	plutil -remove CFBundleDocumentTypes "$information"
	codesign --force --sign - "$scratch/copy.app" 2>/dev/null
	for old in "$folder"/vscode-*.app; do
		if [ "$(plutil -extract CFBundleIdentifier raw "$old/Contents/Info.plist" 2>/dev/null)" = "$identifier" ]; then
			rm -rf "$old"
		fi
	done
	mv "$scratch/copy.app" "$copy"
fi
echo "$copy"
