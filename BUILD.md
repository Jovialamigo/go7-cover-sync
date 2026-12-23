# Build and test GO7 Cover Sync 1.3.2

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

## Version 1.3.2

Use the signed Android 1.3 companion and the updated Lua patch. In both comparison dialogs, verify that selecting a remote position less than 30 seconds after receipt logs `compare choice server shown` and uses only the initial GET. Check the same choice with Wi-Fi lost. At 30 seconds or later expect `compare choice server recheck` and a new GET. A changed response must block the late pull. A local upload must always recheck the remote record and verify the write. Use an isolated EPUB and simulated responses.

Confirm the current address, then suspend without moving. Expect `skip confirmed unchanged`, no CPU hold and no HTTP request. Repeat with Wi-Fi initially on and off, then advance one character on the same page. Confirm wake still checks CrossPoint when enabled. With another book pending, complete a manual transfer and check that the queue uses the same temporary connection. Repeat after the temporary connection expires. Simulate duplicate resume events, damaged queue data and opt-out during a delayed response with `luajit tests/queue.lua`.

The 1.3.2 release passed 381 local checks. The 360 Lua checks also passed under LuaJIT on BOOX Go 7. KOReader integration checks used a separate EPUB copy, a simulated CrossPoint endpoint and real Android Wi-Fi control. ADB triggered sleep and wake over USB. These checks cover the comparison UI, stale choices, queue recovery and shared Wi-Fi connections. They do not measure live server latency or battery consumption.

## Version 1.3.1

This version reports `v1.3.1` in the GO7 log. Use the existing Android 1.3 companion (version code 15). No Android changes are required.

For a device regression test use an isolated EPUB with a page starting at an empty anchor immediately before a heading. Supply a simulated fresh remote address farther ahead. On open and wake, check that changing from the first heading character to that anchor allows a forward pull. Repeat with distinct offsets in one paragraph on one page. After both sides move the dialog should appear and no write should occur before a choice. Also verify that missing engine support, unrelated saved bases and pending conflicts retain strict checks.

For both automatic conflicts and manual comparisons, tap the heading, page and whitespace within each position. The gap between positions must ignore taps. Check an empty remote, an exact match, two offsets on one page and a server change after the dialog opens. Verify the newer label with a delayed ReaderRolling XPointer update. An upload must go only to a test account or a simulated server.

For a Wi-Fi regression check, start offline with Wi-Fi on demand enabled. Confirm a single temporary connection spans the initial comparison, selection and server verification. Cancel and sleep should release it. Leave the conflict open past the 60-second Android deadline and check that a late choice reconnects and rereads the server. Repeat with Wi-Fi already on and verify that it stays on.

Run the queue regression tests with an offline close and uploads disabled, then change the remote position before reopening. Check for a conflict without a write. Test a disconnect between comparison and upload, then a disconnect between upload and verification. Only the former needs a new preflight. Check that the queue can reuse the automatic connection and still makes an independent server request before sending.

## Version 1.3

Use version code 15, target SDK 28 and Lua 1.3. Check that the **Показывать конфликты при открытии** switch follows **Автозагрузка при открытии** and retains its previous value when disabled. Run the queue tests for dismissal across restarts, stale selections, interrupted comparisons, disabled prompts and temporary Wi-Fi cleanup.

For device testing use a disposable EPUB and an isolated sync account or simulated server. Check open and wake separately. Compare the number of reads and writes before and after each choice. Cancel must preserve the queue without a write. Change the remote record while the dialog is open and verify that the original choice cannot overwrite it.

## Version 1.2.2

The Android companion uses version code 14 and target SDK 28. The release includes the unchanged Lua 1.2.1 patch. Its version string in the KOReader log is expected to remain at 1.2.1.

To check the interface, record the five switch states and install the signed APK over 1.2.1. Tap **?** beside each switch, check that the title matches the selected setting and dismiss with **Понятно**. Reopen the app and compare the switch states. The Wi-Fi test button changes the actual radio state and is unnecessary for this check.

On BOOX Go 7 at 1264 × 1680, 300 dpi and font scale 0.85, all five summaries fit on one screen. All five dialogs showed the full help text, and the settings survived the update and the help checks. The local suite passed all 245 checks.

