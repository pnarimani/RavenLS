#!/bin/sh
set -eu

case $(uname -s) in
Darwin) system=darwin ;;
Linux) system=linux ;;
*)
	echo "no packages are made on $(uname -s)" >&2
	exit 1
	;;
esac
case $(uname -m) in
arm64 | aarch64) processor=arm64 ;;
x86_64) processor=x64 ;;
*)
	echo "no packages are made for $(uname -m)" >&2
	exit 1
	;;
esac
echo "$system-$processor"
