#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export PATH="$JAVA_HOME/bin:$sdk/build-tools/37.0.0:$PATH"
jar="$sdk/platforms/android-35/android.jar"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
mkdir "$out/classes"
javac --release 8 -encoding UTF-8 -cp "$jar" -d "$out/classes" ./*.java
d8 --min-api 28 --lib "$jar" --output "$out" "$out/classes/local/go7/sleepwifi/"*.class
aapt2 compile --dir res -o "$out/res.zip"
aapt2 link -I "$jar" --manifest AndroidManifest.xml -o "$out/base.apk" "$out/res.zip"
(cd "$out" && zip -q base.apk classes.dex)
zipalign -f 4 "$out/base.apk" "$out/aligned.apk"
if [[ -z "${SIGNING_STORE:-}" ]]; then
    SIGNING_STORE="$out/test.p12"
    export SIGNING_PASSWORD="$(openssl rand -hex 24)"
    keytool -genkeypair -alias sleepwifi -keyalg RSA -keysize 3072 -validity 3650 -storetype PKCS12 \
        -keystore "$SIGNING_STORE" -storepass:env SIGNING_PASSWORD -dname "CN=GO7 local test"
fi
apksigner sign --v4-signing-enabled false --ks "$SIGNING_STORE" --ks-pass env:SIGNING_PASSWORD --out ../GO7-CoverSync.apk "$out/aligned.apk"
apksigner verify ../GO7-CoverSync.apk
aapt dump permissions ../GO7-CoverSync.apk
