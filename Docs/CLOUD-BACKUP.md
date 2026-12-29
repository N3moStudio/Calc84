# Your cloud, your choices

Open **Settings → Cloud Copies → MEGA or Koofr**. The two providers have
independent selections, automatic settings, and Never Upload lists.

After signing in, review the upload mode, selected items and **Never Upload**
list. Tap **Allow Backups** and check the account address and item count.
Automatic backup can start as soon as you confirm. Manual mode waits for
**Back Up**. Cancel keeps uploads paused and leaves recovery available.
Approvals stay in the device Keychain for this sign-in and library. Sign in
again, switch libraries, or upgrade from an older connection without an
approval and you will be asked to confirm before uploading.

| Mode | Included in the next backup |
| --- | --- |
| Manual selection (default) | Only items you chose, excluding blocked items |
| Automatic · all eligible | All active items, including new imports, excluding blocked items |
| Never Upload | Always excluded for that provider, in either mode |

In manual mode, tap **Choose Items**, select or drag across thumbnails, and tap
**Save**. Then tap **Back Up to…**. Choosing items alone does not start a manual
upload. Automatic mode queues a backup after changes while the app stays open and
unlocked. After approval, automatic jobs also run on the next unlock or change.
Cellular data is enabled by default for new preferences and
an existing explicit opt-out is preserved. Turn it off under Cloud Copies for Wi-Fi only.

**Never Upload** uses the same selection grid. Checked items are blocked. Blocking
removes them from manual selection. Unblocking in automatic mode makes them
eligible again; in manual mode they must be selected again. Choices take effect
on Save. Controls are disabled during a transfer—pause it before changing them.

Manage these choices in each provider's Choose Items and Never Upload screens. Newly imported duplicate
copies have new identities; a block applies to the existing library item, not to
all future files with similar content or names.

## What leaves the phone

The cloud stores separate encrypted objects and recovery catalogs, rather than
one portable `.calc84backup` file. [Archive formats, restored dates and safeguards](BACKUP-AND-PHOTOS.md).

Only eligible originals and their own thumbnails/Live Photo companions go into a
provider’s snapshot. Its encrypted catalog excludes other items’ filenames,
metadata, and selection rules. Recently Deleted is excluded from new cloud
snapshots. The cloud service can observe object sizes, counts, and transfer times.

The app verifies new encrypted objects by downloading them again and publishes
the recovery catalog last. Completed objects can be reused after interruption.
**Recheck All Remote Files** checks the current eligible set again. The status
records the last completed selection; it is not continuous remote monitoring.

**Blocking or deleting locally never purges older cloud backups.** Old catalogs
and encrypted objects remain in your account, including completed objects from
an interrupted upload. To remove old copies, manage them in the provider directly;
deleting shared objects may break older snapshots. Files backups always remain
full snapshots and are independent of MEGA/Koofr exclusions.

## Check protection before removing originals

Open **Settings → Backups → Backup Status** and tap a count to review items.
Protected means a checked original in an approved cloud account or a current
checked Files backup. This status records the last check. Files can serve a
local cache, an account can change, and later metadata edits can require a new
backup. Use **Recheck All Remote Files** to read the current eligible set again.

**Require Cloud Backup Before Deletion** starts off. When enabled, Calc84
requires a fresh check covering the entire Photos import in one approved
MEGA or Koofr account. Review the destination before confirming. In manual
mode this can add the imported items to the saved selection. Never Upload
blocks stay in effect. Without a successful check, keep the originals.
Removing them still requires your confirmation and the iOS Photos prompt.

## Resume a large backup

Switching away, opening the app switcher or locking the screen locks the
library and cancels direct transfers. A request that already reached the
provider can finish. Swiping Calc84 away stops the app until you open it
again. Your phone keeps the originals, and earlier recovery points remain
available.

Open Calc84 and unlock the library. For a manual transfer, tap **Back Up Now**.
Approved automatic transfers are scheduled after unlock when Calc84 is active
and idle. Low Power Mode, high device temperature and pending import reviews
can defer them. Keep the app open until it confirms the transfer.

