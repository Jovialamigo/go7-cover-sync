# Build and test GO7 Cover Sync 0.5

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

## Device checks for 0.5

USB ADB tests on BOOX Go 7 covered the three actions through the KOReader dispatcher, a real CrossPoint pull, a conflicting push blocked before upload and an exact match with Wi-Fi already on. The real pull took 2.89 seconds from the request to enable Wi-Fi until Android confirmed that the controller was off. Sleep with Wi-Fi connected still restored the network on wake.

A temporary Lua fixture supplied HTTP 200 and 202 responses for forward progress. It also simulated a missing connection signal and an interrupted request. Android switched the radio off on timeout, on sleep while waiting, and after the 60-second fallback when the fixture omitted cleanup. The tests did not make a new server write, change gesture bindings, measure battery life or exercise a physical cover or reboot.

## Source map

- [2-go7-cover-sync.lua](2-go7-cover-sync.lua) attaches to the KOReader progress sync plugin, validates the position and calls the helper through Android JNI.
- [WifiProvider.kt](src/WifiProvider.kt) checks the caller and dispatches operations. [RadioPolicy.kt](src/RadioPolicy.kt) tracks whether the helper should restore Wi-Fi.
- [DemandPolicy.kt](src/DemandPolicy.kt) handles manual switches and records whether the current connection is temporary.
- [SleepTimer.kt](src/SleepTimer.kt) handles the temporary ONYX override and the one-shot alarm. The companion targets SDK 28 for Wi-Fi control on the tested device.
- [MainActivity.kt](src/MainActivity.kt) provides opt-in, the Wi-Fi on demand switch, a four-second Wi-Fi test and the last sleep result. [AndroidManifest.xml](src/AndroidManifest.xml) lists permissions and components.

The Lua patch carries the [AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) identifier. No separate license has been specified for the Android sources.
