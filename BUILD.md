# Build and test GO7 Cover Sync 0.7

[Installation](README.md) · [Установка](README.ru.md)

## Local tests

Use a JDK, Kotlin/JVM, Bash and LuaJIT. Run the following from the repository root.

```sh
bash tests/run.sh
```

The JVM tests exercise Wi-Fi state ownership, wake races, rejected requests and timer validity. The Lua tests run the shipping patch against mock Android, KOReader and CrossPoint interfaces. No device, books or account are required. The file `tests/go7-cover.test` is a special one-shot marker for development. Copying it to a reader can trigger a real write of an identical position and change its server timestamp. Leave it out of normal installations.

## Android companion

Install a JDK, Kotlin/JVM, Android SDK Platform 35, Build Tools 37.0.0, Bash, zip and OpenSSL. Set `JAVA_HOME`, `KOTLIN_HOME` and `ANDROID_HOME` to the JDK, Kotlin compiler and Android SDK directories. Both scripts default to the Android Studio JBR and Kotlin compiler on macOS. Tested with JDK 25 and Kotlin 2.4.0. From the repository root run

```sh
bash src/build.sh
"$ANDROID_HOME/build-tools/37.0.0/apksigner" verify --print-certs GO7-CoverSync.apk
```

The build uses R8 in release mode with [keep rules](src/r8.pro) for the Android entry points. Set `MAPPING_OUT` to an absolute path outside the repository to keep the mapping file. The build produces `GO7-CoverSync.apk` in the repository root. The default signing key is disposable. Each build gets a different certificate. For repeatable updates of your own build, supply a private keystore path in `SIGNING_STORE` and its password in `SIGNING_PASSWORD` through your environment. Keep both outside version control. A build signed with your own key cannot update the distributed APK in place.

The distributed **APK signing certificate SHA-256** is

```text
b879faca274504bd60dc7b29a1b94c81dc4a8f75c889508e5344a054865d27be
```

The certificate constant in [WifiProvider.kt](src/WifiProvider.kt) identifies the supported **KOReader** signer. It serves a separate purpose from the companion's signing key.

## Local checks for 0.7

The new sleep Wi-Fi control is opt-in. The 101 Lua scenarios include 31 tests for this path, covering connection delay, conflicts, wake events, cancellation, disabled options, timeouts and cleanup. The JVM tests exercise the opt-in check and ownership before and after the alarm is armed. These tests simulate networking.

## Device checks for 0.7

On a BOOX Go 7 connected over USB, Wi-Fi and automatic pulls started off. With **Wi-Fi при засыпании** enabled, the magnetic cover triggered Android’s Hall sensor. KOReader connected to CrossPoint and confirmed the same EPUB position. It skipped the duplicate write. Android’s Wi-Fi controller returned to the disabled state after 8.86 seconds of temporary Wi-Fi. Wi-Fi stayed off after the cover reopened.

In a separate ADB-triggered sleep cycle, a temporary test patch allowed one write after confirming the exact same position. CrossPoint acknowledged it with HTTP 200. The production patch then read back the updated timestamp and skipped another write. The saved book metadata was unchanged. A cover-triggered upload after reading further on battery power and its battery cost remain untested.

## Device checks for 0.6

All 70 Lua scenarios passed, including 27 automatic pull scenarios. The JVM policy and timer tests passed. A clean rebuild matched the DEX, manifest and resources in the signed APK. The release uses the same signing certificate as 0.5.

USB ADB tests on BOOX Go 7 covered opening an EPUB, waking with Wi-Fi off, retaining an existing connection and disabling automatic pulls while keeping manual and sleep sync available. Real CrossPoint reads matched the saved text position. After a timeout, the final build retried the read once and completed the open-book check in about 13 seconds. Android confirmed the temporary connection was switched off.

An intermediate synchronous sleep check caused an Android application-not-responding error during focus loss. The final patch runs sleep network requests in a subprocess. The reader stayed alive through a delayed check, a retry, Wi-Fi shutdown and wake.

An isolated test client supplied a forward position and simulated a successful upload. The reader also rejected an older position and cancelled a delayed response on a page turn. The tests made no new server writes. Physical cover events, reboot behavior, deep sleep and battery life were outside this test run.

## Source map

- [2-go7-cover-sync.lua](2-go7-cover-sync.lua) attaches to the KOReader progress sync plugin, validates the position and calls the helper through Android JNI.
- [WifiProvider.kt](src/WifiProvider.kt) checks the caller and dispatches operations. [RadioPolicy.kt](src/RadioPolicy.kt) tracks whether the helper should restore Wi-Fi.
- [DemandPolicy.kt](src/DemandPolicy.kt) handles manual switches and records whether the current connection is temporary.
- [SleepTimer.kt](src/SleepTimer.kt) handles the temporary ONYX override and the one-shot alarm. The companion targets SDK 28 for Wi-Fi control on the tested device.
- [MainActivity.kt](src/MainActivity.kt) provides separate controls for automatic pulls, Wi-Fi on demand and Wi-Fi at sleep, a four-second Wi-Fi test and the last sleep result. [AndroidManifest.xml](src/AndroidManifest.xml) lists permissions and components.

The Lua patch carries the [AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) identifier. No separate license has been specified for the Android sources.
