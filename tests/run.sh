#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export KOTLIN_HOME="${KOTLIN_HOME:-/Applications/Android Studio.app/Contents/plugins/Kotlin/kotlinc}"
export PATH="$JAVA_HOME/bin:$KOTLIN_HOME/bin:$PATH"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
kotlinc -jvm-target 1.8 src/RadioPolicy.kt src/DemandPolicy.kt src/SyncHold.kt tests/DemandTest.kt tests/HoldTest.kt -include-runtime -d "$tmp/policy.jar"
javac --release 8 -cp "$tmp/policy.jar" -d "$tmp" tests/RadioTest.java
java -cp "$tmp:$tmp/policy.jar" local.go7.sleepwifi.RadioTest
java -cp "$tmp/policy.jar" local.go7.sleepwifi.DemandTestKt
java -cp "$tmp/policy.jar" local.go7.sleepwifi.HoldTestKt
luajit tests/cover.lua
luajit tests/guard.lua
luajit tests/queue.lua
