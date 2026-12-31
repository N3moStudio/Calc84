# Get started with Calc84

## Open your library

On a fresh installation, tap **AC** to clear the display and hold **= for half a second**. Save the generated recovery key somewhere separate from the app, confirm its last eight characters, and choose your own 6–12 digit calculator code.

In Basic or Scientific, tap **AC**, enter your code using the number keys and hold **=** for half a second. The digits clear while Calc84 checks your code. A short press evaluates the number. Holding an already evaluated result cannot unlock the library. Retype the code. The former shared code no longer works, including on installations that once opted in. With a clear display, holding **=** opens recovery for an existing library. Recovery requires its recovery key or legacy password and a new personal code.

## Before updating

[Save and check a fresh backup](#save-and-check-a-backup) outside the app before updating. Keep the recovery key separately. If the check fails, keep the existing installation and your originals until you can verify the backup.

Update in place using the same app identity and data container. Do not uninstall first. If access is lost, recovery requires the matching recovery key. Erase and Start Over is a separately confirmed destructive action. It does not recover forgotten keys or old photos.

If your previous installation only opens with the former shared code, set a working personal code there before updating. Lock and test it first. Keep the original installation if you cannot unlock it.

## Replace a lost recovery key while you can still unlock

Open **Settings → Privacy & Access → Replace Recovery Key**. Save the new key separately, confirm its last eight characters and enter your personal calculator code. Choose a private folder outside Calc84. For an offline copy, choose On My iPhone. Leave the app open while it tests a restore and checks the saved file. A cancelled operation can leave an additional backup in Files. Keep its key, too.

Every earlier backup still needs its original key. Replacement changes the key protecting the current library and future backups. It does not revoke copies already held by someone else or recover missing files. The original password-only library format does not support this in-place change.

## Add photos, videos and files

For photos and videos, open **+ → Photos & Videos**. For a document, open **+ → Import from Files → Choose Files**, select it in Files, review its name and tap **Add to Library**. If the document is online, first download it to a folder you can open in Files.

If you leave during a Photos import, unlock Library again. Check the saved count, then tap **Continue** or **Select Photos**. If you leave before Calc84 records the selection, you may need to choose the photos again. A partly copied movie restarts from the beginning. [How to recover or stop an import](Docs/BACKUP-AND-PHOTOS.md#if-an-import-from-photos-stops)

After successful import, keeping originals is always an option. Removing an original requires verification.

- Photos uses the system deletion confirmation. Changed, inaccessible or incomplete originals stay. iCloud Photos can synchronize removal across devices.
- The standard Files picker imports copies and leaves originals in place. If a route with original access offers Trash, it requires your confirmation and skips unsupported or changed originals.
- Failed imports are never included in removal. Folder import skips hidden files, symbolic links and packages.

## Save and check a backup

1. Open **Settings → Backups → Create Backup**. Choose **Recovery Key** or **File Password**. A file password applies only to this backup and cannot be reset. Keep it separately. Your library key stays the same.
2. Save the backup outside Calc84, for example in your own Files folder. If the finished archive exceeds 4 GB, you can save all the numbered parts in one folder or choose **Keep One File**. All parts use the same password or recovery key.
3. Open **Check a Backup**. Select the file or all parts of one backup and enter the password or key used when saving it. This checks restoration without importing into your library.
4. Wait for your Files provider to finish uploading. A successful local save is not proof of a completed cloud upload.

The indexed archive stores encrypted resources with two authenticated recovery catalogs. You need the complete file or set of parts and its original password or key after deleting the app. Earlier backup formats remain readable. See [the compatibility list](Docs/BRANDING.md) and [backup design](Docs/BACKUP-DESIGN-2026-11-22.md).

**Connected Folder → Automatic Daily Backup** can save changed libraries while the app is open and unlocked. It keeps seven tracked, checked automatic copies and protects manual/pre-existing copies. It depends on app availability. iOS decides when suspended apps can run. Private backup reminders are on by default and stay inside the unlocked library.

## Import another backup

Open **Settings → Backups → Import Backup** or **+ → From a Backup**. Tap **Choose Backup Files** and select one or more backups. Include every part of each split backup. On a new installation, use **Start from Existing Backups**.

For example, if you selected parts 1 and 3, tap **Add Missing Parts** and choose part 2. A complete set appears as one backup with its part count. You only enter the password for that set once.

Enter the original password or key for each backup. For several backups, **Paste List** accepts one entry per line. **Automatic** checks them on this device. Tap it to choose which files to try first. Retry an unopened file or use **Skip** to continue with the others. A canceled picker or wrong password leaves earlier verified selections ready. Tap **Review Backup** before importing.

Locking Calc84 or leaving the app clears the temporary review. After an interruption, open the source files again and review the selection. Keep the files until you have verified the result.

Review all active items by date. Photos, Videos and Favs only change what is visible. The import count includes selected items outside the current filter. **Skip exact duplicates** keeps the existing local copy or one copy across the selected backups. The local copy never counts as a new import. A match in Recently Deleted stays there. To choose extra copies, turn off skipping and tap the specific thumbnails. Turning off the switch alone adds nothing.

Tap **Import** with the selected count. The batch is added under your current key. Existing content stays in place. Source Never Upload exclusions carry over. Creating a new library from backups is separate. It requires a new key and personal code.

**Start from Existing Backups** keeps separate copies saved in a single backup, including their own dates, tags, albums and locks. Across backups, Calc84 matches identical media one copy at a time. For example, if one backup has the original and a later backup has the original plus a duplicate, selecting both restores two snaps. An item in Recently Deleted stays separate from an active copy.

If a new-format backup is damaged, **Recover Intact Files** checks for whole authenticated originals. Re-enter the source key and review the counts before choosing **Import Intact Items**. This is explicitly partial recovery. Missing or damaged media cannot be recreated. The source backup stays unchanged. If an intact spare catalog restores the whole library, create a fresh backup afterward.

Removing a copy received by an older version leaves the original in Files. If Files cannot grant access to an online archive, download a local copy and select it from inside Calc84. Use **Connected Folder** to choose a persistent backup location.

## Cloud copies

With a provider approved for backup, a white dot means there is no verified copy on an approved account. A spinner marks the current transfer. A verified copy on at least one approved account has no marker. Without an approved account all markers are hidden. Check item details for each provider’s status and Never Upload setting.

Open **Settings → Cloud Copies**, choose MEGA or Koofr, and configure manual selection or automatic eligible items. **Never Upload** excludes selected items for that provider. Sign in, review the account and choose **Allow Backups** before uploading. See [the cloud guide](Docs/CLOUD-BACKUP.md).

**iCloud Drive & Files** saves the entire encrypted library, including Recently Deleted. Provider exclusions do not apply to these archives.

Cloud storage holds separate encrypted objects and versioned catalogs. Keep both objects and catalogs. New uploads are checked before the catalog is published. Previously verified objects can be reused after a size check. **Recheck All Remote Files** checks their bytes again. **Test Recovery** verifies that a snapshot can restore. An independent portable copy protects against losing access to the cloud account.

## Return an original to Photos

Use **Save to Photos**. Calc84 supplies the stored capture date or reads the original EXIF or QuickTime date when available. Select **Date Captured** in Photos to sort by this date. **Recently Added** still shows a newly saved asset.

For dated copies in other photo apps, select photos and open **Save or Share → Photo Copies with Capture Date → Save Dated Copies to Files**. Transfer the JPEGs as files to preserve their tags. These copies include the time offset, omit GPS and turn Live Photos into stills up to 4096 pixels. Keep the originals too. [Export options and limits](Docs/BACKUP-AND-PHOTOS.md).

## Find settings and organize

Open the three-line menu in Library to filter or sort. Choosing Photos and then Videos adds two steps. Tap the active Library tab once for Photos and again for All. Choose **All** in the menu to clear every step at once. Visiting Search or Collections and returning keeps your filter. Locking ends the session.

- Start at the newest end of the Library. Scroll toward older snaps to reveal **Years · Months · All**. Tap the small Library icon to expand the dock again.
- Hold a snap to select it. Use **Share**, **Albums & Tags**, or **Delete**. Choose more snaps to apply the same edits to all of them.
- In **Albums & Tags**, tap a saved tag or type one and press Return. Typing `Lake Trip` creates or reuses `lake-trip`. Tap × on a tag to remove it from the selection. Expand **Albums** to change album membership. The checkmark saves the draft. The × in the top corner discards it.
- **Collections → Albums & Folders** opens the directory. Tap **+** there to create an album or folder. Tap the Utilities heading to see the full list or its arrow to collapse the preview.
- **Settings → Appearance** offers Dark, Light and System. Dark is the default.
- **Settings → Camera Saves** shows progress after you unlock. New camera shots start with Cloud Lock and hidden previews. See the [camera guide](Docs/QUICK-CAMERA.md) for interruptions and recovery.
- Privacy & Access contains Change Calculator Code and Photo Indexing. Indexing runs locally after import. Busy state, Low Power Mode, heat and inactivity defer work.
- Backups contains Create, Import, Check, Connected Folder, Backup Status and private reminders. Backup Help includes recovery-key guidance.
- **Settings → About** shows the installed version. **Third-party notices** includes Calc84 credits, license terms and earlier notices for offline reading.

- **Backups → Backup Status** shows which originals have a checked copy. Turn on **Require Cloud Backup Before Deletion** to require a fresh provider check before offering to remove eligible Photos originals. The option starts off.

Check [current test coverage](PROJECT_STATUS.md) before relying on a new build. Use a separate disposable library for device acceptance.
