# Calc84

Calc84 combines a scientific calculator with a local encrypted library for photos, videos and files. It runs on iOS 17 or later. The calculator works offline. Optional cloud backups use your MEGA or Koofr account.

**0.17.0 (41) is a review candidate.** This branch uses synthetic data for simulator testing. The current review covers the candidate alone. In-place updates from earlier builds remain unverified for this revision. No public download is offered.

## Before updating

**Back up your library and test the saved file before you update.** In the unlocked library, open **Settings → Backups → Create Backup**. Save the encrypted file outside Calc84, keep its recovery key separately, then use **Check a Backup** on that exact file. Wait for **Recovery test passed**. If the check fails, keep the existing installation and originals while you [check your recovery options](SETUP.md#save-and-check-a-backup).

Keep the same app identity and data container when updating. Do not uninstall Calc84 first.

## Find the right control

| Task | Where to go |
| --- | --- |
| Switch keypads | Tap the calculator icon beside Camera and choose **Basic** or **Scientific**. Calc84 starts in Scientific until you choose a mode, then remembers your choice. |
| Take a photo or video | After setup, tap **Camera** at the top right. Choose Photo or Video and press the shutter. Stop saves a video and keeps Camera open. Done returns to the calculator. [How private capture works](Docs/QUICK-CAMERA.md) |
| Correct a calculation | Select digits in the display and enter their replacement. Open History to reuse a result. |
| Change the look | Tap the gear beside History and choose **Appearance**. Pick Dark, Light or System. Dark is the default. |
| Browse photos and videos | Open the three-line menu to filter or sort. Tap the active Library tab to step back one filter. Switching to Search or Albums and back keeps your place. Choose All to reset. |
| Organize your library | Select items to add albums and tags. Open Albums → Utilities for automatic groups. Drag the handle on the right edge of the Library to browse by month and year. |
| Manage hidden previews | Open **Settings → Hide Preview**. Use **Show Temporarily** to uncover previews or just skip prompts until a timer ends or you leave the app. Choose **End Now** to cover them sooner. |
| View or edit a snap | Swipe down to return, or swipe up for Details. The title uses capture time and an approximate nearby town when available. Details keeps the original import date separate. |
| Review locks | A padlock means Photo Lock. A crossed-out cloud means Cloud Lock. An outline shield means one provider is excluded. Select a mix to see exactly what can be deleted and review the locked items. |
| Correct a capture date | Open item details and choose **Edit Date & Location**. Save to Photos uses the saved date when available. The original file keeps its embedded tags. |
| Bring in files | In Library, tap **+ → Import from Files → Choose Files**, review the selection and tap **Add to Library**. |
| Check an archive | Open **Settings → Backups → Check a Backup**. Use the key originally saved for that archive. |
| Review protection | **Backups → Backup Status** shows checked, pending, failed and unprotected items. Enable the optional cloud check before deleting imported Photos originals here. |
| Restore selected items | Under **Cloud Copies**, choose the provider, then **Restore Items or Test Recovery**. Choose a snapshot and verify its key. |
| Move to another iPhone | **Backups → Transfer to iPhone** prepares a full encrypted archive for the share sheet. Use AirDrop and transfer the key separately. |
| Review storage | Open **Largest Items** or **Storage Optimizer**. Estimate remaining space and review exact copies before choosing what to remove. |
| Review privacy and notices | Open **Settings → About** in the unlocked library. |

See [setup and recovery](SETUP.md), [the source map](Docs/PROJECT-MAP.md), [design notes](DESIGN.md) and [the feature map](Docs/SETTINGS-FEATURE-MAP.md).

## Know what leaves your phone

| Destination | Contents |
| --- | --- |
| Local library | Encrypted originals and metadata in app storage |
| Files, a connected folder or an iPhone transfer | One full encrypted archive, including Recently Deleted and items excluded from cloud uploads |
| MEGA or Koofr | Encrypted objects and a recovery catalog for that account's eligible items only |
| Photos and file exports | Ordinary copies that may include dates and GPS. Use a metadata-free copy when needed. |

Each provider starts with an empty manual selection. Check the account, review exclusions and approve it before uploading. **Never Upload** blocks future uploads for those item identities. It cannot remove earlier backups or detect every reimported copy. Automatic jobs require the app to be open and unlocked. Cloud backups are one-way snapshots.

A checked save to Files can still be local to the phone. Verify recovery from an independent copy before uninstalling, changing signing identity or deleting originals. [Learn how dates and formats work](Docs/BACKUP-AND-PHOTOS.md) and [review security limits](SECURITY.md).

## Build and test

Use [the build guide](Docs/BUILDING.md) and [phone checks](DEVICE-CHECKS.md). Native testing, a private device build, package inspection, real provider transfers and phone acceptance are separate checks. [Test status](PROJECT_STATUS.md) distinguishes the previous revision's evidence from the candidate. Use synthetic media only in GitHub testing.

[Report an issue](https://github.com/N3moStudio/Calc84/issues) without attaching personal media, private logs, archives, keys or passwords. See [changes](CHANGELOG.md) and [contributing](CONTRIBUTING.md).

## Source and credit

Calc84 is **source-available**. Under the [Calc84 Source License 1.0](LICENSE), you may use, study, edit, fork and redistribute covered work for free. Keep the license, notices and credits. You cannot sell it or charge for access, including modified copies, subscriptions and paid bundles. Suggested credit is **“Based on Calc84 by N3mo Studio.”**

Material released under [MIT through ad8af8d](Docs/LEGACY-MIT-LICENSE.txt) retains its MIT permissions, including commercial redistribution with the required notices. Website materials, brand artwork, Native Settings Kit and third-party components have separate terms. See [credits and scope](NOTICE.md).
