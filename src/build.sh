#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export KOTLIN_HOME="${KOTLIN_HOME:-/Applications/Android Studio.app/Contents/plugins/Kotlin/kotlinc}"
tools="$sdk/build-tools/37.0.0"
export PATH="$JAVA_HOME/bin:$KOTLIN_HOME/bin:$tools:$PATH"
jar="$sdk/platforms/android-35/android.jar"
stdlib="$KOTLIN_HOME/lib/kotlin-stdlib.jar"
annotations="$KOTLIN_HOME/lib/annotations-13.0.jar"
for f in "$jar" "$stdlib" "$annotations" "$tools/lib/d8.jar"; do
    test -r "$f" || { echo "Missing $f" >&2; exit 1; }
done
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
kotlinc -jvm-target 1.8 -cp "$jar" ./*.kt -d "$out/app.jar"
java -cp "$tools/lib/d8.jar" com.android.tools.r8.R8 --release --min-api 28 \
    --lib "$jar" --pg-conf r8.pro --pg-map-output "$out/mapping.txt" \
    --output "$out" "$out/app.jar" "$stdlib" "$annotations"
aapt2 compile --dir res -o "$out/res.zip"
aapt2 link -I "$jar" --manifest AndroidManifest.xml -o "$out/base.apk" "$out/res.zip"
(cd "$out" && zip -q base.apk classes*.dex)
zipalign -f 4 "$out/base.apk" "$out/aligned.apk"
if [[ -z "${SIGNING_STORE:-}" ]]; then
    SIGNING_STORE="$out/test.p12"
    export SIGNING_PASSWORD="$(openssl rand -hex 24)"
    keytool -genkeypair -alias sleepwifi -keyalg RSA -keysize 3072 -validity 3650 -storetype PKCS12 \
        -keystore "$SIGNING_STORE" -storepass:env SIGNING_PASSWORD -dname "CN=GO7 local test"
fi
apksigner sign --v4-signing-enabled false --ks "$SIGNING_STORE" --ks-pass env:SIGNING_PASSWORD \
    --out "$out/signed.apk" "$out/aligned.apk"
apksigner verify "$out/signed.apk"
aapt dump badging "$out/signed.apk" > "$out/manifest"
grep -Fxq "targetSdkVersion:'28'" "$out/manifest"
aapt dump permissions "$out/signed.apk"
cp "$out/signed.apk" ../GO7-CoverSync.apk
if [[ -n "${MAPPING_OUT:-}" ]]; then cp "$out/mapping.txt" "$MAPPING_OUT"; fi
