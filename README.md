# GO7 Cover Sync 1.3.2

[Инструкция на русском](README.ru.md) · [Build and test](BUILD.md)

[APK 1.3](https://github.com/Jovialamigo/go7-cover-sync/releases/download/v1.3.2/GO7-CoverSync.apk) · [Lua 1.3.2](https://github.com/Jovialamigo/go7-cover-sync/releases/download/v1.3.2/2-go7-cover-sync.lua) · [SHA256SUMS](https://github.com/Jovialamigo/go7-cover-sync/releases/download/v1.3.2/SHA256SUMS)

**Upgrading from 1.3 or 1.3.1.** Keep the installed 1.3 APK and settings. Quit KOReader, back up the existing patch, replace `/sdcard/koreader/patches/2-go7-cover-sync.lua` and restart KOReader. When upgrading from earlier versions, also install the signed 1.3 APK.

## Faster remote selection

In both Compare progress and the automatic conflict dialog, choosing the remote position less than 30 seconds after the CrossPoint response opens the displayed location without another request, even offline. If another device updated the server in the meantime, its record is preserved. Compare again to see it.

From 30 seconds onward, GO7 checks the server again before moving. A changed response requires a new comparison. Choosing the local position always requires a fresh server check before uploading.

## When GO7 connects

If CrossPoint confirmed this exact position in the current session and the book has no pending upload, sleep skips the connection, request and CPU hold. Existing Wi-Fi follows the usual sleep policy. Automatic pulls still check the server on wake when enabled.

After a manual sync, queued uploads for other books can reuse the connection. An unreadable queue pauses automatic pulls, sleep uploads and ordinary on-demand uploads. Back up the queue and inspect the positions in Compare progress.

## Position checks in 1.3.1

In page mode KOReader can save an empty link at the top of the page instead of the first character of the heading. GO7 checks the EPUB structure and verifies that both addresses share a line. This change alone no longer blocks a fresh forward pull or triggers a close or sleep upload.

For automatic pulls, redundant `[1]` indexes are equivalent only when the engine verifies the same character and offset. Different offsets within a paragraph still count as different positions, even on the same page. Automatic uploads and write verification still require exact addresses.

## Conflicts on open

Turn on **Автозагрузка при открытии** (automatic pulls) to use **Показывать конфликты при открытии** (show conflicts on open). The new switch defaults to on. Turning off automatic pulls preserves the preference and stops checks for this menu. The upload queue and sleep sync run independently.

Opening an EPUB or waking with the book open can now show a comparison when both positions changed since the last match, the outbox conflicts with the server, or a fresh record from another device would move the reader back. A safe forward change on CrossPoint alone still loads automatically.

- Tapping **Удалённый прогресс** opens the server position and clears the book’s pending entry after verification.
- Tapping **Локальный прогресс** replaces the server position and reads it back.
- **Cancel** preserves both positions and any pending entry. The same conflict stays quiet until the data changes. Manual comparison remains available.

GO7 keeps temporary Wi-Fi on while you choose. Cancel releases the connection immediately. Before moving, GO7 checks the EPUB, the local position and the destination address. GO7 can reconnect once if its temporary connection expires. A disconnect before upload requires a fresh comparison. A disconnect before verification only retries the read.

When close uploads are disabled, GO7 still remembers the starting point of an offline reading session to detect changes on both devices after reopening. This creates no new queue entry. KOReader stores position and dismissal fingerprints per account and book in `go7_comparison_state`.

## Settings help

Each of the six switches has a short description. Tap **?** for an example and an explanation of what happens when you turn the option off. Opening help leaves the switch unchanged.

For example, **Отправлять при закрытии книги** applies when returning to the library or switching books. **Wi-Fi при засыпании** allows a temporary connection when the cover closes with a book open.

## Fixes in 1.2.1

- Turning a page immediately or starting a manual sync in the next book lets queued uploads for other books resume.
- Sleep sync and on-demand manual uploads read back the exact position. An HTTP 200 response alone cannot confirm a write.
- After an interrupted upload, a fresh read can confirm an intermediate position from this BOOX and allow further progress to sync. Use **Compare progress** for unexpected changes.
- An unreadable queue pauses automatic pulls. Back up the file and compare manually. Reopen the book after switching accounts.

## Sync on book close

Enable **Управление из KOReader** and **Отправлять при закрытии книги** in the companion. This option defaults to off. Enable **Wi-Fi по требованию** to connect temporarily. Otherwise the queue needs Wi-Fi already on. Sleep sync has separate controls.

- Closing a book or switching to another saves forward progress before the reader unloads the EPUB. Network operations run asynchronously. A new book needs an initial CrossPoint position created through Compare.
- The queue retains one target per account and book across restarts. Further offline reading updates the target while preserving its original base. Returning to or behind the base cancels that pending advance. Use Compare for deliberate rewinds.
- Before a write the patch checks the EPUB and the server base. A matching destination skips the write. A fresh read confirms a successful upload. An unexpected server position pauses that book for manual comparison. Automatic pulls cannot overwrite pending local progress.
- Offline or unconfirmed rows remain for a later book open, close or resume. After a full exit reopen an EPUB to resume processing. There is no always-on service. Disabling the switch pauses the queue. An already dispatched write cannot be recalled.
- Keep `/sdcard/koreader/settings/go7-close-queue.json` private. It contains paths, positions and timestamps but no passwords or API keys. The log distinguishes `queue saved`, `queue verified` and `queue conflict`.

## Built-in EPUB Guard 3.1

Manual pulls, comparison and automatic pulls now share the [EPUB Guard](https://github.com/Jovialamigo/koreader-crosspoint-progress-fix) resolver. It preserves valid character offsets, checks the engine immediately and again after 1.5 seconds, and rolls back an unexpected reset to the cover. The delayed check respects subsequent user navigation.

If a character offset is invalid, a verified heading can open at its start. Manual pulls ask before using a paragraph or list item, a distant heading or page 1. Comparison shows the destination inside the remote position. Automatic pulls skip destinations requiring approval. Unresolvable addresses never trigger a jump based on percentage. Guarded uploads still require the exact starting address. After approximate recovery, use Compare to confirm the new local position before resuming automatic uploads.

## Compare progress

With an EPUB open, choose **Gesture manager → gesture → Reader → Сравнить прогресс**. Assign it directly or add it to a quick menu alongside push and pull. The patch leaves existing bindings intact.

In either dialog, tap anywhere within a position to choose it. The server position comes first, followed by the local BOOX position. Each shows the chapter if available and the page in the BOOX layout. Both percentages use the displayed page number divided by the total page count on BOOX. Two locations on the same page show the same percentage. Their order follows the exact text positions. The remote section shows the source device and local time of the server update. Bold and **дальше** mark the position further into the book. **Новее** indicates the later update when GO7 observed a page turn to the exact local address and the displayed times differ by at least one minute. Queue timestamps do not determine recency. The dialog flags distinct locations on the same page. An exact match offers only Close.

- Tapping **Удалённый прогресс** (↓ На BOOX) opens the remote location on BOOX, even when earlier or from this BOOX.
- Tapping **Локальный прогресс** (↑ На CrossPoint) replaces the server position with the local position, including a rewind. For an empty record this creates the first entry.
- **Отмена** cancels without changing either location.

The patch rechecks the EPUB and both positions before writing and reads back an explicit upload. A concurrent change can still occur between the final read and write. Avoid simultaneous pushes and compare again after any unconfirmed upload. The ordinary sleep path retains its existing conflict checks.

A comparison, your choice and verification share one temporary connection. Equal positions release it immediately. Android’s 60-second cleanup timer runs from the initial request. If it expires while the dialog is open, choosing a side reconnects and rechecks progress. A pre-existing connection stays on. With Wi-Fi on demand disabled, connect first.

### EPUB identity check

Select binary matching and disable KOReader's built-in automatic sync. GO7 compares the KOSync document ID with KOReader's sampled file fingerprint, calculated using `util.partialMD5` on the open EPUB. It repeats the check at sync boundaries, including before an upload after the server read.

A mismatch or unreadable file cancels the transfer. Manual actions show a warning. Background operations log `EPUB identity blocked` quietly. Back up the EPUB and its entire `.sdr` folder, then verify which book owns the server position before repairing the ID. GO7 never rewrites IDs automatically. This check covers GO7 progress transfers only. Other clients and annotation plugins operate independently.

## Companion 0.8 changes

On battery power, BOOX can suspend the CPU while Wi-Fi is still connecting. Version 0.8 requests a timed Android `PARTIAL_WAKE_LOCK` before starting sleep sync. The screen stays off. This works with both an existing connection and temporary Wi-Fi. The optional **Wi-Fi при засыпании** switch still defaults to off.

Android can disable a cached app’s wake lock. A short-lived foreground service with a silent notification keeps the helper active during sleep sync. The service stops when the operation ends. KOReader asks the companion to release the hold after sync, cancellation, an error or an early wake. The hold covers connection setup, progress verification and any guarded upload. Android receives a 55-second timeout as a fallback. The independent 60-second temporary Wi-Fi cleanup alarm remains in place. Manual sync and automatic pulls do not acquire this hold.

**Upgrading from 0.7 or earlier.** Use the APK and Lua patch from this bundle. Check [releases](https://github.com/Jovialamigo/go7-cover-sync/releases) for signed builds or see the [build instructions](BUILD.md#android-companion) for unreleased changes. An in-place update requires the same signing certificate. Quit KOReader, install the signed APK over the previous release, then replace `2-go7-cover-sync.lua` in the patches directory. To verify both downloads, place the checksum file alongside them and run `shasum -a 256 -c SHA256SUMS`.

**Experimental, device specific.** Designed for ONYX 4.3.1, Android 13 and KOReader v2026.07.1. The companion has a Russian interface. This is an independent project. It uses an ONYX power setting and requires a compatible KOReader build with user patches enabled.

## Install

1. **Back up your reading data.** Save the book's `.sdr` folder, including its position and annotations. Use the same EPUB file and the same CrossPoint account on both devices.
2. In KOReader, open **Tools → Progress sync**. Set the custom server to `https://sync.crosspointreader.com`, sign in, select binary document matching and **turn off built-in automatic sync**. Fully quit KOReader.
3. Install the APK and open **GO7 Cover Sync**. Check for **KOReader проверен** (KOReader signature verified). Enable **Управление из KOReader** (allow control from KOReader). Enable **Wi-Fi по требованию** (Wi-Fi on demand, enabled by default). To connect when closing the cover, turn on **Wi-Fi при засыпании**. For sync on book close enable **Отправлять при закрытии книги**. For optional background pulls, turn on **Автозагрузка при открытии**. If Android blocks the install or the app cannot verify KOReader, stop here.
4. In the BOOX Apps screen, open Freeze Settings and exclude **GO7 Cover Sync** from freezing. In **Settings → Power → Wi-Fi status during sleep**, select **Disconnect**. This setting also applies when upgrading from 0.2.
5. Copy only `2-go7-cover-sync.lua` to `/sdcard/koreader/patches/`. Create the folder if needed. Move any standalone `2-kosync-epub-guard.lua` outside this folder. Move any old `2-go7-sleep-sync.lua`, `go7-cover.test` or `go7-cover.test.used` out of this folder. The files under [tests](tests/) are for development.
6. Connect to Wi-Fi and restart KOReader. Open an EPUB with a known position on CrossPoint. If the other reader has the latest progress, **pull it manually first**. The guarded push needs an existing server position. For a new book, use **Compare progress**, verify the local position and tap **Локальный прогресс** to create the first record.

## Automatic pulls

Open an EPUB or wake the device with the book open. Switching back from another app does not trigger a pull. With Wi-Fi on demand enabled, the reader can temporarily connect to a saved network. Otherwise it uses an already enabled adapter. Connection setup takes up to about 15 seconds. The server request has a separate timeout and can retry once. Errors stay in the local log.

You can start reading immediately. A page turn, closing the book or putting the device to sleep cancels the pending pull. KOReader moves only to a valid text address farther ahead in the same EPUB. It does not automatically apply records from the same device, known stale timestamps or backward moves. New confirmed timestamps are stored per account and document. A legacy document timestamp remains a lower bound until a newer match is confirmed. The first check may have no previous timestamp for comparison.

## Manual sync and gestures

Choose **Pull progress** or **Push progress** in KOReader. The patch waits about 15 seconds for a saved network to connect. The server request has a separate timeout. A temporary connection is released after completion, error or cancellation. A 60-second Android alarm requests shutdown if KOReader fails to finish. Avoid manually changing Wi-Fi in Android during the request.

On-demand pushes check the same starting position as sleep sync. An exact match skips the upload. A conflict or a backward move blocks it. This path sends progress only and bypasses the retry queue, metadata, statistics and annotations. Switching off Wi-Fi on demand restores KOReader’s usual manual commands without this extra push check.

In an open book, go to **Gesture manager → choose a gesture → Device**. Choose **Wifi включить (plugin)** (on), **Wifi выключить (plugin)** (off) or **Wifi переключить (plugin)** (toggle). These actions affect Wi-Fi on the entire device. Existing bindings and quick menu order stay intact. **Сравнить прогресс** remains under **Reader**. For temporary access just use a sync action by itself.

## First sleep check

Enable **Wi-Fi при засыпании** and disable automatic pulls. Save the network, then switch Wi-Fi off. Start with the exact same position on both devices. Keep the book open, close the cover for about 25 seconds, then reopen it. Check that Wi-Fi is off again. In `/sdcard/koreader/patches/go7-cover.log`, look for `ready`, `sleep CPU acquired`, `sleep temporary start`, `already synced` `sleep temporary finish true` and `sleep CPU release true`. The app's **Последний цикл сна** section reports the last switch. Logs can reveal reading times and page numbers. Review them before sharing.

## What happens at sleep

With **Wi-Fi при засыпании** enabled and Wi-Fi off, the helper arms a 60-second cleanup alarm before requesting a connection. KOReader waits about 15 seconds for a saved network and checks the position before any write. Success, conflict, timeout and cancellation all request immediate shutdown of this temporary connection. It is never restored on wake. Optional automatic pulls can request a separate connection. Network requests run in a KOReader subprocess so Android can finish the transition to sleep. A timed-out position check can retry once. Uploads are never retried automatically. Waking early cancels pending work. If a write has already left the device, check CrossPoint before repeating it.

| Situation | Action |
| --- | --- |
| Wi-Fi switched off and sleep Wi-Fi disabled | Skip the request and leave Wi-Fi off |
| Server and local positions match | Skip the duplicate upload and switch Wi-Fi off |
| Local reading advanced and the server still matches the starting position | Push once. Check HTTP 200, the document ID and the server timestamp before switching Wi-Fi off |
| Server moved, local position moved backwards, request failed or upload unconfirmed | Skip unsafe writes. Release temporary Wi-Fi immediately. For a pre-existing connection, schedule shutdown **15 seconds after the attempt ends**. Waking early cancels the timer |
| Library, home screen or ordinary app switch | ONYX manages sleep outside a book. A pending close upload can temporarily connect in the library. Switching apps alone does not enqueue a new position |

The starting position comes from the open book, the last confirmed push or an exact manual pull. The patch compares the document and text position, including the EPUB XPointer. It also runs on power-button sleep and screen timeout. A server check and a write are separate operations. Avoid syncing from two devices simultaneously.

**Wi-Fi switching off does not prove a successful upload.** Look for `sleep verified` after the server readback, or `already synced` if no upload was needed. The timer never retries an upload. If a response was lost, check the server before pushing manually. A missing or incompatible position may require manual intervention.

## Permissions and limits

- KOReader communicates with CrossPoint. The companion receives operation names through an Android content provider. It checks the KOReader package and signing certificate. It requests `ACCESS_WIFI_STATE`, `CHANGE_WIFI_STATE`, `WAKE_LOCK` and `FOREGROUND_SERVICE`. It has no Internet permission, boot receiver or persistent service.
- Wi-Fi changes affect the entire device. The companion temporarily asks ONYX to keep Wi-Fi available while a supported book is open. If KOReader crashes, reopen and close the book normally or reboot. Check Wi-Fi manually if needed. Android may delay the timer in deep sleep.
- [Previous 0.6 device checks](BUILD.md#device-checks-for-06) cover real reads, cancellation and simulated uploads. Other network features such as OPDS and translation keep their existing behavior.

## Remove

Clear any GO7 comparison and Wi-Fi gestures you assigned. Close the book and quit KOReader. Remove `2-go7-cover-sync.lua`, disable control in the companion and uninstall the APK. Leave native Wi-Fi sleep behavior set to Disconnect. Keep the book's metadata intact.

[Lua patch license · AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) · [Android sources](src/) · [Tests](tests/)
