#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
javac -d "$tmp" src/RadioPolicy.java tests/RadioTest.java
java -cp "$tmp" local.go7.sleepwifi.RadioTest
luajit tests/cover.lua
