# GO7 Cover Sync

**Source version 0.4.** The Android companion now uses Kotlin and R8. The Lua patch stays at 0.3. See [BUILD.md](BUILD.md) to build the companion. The downloads below are the earlier 0.3 release.

[Инструкция на русском](README.ru.md) · [Release v0.3](https://github.com/Jovialamigo/go7-cover-sync/releases/tag/v0.3) · [Build and test](BUILD.md)

Close the cover of a **BOOX Go 7** with an EPUB open in KOReader. The Lua patch checks the position on CrossPoint, pushes safe forward progress and asks a small Android companion to turn off Wi-Fi. Opening the cover restores Wi-Fi if the companion turned it off. Pulling progress from another reader remains manual.

**Experimental, device specific.** Tested with ONYX 4.3.1, Android 13 and KOReader v2026.07.1. The companion has a Russian interface. This is an independent project. It uses an ONYX power setting and requires a compatible KOReader build with user patches enabled.

## Download 0.3

| File | Purpose |
| --- | --- |
| [GO7-CoverSync.apk](https://github.com/Jovialamigo/go7-cover-sync/releases/download/v0.3/GO7-CoverSync.apk) | Install on the BOOX to control Wi-Fi |
| [2-go7-cover-sync.lua](https://github.com/Jovialamigo/go7-cover-sync/releases/download/v0.3/2-go7-cover-sync.lua) | Copy into KOReader's patches folder |
| [SHA256SUMS](https://github.com/Jovialamigo/go7-cover-sync/releases/download/v0.3/SHA256SUMS) | Verify both files with `shasum -a 256 -c SHA256SUMS` |

## Install

1. **Back up your reading data.** Save the book's `.sdr` folder, including its position and annotations. Use the same EPUB file and the same CrossPoint account on both devices.
2. In KOReader, open **Tools → Progress sync**. Set the custom server to `https://sync.crosspointreader.com`, sign in, select binary document matching and **turn off built-in automatic sync**. Fully quit KOReader.
3. Install the APK and open **GO7 Cover Sync**. Check for **Подпись KOReader проверена** (KOReader signature verified). Enable **Управление из KOReader** (allow control from KOReader). If Android blocks the install or the app cannot verify KOReader, stop here.
4. In the BOOX Apps screen, open Freeze Settings and exclude **GO7 Cover Sync** from freezing. In **Settings → Power → Wi-Fi status during sleep**, select **Disconnect**. This setting also applies when upgrading from 0.2.
5. Copy **only** `2-go7-cover-sync.lua` to `/sdcard/koreader/patches/`. Create the folder if needed. Keep the filename. Move any old `2-go7-sleep-sync.lua`, `go7-cover.test` or `go7-cover.test.used` out of this folder. The files under [tests](tests/) are for development.
6. Connect to Wi-Fi and restart KOReader. Open an EPUB with a known position on CrossPoint. If the other reader has the latest progress, **pull it manually first**. For a new book, verify the local position before making the first manual push.

## First check

Start with the exact same position on both devices. Keep the book open, close the cover for about 25 seconds, then reopen it. Check that Wi-Fi reconnects. In `/sdcard/koreader/patches/go7-cover.log`, look for `ready`, `already synced`, `disable request true` and `restore true`. The app's **Последний цикл сна** section reports the last switch. Logs can reveal reading times and page numbers. Review them before sharing.

## What happens at sleep

| Situation | Action |
| --- | --- |
| Server and local positions match | Skip the duplicate upload and switch Wi-Fi off |
| Local reading advanced and the server still matches the starting position | Push once. Check HTTP 200, the document ID and the server timestamp before switching Wi-Fi off |
| Server moved, local position moved backwards, request failed or upload unconfirmed | Skip unsafe writes. If Wi-Fi is on, schedule shutdown **15 seconds after the attempt ends**. Waking early cancels the timer |
| Library, home screen or ordinary app switch | Return Wi-Fi management to ONYX. Switching apps alone does not upload progress |

The starting position comes from the open book, the last confirmed push or an exact manual pull. The patch compares the document and text position, including the EPUB XPointer. It also runs on power-button sleep and screen timeout. A server check and a write are separate operations. Avoid syncing from two devices simultaneously.

**Wi-Fi switching off does not prove a successful upload.** Look for `HTTP 200 ack` with a numeric timestamp. The timer never retries an upload. If a response was lost, check the server before pushing manually. A missing or incompatible position may require manual intervention. The optional [EPUB Guard](https://github.com/Jovialamigo/koreader-crosspoint-progress-fix) helps with manual pulls.

## Permissions and limits

- KOReader communicates with CrossPoint. The companion receives operation names through an Android content provider. It checks the KOReader package and signing certificate. It requests only `ACCESS_WIFI_STATE` and `CHANGE_WIFI_STATE`. It has no Internet permission, boot receiver or persistent service.
- Wi-Fi changes affect the entire device. The companion temporarily asks ONYX to keep Wi-Fi available while a supported book is open. If KOReader crashes, reopen and close the book normally or reboot. Check Wi-Fi manually if needed. Android may delay the timer in deep sleep.
- On-device 0.3 tests used USB ADB to trigger sleep and wake. They covered the home screen, KOReader library, matching CrossPoint progress, a simulated failure with the full delay and early wake after a real timeout. A new forward upload, physical cover after reboot and battery life on this version still need on-device verification.

## Remove

Close the book and quit KOReader. Remove `2-go7-cover-sync.lua`, disable control in the companion and uninstall the APK. Leave native Wi-Fi sleep behavior set to Disconnect. Keep the book's metadata intact.

[Lua patch license · AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) · [Android sources](src/) · [Tests](tests/)
