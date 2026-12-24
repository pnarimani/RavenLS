#!/bin/sh
set -eu

wanted=$1
plugin=$(cd "$(dirname "$0")" && pwd -P)
repository=$(cd "$plugin/../.." && pwd -P)
home=$(cd "$HOME" && pwd -P)

skip() {
	echo "SKIPPED: $1, so the JetBrains plugin was neither built nor tested"
	exit 0
}

find_ide() {
	for app in "$HOME/Applications/$1"*.app "/Applications/$1"*.app; do
		if grep -qs "\"buildNumber\": *\"$2" "$app/Contents/Resources/product-info.json"; then
			echo "$app"
			return
		fi
	done
}

idea=${IDEA:-$(find_ide "IntelliJ IDEA" 261.)}
[ -n "$idea" ] || skip "IntelliJ IDEA 2026.1 was not found (IDEA=<path> names it)"
export JAVA_HOME="$idea/Contents/jbr/Contents/Home"
[ -x "$JAVA_HOME/bin/javac" ] || skip "$idea has no Java compiler"
export GRADLE_USER_HOME="$repository/bin/gradle"

clion=$(find_ide CLion 26)
rider=$(find_ide Rider 26)
for name in "CLion:$clion" "Rider:$rider"; do
	[ -n "${name#*:}" ] || echo "SKIPPED: ${name%%:*} was not found, so the plugin is not checked against it"
done

cd "$plugin"
case $wanted in
test)
	set -- testAll verifyPlugin
	;;
zip)
	set -- buildPlugin
	;;
esac
sandbox-exec -f "$plugin/no-home-writes.sb" -D HOME="$home" -D REPOSITORY="$repository" \
	./gradlew --quiet "$@" -Pkotlin.project.persistent.dir="$repository/bin/jetbrains/kotlin" -Pidea="$idea" -PtestIdes="${TEST_IDES:-$clion}" -PverifyIdes="$clion:$rider"
if [ "$wanted" = zip ]; then
	cp "$repository/bin/jetbrains/build/distributions/odinls-0.1.0.zip" "$repository/bin/odinls-jetbrains.zip"
	echo "bin/odinls-jetbrains.zip"
fi
