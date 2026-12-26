# Calc84 acceptance checks

**0.16.0 (36) · review candidate**

This is a test plan. Record results per device, runtime, revision and build. Mark unrun checks explicitly. Do not install a review candidate over a personal library or use real media, credentials or keys in evidence. Keep the earlier [version-specific procedures](https://github.com/N3moStudio/Calc84/blob/5774c88f0d419d297ff7fed1351ef5e71911f598/DEVICE-CHECKS.md) as historical reference only.

## Prepare two installations

1. Use a clean simulator or spare device and a second disposable installation of the preceding build. Keep installations isolated. Verify the Home Screen, icon, permission prompts, About and installed executable use Calc84 on the candidate.
2. In the older build, seed disposable stills, a video, paired Live Photo, document, exact duplicate, album, favorite, metadata edit, cloud exclusion and a Recently Deleted item. Set a nondefault theme and record access preferences. Keep a protected manifest of counts, file hashes, dates, offsets, albums and selections. Create an external encrypted backup and check recovery before upgrading.
3. Upgrade that installation in place using the same identity and data container. Never uninstall first. Check locked launch, prior code, decryption, media playback, original bytes, album membership, metadata, preferences, legacy appearance migration and recovery with the earlier backup. Stop on any discrepancy. Preserve the original and copies before investigating.
4. Repeat fresh setup on the clean device. Verify **160160** cannot open setup. Tap **AC** and hold **=** for half a second. Exercise cancellation, invalid confirmation and incompatible code lengths, then confirm the generated key and choose a new code. Keep the key and code off screen recordings, out of logs and separate from backups.

## Calculator, entry and privacy

- Launch offline. Repeat integer and fractional arithmetic, negative numbers, percentage, operator changes, chained operations, repeated equals, long inputs, rounding, decimal point and comma locales, divide by zero and clearing an error. Check readability, edge keys, feedback and accidental double taps.
- Tap **=**, release before half a second, then hold with fresh digits. An evaluated answer must never unlock. Exercise incorrect entries and cooldown, a valid code, lock, auto-lock, app switching, relaunch, interruption and return. Check that the app switcher, permission prompts, previews and notifications do not reveal library content.
- In **Settings → Privacy & Access**, change the calculator code, cancel once and then complete it. Check the new code after relaunch. Test recovery with right and wrong keys. Test **Erase and Start Over** only in a disposable installation after verifying a separate backup. Cancel once and confirm no changes.

## Library, imports and recovery from errors

- Open **+ → Photos & Videos**. Exercise denied, limited and full Photos access, offline iCloud assets, cancellation, duplicates, multiple files and a Live Photo with a missing resource. Confirm successful imports before offering any original removal. Cancel the system deletion prompt. Check that failed or changed originals remain.
- Open **+ → Import from Files → Choose Files**. Choose local, cloud-only, offline, empty, unavailable and mixed file selections. Review and tap **Add to Library**. The picker stages copies and leaves provider originals in place. Exercise folder selection, revoked access, an unavailable bookmark, skipped links and packages, and cancellation. For transfers that offer recoverable trash, verify it is optional and excludes changed or incomplete originals.
- Interrupt a large import with lock, backgrounding, loss of access, low space and termination. Check restart, incomplete writes, temporary-file cleanup, retry and duplicate handling. Confirm existing originals remain decryptable.
- Use **Sort Snaps**, date navigation, empty search, filters and smart albums. Long-press a snap or use VoiceOver **Select Snap**. Test multi-selection, deselect, cancel, favorite, album membership, tags, album menu, cover, pin, delete, restore and permanent deletion of a disposable copy. Check date edits and filtering after relaunch.
- Open a photo, video, Live Photo and document. Check details, zoom, playback, scrubbing, dismiss gestures, rotation and return to the same grid position. Use **Save or Share** for original files, dated JPEGs and metadata-free copies. Compare bytes for originals. Compare dates, UTC offsets, precision and GPS removal for converted copies. Confirm **Save to Photos** restores the capture date by sorting Photos by **Date Captured**. Check pairing and missing dates separately.

## Backups and transfer

1. In **Settings → Backups**, choose **Create Backup**, save to external Files and wait for provider completion. Use **Check a Backup** with correct and wrong keys. Check renamed files, truncated copies, damaged catalogs and corrupt media. Preserve the good archive throughout.
2. Test both historical suffixes from [the compatibility inventory](Docs/BRANDING.md) and the new `.calc84backup` path using disposable copies. Require successful in-app and [offline recovery](Docs/BUILDING.md#recover-without-the-app) round trips before approving the new export default. Compare original bytes and metadata. Test explicit partial recovery separately and record anything missing.
3. Select **Import Backup → Choose Backup Files**, enter the original recovery key and tap **Review Backup**. Cancel once and recheck the current library. **Add to Library** merges eligible active items from the review and skips exact duplicates. Verify exclusions, new encryption and preservation of existing items. Repeat from **+ → From a Backup**. Check a previously staged incoming copy after upgrade. Use the in-app picker for new archives.
4. Restore to an empty installation, confirm a fresh key and new code, then test a new backup with the new key. Verify that the original backup still needs its own key. Test **Transfer to iPhone** with two spare devices and send the key separately.
5. Exercise **Connected Folder**, revoked access, changed folders, failed writes, low space, automatic daily backup, seven-copy retention, manual copies, reminders and **Backup Status**. Verify unsuccessful attempts never displace the last checked copy. Check before and after restoring access.
6. For each approved provider, use a dedicated test account only outside public review workflows. Follow [cloud test limits](Docs/CLOUD-TESTS.md). Try **Test Connection**, approval, pause, manual selection, **Never Upload**, automatic eligible backups, network interruptions, conflicts, retry, disconnect and account changes. Check remote bytes, incremental reuse, catalog publication and **Recheck All Remote Files**. Test the optional deletion guard with an unavailable destination.
7. Under **Cloud Copies → Restore Items or Test Recovery**, verify a snapshot without importing. Test wrong keys, missing objects, an older snapshot, selection of individual items and albums, and recovery to a new library. Compare hashes and metadata. Report provider availability separately from simulator and loopback success.

## Settings, accessibility and performance

- Open **Settings → Make it yours**. Try all seven themes and the system appearance modes. Check Bloom on a fresh installation and persistence after relaunch. Exercise native Back and edge swipe. Inspect Largest Items, Storage Optimizer, exact copies, indexing, backup help, privacy, source link and offline licenses under About. Confirm duplicate removal requires explicit review.
- On the oldest supported and latest installed iOS versions, use a small and a large iPhone and a supported iPad. Check portrait and both landscape orientations, keyboard and hardware keyboard, standard and enlarged text, long labels, VoiceOver order and actions, contrast, touch targets, Reduce Motion, Reduce Transparency, safe areas and clipping.
- With identical synthetic libraries, compare cold launch, sustained scrolling, long videos, indexing, memory pressure, peak memory, background work and idle activity against the previous build. Record metric, method and device. Separate simulated conditions from physical thermal, battery, AirDrop, signing, permission, provider and LiveContainer checks.

Keep reproduction steps, exact observed results, retries and any unresolved defects with the [review record](PROJECT_STATUS.md). Use sanitized captures only. A blocked check remains unverified.
