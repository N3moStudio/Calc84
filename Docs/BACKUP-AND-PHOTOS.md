# Restoring memories and keeping their dates

## Which date will I see after a restore?

If you took a photo in February, added it to Calc84 in March and made a backup in December, restoring that backup keeps the photo in February under **Date Captured** and March under **Date Imported**. **Backup created** shows December while you review the backup. Restoring in January leaves those three dates alone. Skipping an exact duplicate keeps the existing copy’s import date.

After the backup opens, look below the filters in **Review Import**. For several backups, check the dates beside the opened files or tap the backup count. During setup, check **Backups to Add**. A numbered backup set has one date for all its parts.

New exports store the creation time inside the encrypted backup catalog. The app displays that instant in local time. A renamed or downloaded copy keeps the same creation time. **Backup date unavailable** means the file contains no usable creation time. You can still open an older supported backup and restore the dates on its items.

## If an import from Photos stops

1. Reopen Calc84 and enter your Library code. If the app lost focus, the calculator protects the Library until you unlock it again.
2. In Library, check how many were saved. Tap **Continue** to copy the remaining items. If you see **Select Photos** or the picker opens, choose just the missing items. A video that was only partly copied starts from its beginning.
3. Check the imported copies before you decide what to do with the originals. A retry offers removal only for eligible originals imported during that attempt. Originals stay in Photos unless you request and approve removal there.

For example, if you selected 100 photos and 40 finished, those 40 stay in the Library. The remaining 60 can resume once the selected items are available. You can also tap **+** to bring in other photos while an earlier selection is unfinished.

The app saves progress on this device after Photos returns the selection. Leaving the picker before then can require a new selection. A force quit stops the current transfer. If Apple Photos cannot supply an original or its identifier, you may need to select it again. Keep originals available until you have checked the copies. The unfinished selection is private to this installation. A backup carries the completed copies only.

If you select an item that was already saved, Calc84 skips the repeat. When Photos supplies no identifier, Calc84 can compare contents with saved copies but cannot identify an unseen photo for you. Choose only the missing originals. If a file ends early, changes during the copy or cannot be verified, the unfinished slot stays open. Uncertain matches stay out of removal requests.

Tap **×** on the unfinished import to stop. **Keep Importing** returns to the saved list. **Stop Import** forgets that selection after confirmation. Copies already saved and the originals in Photos stay in place. An unfinished Files import has a separate retry button.

If the list cannot be read, try **Retry** first. If **Set Aside Unfinished Selection** appears, you can confirm it to start a new selection. Calc84 keeps the damaged list separately on this device. It cannot tell which items are missing from that list. Check the Library before selecting the rest. If the list is temporarily inaccessible or needs a newer format, this build will leave it in place.

## Choose how to save the photo

| Destination | Choose in Save or Share | What happens to the capture time |
| --- | --- | --- |
| iPhone Photos | **Save to Photos** | Calc84 sets the Photos asset's creation date. Live Photos retain their paired video. |
| Dated JPEG for another gallery | **Photo Copies with Capture Date → Save Dated Copies to Files** or **Share Dated Copies** | Each new JPEG still contains the date, UTC offset and milliseconds. This works even if copying resets the file timestamps. |
| Original-quality files | **Save Originals to Files** or **Share / AirDrop Originals** | Original bytes and embedded camera tags stay intact. Calc84 sets available filesystem dates on the staged files, including the Live Photo video. A receiving app can change those file dates. |
| Sharing without date or location | **Share Photo Copies without Metadata** | New JPEG stills omit the original date and GPS. |

Calc84 uses the saved capture time, including adjustments made in Photos before import.
If it is missing, Calc84 looks for the original image or video metadata. Restoring an
exact duplicate can fill a missing date while preserving a date already set in the library.
Files with no recoverable date cannot have their original time reconstructed. The dated
export stops before sharing if a selected photo has no known date.

For a portable JPEG, select still photos or Live Photos together. Choose dated copies,
then transfer them as files. A messaging app that
recompresses photos may discard their dates. Open the details of a transferred
picture and check the capture date. The receiving gallery controls how it sorts
and displays time zones.

