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
[ -n "$idea" ] || skip "IntelliJ IDEA 2026.1 was not found (IDEA=<path> names it, CLION and RIDER the others)"
export JAVA_HOME="$idea/Contents/jbr/Contents/Home"
[ -d "$JAVA_HOME" ] || JAVA_HOME="$idea/jbr"
[ -x "$JAVA_HOME/bin/javac" ] || skip "$idea has no Java compiler"
export GRADLE_USER_HOME="$repository/bin/gradle"

download=${DOWNLOAD:-}
gradle=$(sed -n 's|.*/\(gradle-[^/]*\)\.zip$|\1|p' "$plugin/gradle/wrapper/gradle-wrapper.properties")
[ "$download" = 1 ] || ls "$GRADLE_USER_HOME/wrapper/dists/$gradle"/*/*/bin/gradle >/dev/null 2>&1 ||
	skip "Gradle and what it builds with are not in bin/gradle yet (DOWNLOAD=1 make jetbrains-$wanted downloads them)"

clion=${CLION:-$(find_ide CLion 26)}
rider=${RIDER:-$(find_ide Rider 26)}
for name in "CLion:$clion" "Rider:$rider"; do
	[ -n "${name#*:}" ] || echo "SKIPPED: ${name%%:*} was not found, so the plugin is not checked against it"
done

cd "$plugin"
unverified=
case $wanted in
test)
	set -- testAll verifyPlugin
	if [ "$download" != 1 ] && ! ls "$repository/bin/jetbrains/build/verifier/loaded-plugins"/*.zip >/dev/null 2>&1; then
		set -- testAll
		unverified="SKIPPED: the plugin verifier needs plugins from JetBrains, which are not in bin/jetbrains/build/verifier (DOWNLOAD=1 make jetbrains-test downloads them, about 1.2 GB)"
	fi
	;;
zip)
	set -- buildPlugin
	signed=
	if [ -n "${CERTIFICATE_CHAIN:-}" ]; then
		set -- signPlugin verifyPluginSignature
		signed=-signed
	fi
	;;
esac
[ "$download" = 1 ] || set -- --offline "$@"
status=0
guarded() {
	if [ "$(uname)" = Darwin ]; then
		sandbox-exec -f "$plugin/no-home-writes.sb" -D HOME="$home" -D REPOSITORY="$repository" -D DOWNLOAD="$download" "$@"
	else
		"$@"
	fi
}
guarded ./gradlew --quiet "$@" -Pkotlin.project.persistent.dir="$repository/bin/jetbrains/kotlin" -Pidea="$idea" -PtestIdes="${TEST_IDES:-$clion}" -PverifyIdes="$clion:$rider" || status=$?
[ -z "$unverified" ] || echo "$unverified"
if [ "$status" != 0 ]; then
	[ "$download" = 1 ] || echo "Nothing is downloaded unless you say so. If something was not there, DOWNLOAD=1 make jetbrains-$wanted downloads it"
	exit "$status"
fi
if [ "$wanted" = zip ]; then
	version=$(sed -n 's|.*"version": "\([^"]*\)".*|\1|p' "$repository/editors/vscode/package.json")
	cp "$repository/bin/jetbrains/build/distributions/ravenls-$version$signed.zip" "$repository/bin/ravenls-jetbrains.zip"
	echo "bin/ravenls-jetbrains.zip"
fi
