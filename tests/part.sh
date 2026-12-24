#!/bin/sh
set -eu

suite=$1
part=${2%/*}
count=${2#*/}
cd "$(dirname "$0")/$suite"
cat ./*_test.odin | awk -v suite="$suite" -v part="$part" -v count="$count" '
	/^[ \t]*@\(test\)/ { is_test = 1; next }
	is_test && / :: proc\(/ { if (number++ % count == part - 1) names = names (names == "" ? "" : ",") suite "_tests." $1; is_test = 0 }
	END { print names }'