Dated copies are re-encoded JPEG stills up to 4096 pixels on the longest edge.
They contain no GPS tags. They use a valid original EXIF offset when available
and otherwise express the known instant in UTC. If only a camera clock reading
exists without an offset, its original time zone is unknown. Calc84 interprets
that reading in local time when reading the file.
Keep the originals for full resolution, motion, camera metadata and video.

The independent recovery tool keeps original bytes and writes the capture time in
`metadata.json` as `captureDateUTC` and `captureDateUnixMs`. Both are null if the
archive has no recorded capture date. `addedDateUTC` gives the Calc84 import time.
When present, `backupCreatedUTC` in `recovery-report.json` gives the separate backup creation time.
The tool uses that as the filesystem timestamp only if no capture date is available.
The JSON file can contain private metadata. Keep it separate from public shares.

Photos creates a new asset when saving a copy. **Date Captured** ordering places it according to its original date; **Recently Added** ordering still treats it as newly saved. The original Photos asset identifier, Recently Added position and membership in Photos albums are not restored. See [Apple's sorting guide](https://support.apple.com/en-ie/guide/iphone/iph2e66e2f2c/ios).

Saved coordinates are retained. New Files imports can read embedded GPS. Missing stored GPS is not explicitly filled during Save to Photos because old manifests cannot distinguish missing metadata from a location the user removed. Original bytes can themselves contain GPS that Photos interprets. **Share Photo Copies without Metadata** intentionally removes metadata and is a different route from Save to Photos; other receiving apps control their own import behavior.

## A file backup and a cloud backup are different

| Backup | Stored form |
| --- | --- |
| Files / connected folder | One portable snapshot containing two authenticated catalogs and encrypted resources, including Recently Deleted. A large manual Files export may be split into numbered parts. |
| MEGA / Koofr | Separate encrypted objects plus versioned recovery catalogs, limited to that provider's eligible items. |

The new portable backup is an indexed `ARITHB03` archive, **not an ordinary ZIP**. It packages encrypted data for convenient copying; the extension is not its security mechanism. Resources use authenticated AES-GCM records, and each snapshot has a separate HKDF-derived catalog key. Either authenticated catalog can recover from damage to the other. Old `C84B0001` and `C84B0002` readers remain available.

Cloud uploads reuse previously verified unchanged objects. New objects are downloaded and checked before the final recovery catalog is published; restoring authenticates the encrypted contents with the recovery key. Previously verified objects can be reused after a size check, so a completed status is not continuous monitoring of remote storage. **Recheck All Remote Files** performs a fresh readback check. Phone deletions do not purge old cloud snapshots.

Cloud catalogs contain an encrypted private index and a visible inventory of opaque object identifiers, lengths and hashes. Providers can see transfer sizes/counts/times, but do not receive plaintext photos or the Calc84 recovery key. Both the `objects/` and `snapshots/` folders are needed for cloud recovery; one catalog alone is not a complete copy.

## Reliability safeguards

**Back up new items** appears in the unlocked Library only when reminders are enabled and an eligible new item lacks checked coverage. A checked Files backup starts a seven-day cooldown. Dismiss the reminder with **×**. New saves record a protected list of included items on this device. Older saves use their date until you make another checked backup.

If you quit during a restore, reopen the source and review it again. An authenticated unlock can distinguish an interrupted copy from a committed library update. The Photos progress row does not track a Files transfer or a cloud upload. A cloud request may finish after locking. Check the provider in Calc84 after unlocking and use **Back Up Now** if needed.

- Keep an independent portable backup outside the app as well as a cloud copy; losing access to one destination should not remove the only recoverable copy.
- Keep the matching recovery key separately. Updating the app does not rotate an existing vault's key. Importing into a new vault uses that vault's key for future backups; older archives still need their original key.
- Use **Check a Backup** or **Test Recovery** to authenticate a saved copy without replacing the current library. A successful copied-file check and an authenticated recovery check are different evidence.
- Automatic connected-folder backups retain seven checked automatic copies, protect manual/pre-existing files and retain extra copies if pruning cannot be verified. They run while the app is open and unlocked; iOS does not guarantee a daily background run.

The user authorized a replacement portable format after the initial reliability pass. It adds catalog redundancy and explicitly confirmed intact-file recovery while retaining established encryption primitives. A damaged media resource still cannot be recreated from missing bytes. Read the [research, new format and validation limits](BACKUP-DESIGN-2026-11-22.md).
