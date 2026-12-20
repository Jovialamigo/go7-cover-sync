# GO7 Cover Sync 0.5

[Инструкция на русском](README.ru.md) · [Build and test](BUILD.md) · [Previous release 0.3](https://github.com/Jovialamigo/go7-cover-sync/releases/tag/v0.3)

Read offline on a **BOOX Go 7**. Use KOReader’s usual progress sync commands to connect to a saved Wi-Fi network, sync with CrossPoint and turn Wi-Fi back off. If Wi-Fi was already on, it stays on. Sleep sync still requires an existing connection.

**Source version 0.5.** Build the [Kotlin companion](BUILD.md) and install [the matching Lua patch](2-go7-cover-sync.lua) together. The APK in release 0.3 supports the older sleep workflow only. A locally signed APK cannot update an installation signed with another key.

**Experimental, device specific.** Tested with ONYX 4.3.1, Android 13 and KOReader v2026.07.1. The companion has a Russian interface. This is an independent project. It uses an ONYX power setting and requires a compatible KOReader build with user patches enabled.

## Install

1. **Back up your reading data.** Save the book's `.sdr` folder, including its position and annotations. Use the same EPUB file and the same CrossPoint account on both devices.
2. In KOReader, open **Tools → Progress sync**. Set the custom server to `https://sync.crosspointreader.com`, sign in, select binary document matching and **turn off built-in automatic sync**. Fully quit KOReader.
3. Install the APK and open **GO7 Cover Sync**. Check for **Подпись KOReader проверена** (KOReader signature verified). Enable **Управление из KOReader** (allow control from KOReader). Enable **Wi-Fi по требованию** (Wi-Fi on demand, enabled by default). If Android blocks the install or the app cannot verify KOReader, stop here.
4. In the BOOX Apps screen, open Freeze Settings and exclude **GO7 Cover Sync** from freezing. In **Settings → Power → Wi-Fi status during sleep**, select **Disconnect**. This setting also applies when upgrading from 0.2.
5. Copy `2-go7-cover-sync.lua` and [EPUB Guard](https://github.com/Jovialamigo/koreader-crosspoint-progress-fix) (`2-kosync-epub-guard.lua`, required for on-demand pulls) to `/sdcard/koreader/patches/`. Create the folder if needed. Keep both filenames. Move any old `2-go7-sleep-sync.lua`, `go7-cover.test` or `go7-cover.test.used` out of this folder. The files under [tests](tests/) are for development.
6. Connect to Wi-Fi and restart KOReader. Open an EPUB with a known position on CrossPoint. If the other reader has the latest progress, **pull it manually first**. The guarded push needs an existing server position. For a new book, verify the local position and initialize it using standard sync before enabling on-demand sync.

## Manual sync and gestures

Choose **Pull progress** or **Push progress** in KOReader. The patch waits about 15 seconds for a saved network to connect. The server request has a separate timeout. A temporary connection is released after completion, error or cancellation. A 60-second Android alarm requests shutdown if KOReader fails to finish. Avoid manually changing Wi-Fi in Android during the request.

On-demand pushes check the same starting position as sleep sync. An exact match skips the upload. A conflict or a backward move blocks it. This path sends progress only and bypasses the retry queue, metadata, statistics and annotations. Switching off Wi-Fi on demand restores KOReader’s usual manual commands without this extra push check.

In an open book, go to **Gesture manager → choose a gesture → Reader**. Assign **Включить Wi-Fi** (on), **Выключить Wi-Fi** (off) or **Переключить Wi-Fi** (toggle). These actions change Wi-Fi for the whole device. Existing bindings stay intact. For temporary access just use a sync action by itself.

## First sleep check

Connect to Wi-Fi. Start with the exact same position on both devices. Keep the book open, close the cover for about 25 seconds, then reopen it. Check that Wi-Fi reconnects. In `/sdcard/koreader/patches/go7-cover.log`, look for `ready`, `already synced`, `disable request true` and `restore true`. The app's **Последний цикл сна** section reports the last switch. Logs can reveal reading times and page numbers. Review them before sharing.

## What happens at sleep

| Situation | Action |
| --- | --- |
| Wi-Fi switched off | Skip the request and leave Wi-Fi off |
| Server and local positions match | Skip the duplicate upload and switch Wi-Fi off |
| Local reading advanced and the server still matches the starting position | Push once. Check HTTP 200, the document ID and the server timestamp before switching Wi-Fi off |
| Server moved, local position moved backwards, request failed or upload unconfirmed | Skip unsafe writes. If Wi-Fi is on, schedule shutdown **15 seconds after the attempt ends**. Waking early cancels the timer |
| Library, home screen or ordinary app switch | Return Wi-Fi management to ONYX. Switching apps alone does not upload progress |

The starting position comes from the open book, the last confirmed push or an exact manual pull. The patch compares the document and text position, including the EPUB XPointer. It also runs on power-button sleep and screen timeout. A server check and a write are separate operations. Avoid syncing from two devices simultaneously.

**Wi-Fi switching off does not prove a successful upload.** Look for `HTTP 200 ack` with a numeric timestamp. The timer never retries an upload. If a response was lost, check the server before pushing manually. A missing or incompatible position may require manual intervention.

## Permissions and limits

- KOReader communicates with CrossPoint. The companion receives operation names through an Android content provider. It checks the KOReader package and signing certificate. It requests only `ACCESS_WIFI_STATE` and `CHANGE_WIFI_STATE`. It has no Internet permission, boot receiver or persistent service.
- Wi-Fi changes affect the entire device. The companion temporarily asks ONYX to keep Wi-Fi available while a supported book is open. If KOReader crashes, reopen and close the book normally or reboot. Check Wi-Fi manually if needed. Android may delay the timer in deep sleep.
- [Device checks](BUILD.md#device-checks-for-05) cover real reads and simulated uploads. Other network features such as OPDS and translation keep their existing behavior.

## Remove

Clear any GO7 Wi-Fi gestures you assigned. Close the book and quit KOReader. Remove `2-go7-cover-sync.lua`, disable control in the companion and uninstall the APK. Leave native Wi-Fi sleep behavior set to Disconnect. Keep the book's metadata intact.

[Lua patch license · AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) · [Android sources](src/) · [Tests](tests/)