## Version 1.2.1

The companion uses version code 13. The Android changes are limited to the manifest and displayed version. The Lua fixes also work with companion 1.2.

The full local suite passed 245 checks, including 50 queue cases. All 224 Lua checks also passed on a BOOX Go 7 in an isolated LuaJIT process with simulated KOReader, network and Android interfaces. These tests use no production account. Earlier integration checks with the 1.2 companion and a pre-release Lua patch used a simulated server in KOReader. They exercised Wi-Fi switching, loss of confirmation, rapid book changes and ADB-triggered sleep and wake.

To reproduce the regression checks, run `bash tests/run.sh`. The queue tests interrupt the transfer at each scheduler boundary, simulate a successful HTTP response with an unchanged server position, and reject a conflicting or inconsistent intermediate position. Check that the selected book is never silently retried by a cancelled manual action. For a sleep upload, look for `sleep verified` after the readback.

## Version 1.2

The Android companion adds the opt-in `close_push` command and a separate switch. Version code 12 retains target SDK 28 and the same permissions. The queue lives in KOReader. The companion only reports the switch state and handles radio commands.

Run `luajit tests/queue.lua` for the queue-specific cases. This harness loads the shipping patch, substitutes a scheduler that only accepts numeric delays and simulates restarting KOReader with only the saved file retained. It covers interrupted writes, stale files, account isolation, two-book switches, disabled sending, server conflicts and lost acknowledgments.

### Device checks

- With the switch disabled, turning a page and returning to the library saved the local position only. With sending enabled and Wi-Fi on demand disabled, a forward page turn and close saved one row. After force-stopping KOReader, reopening the book recovered both the old server base and the local target.
- Opening a second EPUB after restart retried the first book. A test build blocked the write and the unconfirmed row survived. With simulated responses on BOOX the row cleared after a matching readback. A crash caused by scheduling a boolean delay on completion was fixed and the scenario repeated.
- With the production patch and signed APK, an authorized live close advanced one page, verified the position through a second GET and released temporary Wi-Fi. An independent GET confirmed it. The comparison dialog then restored the original position. A final unchanged close produced no duplicate upload.

For live testing, use a test account or get permission first. Preserve the exact XPointer before testing. Returning to the same page can select a different location. Server timestamps and reading history can change during testing.

## Release 1.1

The Lua file includes the manual EPUB Guard 3.1 checks, with a shared resolver and post-navigation verification. The signed 1.1 APK updates the version label and Android version code (11). It keeps the behavior, permissions and target SDK 28 of 1.0. Users with companion 0.8–1.0 can keep it when upgrading the Lua patch. Run the Lua suites from the repository root. The guard suite exercises the embedded patch without loading any other user patch.

On BOOX Go 7 with the 0.9 companion, cold-open and wake checks skipped identical positions. Manual pull and comparison both restored the exact earlier location. Two different addresses on the same page remained distinct. Dismissing comparison preserved both positions. An ordinary push skipped a duplicate and blocked a conflict. With Wi-Fi initially off, Android sleep triggered one forward upload, then released the CPU hold and temporary connection. Explicit comparison restored the starting XPointer on the server. Both real writes were independently verified through GET. Live writes change the server timestamp and attribution. Use a test book or obtain permission first.

The Lua suites also ran in isolated environments on BOOX with simulated requests. Separate read-only checks used the actual open EPUB and simulated server responses. An impossible address and an implausible first page were rejected, a damaged paragraph offset requested confirmation and an exact match stayed put.

## Release 1.0

Android version code 10 and the version label identify the signed 1.0 companion. Its behavior and permissions are unchanged from 0.9. The BOOX tests below used Lua 1.0 and the installed 0.9 companion.

The three Wi-Fi gesture actions are grouped under Device and carry a `(plugin)` suffix. The comparison action remains under Reader. Check that the existing quick menu still toggles Wi-Fi and that the gesture settings file remains unchanged.

The comparison dialog uses native KOReader widgets. Keep the remote action above the local one. Check chapter labels with a chapter boundary inside a page, a missing TOC and a long title. Check server attribution with both this device and another reader. The device label is for display only. Do not infer identity from it.