Calc84 checks what arrived. For new encrypted objects larger than 16 MiB,
it checks completed parts and sends missing or damaged parts. The current
part can start over. Checking an older whole object can require space for a
full download.

If the provider accepted a recovery catalog just before a disconnect, the
next attempt can verify the same recovery point. It checks the account,
library, selection, item details, uploaded objects and exact catalog bytes.
A changed selection or another account starts a separate backup. A partial
upload alone never counts as a checked backup.

**Save to Files** uses a different path. An explicit file export can continue
after you switch apps if iOS grants time. Force quitting ends that work.
After a file reaches a provider such as iCloud Drive, check its sync status
in Files. Use **Check a Backup** on the saved copy before relying on it.

Keep the complete provider folder, including files ending in `.part-0`,
`.part-1` and so on. Cloud catalogs that reference parts use version 3.
Use this branch's app or [recovery tool](../Scripts/recover.py) for those
catalogs. Older catalogs remain readable. Portable Files backups retain
their existing format.

## Connect an account

- **MEGA** uses the official SDK 10.20.0. Supply your own developer app key from [MEGA](https://mega.nz/sdk), your sign-in, and a two-factor code if required. Never enter a recovery key in the app key field. The session stays in the device Keychain. Transfer allowances can delay upload verification or recovery.
- **Koofr** uses [WebDAV](https://koofr.eu/help/koofr_with_webdav/how-do-i-connect-a-service-to-koofr-through-webdav/) over HTTPS. Enter your email and generate an [app password for Calc84](https://koofr.eu/help/linking-koofr-with-desktops/how-to-generate-an-application-specific-password-in-koofr/). Koofr starts in manual mode with no items selected. Sign in to Koofr periodically and watch for [inactivity notices](https://koofr.eu/help/privacy-and-safety-on-koofr/i-received-an-email-your-account-will-be-removed-due-to-inactivity-what-does-it-mean/).
- **iCloud Drive & Files** connects a private folder for full encrypted archives. Google Drive and OneDrive can also appear in [Files](https://support.apple.com/en-us/102238) after you install their apps and sign in. Some providers allow single-file saves only. Use **Backups → Create Backup** in that case. Files can read a cached copy before remote upload finishes. Open the copy on another device and use **Check a Backup** to verify recovery.

After approval, **Test Connection** asks you to confirm the account. It sends
an encrypted sample, reads it back, decrypts it and attempts to remove only
that sample. No library items are used. [Test details and limitations](CLOUD-TESTS.md).

The IPA contains no shared credentials or developer recovery key. Connecting the
same provider to another account resets local upload receipts and approval. Provider choices
belong to the encrypted library; disconnecting does not erase the choices or
remote backups. No storage quotas are pooled and there is no two-way phone sync.

## Recovery

To add part of a snapshot to an open library, choose **Restore Items or Test
Recovery → Find Backups**, pick the snapshot and enter its original recovery
key. Tap **Choose Items to Restore**, choose albums or individual items and
confirm **Add to Library**. Calc84 reads the encrypted catalog, then downloads
only the chosen originals, their thumbnails and paired videos. Exact matches
can merge album memberships and tags. The destination keeps its key. Its
approved automatic backups can include the newly restored items.

**Test Recovery** downloads and authenticates a snapshot without replacing
your library. New-library setup requires an empty installation, the source
recovery key, and saving/confirming a new destination recovery key. A selected-items
snapshot supplies only its selected items. These are re-encrypted under
the new destination key; future exports require that new key. Existing libraries
are never rotated by updating. New cloud/Files setup starts manual/empty for
uploads and preserves source Never Upload blocks. Old archives retain their keys.

For a nearby iPhone, open **Settings → Backups → Transfer to iPhone**.
Prepare the archive, choose AirDrop and verify the recipient. This is a full
encrypted Files backup. It includes Recently Deleted and items you excluded
from cloud uploads. Save it on the receiving phone and use **Check a Backup**
with the original key before removing anything from the sending phone.
Share the key separately. Completing the share alone does not verify recovery.

The included offline recovery tool also accepts `.c84cloud` catalogs after you
download the complete provider folder with both `objects/` and `snapshots/` intact.
See [the recovery commands](BUILDING.md#recover-without-the-app).