On BOOX Go 7, comparison from Wi-Fi off showed the chapter, device, timestamp, both page positions and percentages. Cancellation left both positions unchanged. Applying the remote position restored the earlier page. Two explicit uploads advanced the server one page and restored its original XPointer. Both were confirmed by readback. The Wi-Fi adapter returned to disabled, and the next sleep check skipped a duplicate upload. Use a test book or explicit permission for live writes.

## Lua 0.9 with Android companion 0.9

The signed APK advances the Android version code to 9. Its behavior matches the 0.8 companion used for the BOOX comparison tests.

Run the Lua suite for both directions, including deliberate rewinds, initial upload, same-page offsets, changed responses, dismissal, sleep, rollback and lost acknowledgments. The explicit upload uses only the progress fields on CrossPoint’s /api/v1/progress route. Ordinary pushes retain the KOSync endpoint. The button must remain read-only until selection.

On the BOOX Go 7, compare an exact match and close the dialog. Turn one page, compare again and choose the server location. Check the original XPointer and unchanged server timestamp. Test overwrites with mock data or an isolated account.

## Lua revision 0.8.1

The Android companion stays at 0.8. With a backed-up test EPUB, compare the ID saved in KOReader with the file fingerprint. A stale ID must block manual and automatic GO7 transfers before network access. Restore the correct ID and verify that the same page and XPointer are still open. With the server already at that position, check for an exact match and no duplicate PUT. The Lua suite also covers a changed file between GET and PUT.

## Checks for 0.8

The JVM tests cover the CPU hold timeout, duplicate calls, denied acquisition, expiry, failure cleanup and early release. The 106 Lua scenarios include loss of the hold before a transfer and between the read and write. KOReader waits up to two seconds for the helper to start its private foreground service before requesting Wi-Fi. The helper uses a non-reference-counted Android partial wake lock tagged `GO7Cover:SleepSync`. A 55-second timeout allows 15 seconds for joining Wi-Fi, three 12-second worker limits, a 1-second retry delay and a 3-second margin.

### BOOX Go 7 battery test

In an initial build, Android marked the cached provider’s partial wake lock as disabled even though the helper saw it as held. The final build runs a short-lived foreground service. In a USB control run Android reported an active partial wake lock and a 3.254 s hold. An early wake in another USB run cancelled the transfer and released the hold after 0.730 s.

With USB disconnected, Wi-Fi off and automatic pulls off, closing the magnetic cover triggered sleep. The Android power log recorded a 5.386 s partial wake lock. It started before the temporary Wi-Fi request and covered the CrossPoint response. The positions matched, so KOReader skipped the duplicate write. The controller returned to the disabled state 5.823 s after cover closure. Wi-Fi stayed off after wake and the service had stopped. The book metadata, gestures, queue and guard patch matched their backups.

A separate battery-powered run verified a real upload after advancing in the book. Android recorded the magnetic cover closing with USB disconnected. KOReader checked the previous position on CrossPoint, sent one update and received HTTP 200 with a new timestamp. The partial wake lock lasted 4.269 s. The Wi-Fi controller returned to the disabled state 4.835 s after cover closure.

A subsequent server read returned the uploaded position and the same timestamp. After the reader moved back, the manual push guard blocked the older position and the next sleep event skipped the backward write. Long-term battery consumption remains unmeasured.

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
- [SyncService.kt](src/SyncService.kt) promotes the helper only for a sleep transfer. It stops on completion, cancellation or timeout.
- [SyncHold.kt](src/SyncHold.kt) manages a bounded CPU hold for one sleep sync.
- [SleepTimer.kt](src/SleepTimer.kt) handles the temporary ONYX override and the one-shot alarm. The companion targets SDK 28 for Wi-Fi control on the tested device.
- [MainActivity.kt](src/MainActivity.kt) provides separate controls for automatic pulls, Wi-Fi on demand and Wi-Fi at sleep, a four-second Wi-Fi test and the last sleep result. [AndroidManifest.xml](src/AndroidManifest.xml) lists permissions and components.

The Lua patch carries the [AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) identifier. No separate license has been specified for the Android sources.
