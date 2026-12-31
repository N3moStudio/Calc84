# Native Settings Kit adoption - Calc84
## Build 42 · Studio appearance and Settings

| Location | Behavior and owner |
| --- | --- |
| Calculator → Camera | Ask for camera and microphone access in sequence. Use the microphone only for Video. Tap a zoom stop, pinch or drag the dial. Stop keeps the camera open. Done closes while the app finishes any accepted capture. Only a fresh code entry authorizes transfer to the library. |
| Settings → Camera Saves | Show counts for checked and pending captures with retry. Interrupted recordings may lack a playable fragment. Backup Status reports verified copies separately. The Cloud Lock shortcut opens the existing upload exclusions. In-app captures start with previews hidden and cloud uploads excluded. |
| Calculator → Settings → Appearance | Only Appearance and app version are in the compact sheet. Open Appearance at full height to adjust display mode, interface size, app icon and the camera button. The camera icon changes both keypads. No private controls or account details. |
| Lock Screen → Calc84 → Camera | Add the small circular widget, then tap it while customizing the Lock Screen to choose its icon. This choice is per widget. The separate Camera control on iOS 18 and later uses the system symbol. Device authentication precedes capture. Neither shortcut shows a library or starts recording. |
| Settings search | Backups contains an inline Backup Reminders switch and links to Backup Help. Never Upload appears under Cloud Backups. Forgot Code leads to Code & Recovery. Recovery Guide is under About. |
| Collections → Settings | Appearance first, followed by Backup & restore, Privacy, Library and Help. Cloud Backups names MEGA and Koofr. Code & Recovery opens the calculator code, replacement key and emergency Double Equals. Photo Indexing opens directly and is searchable as OCR. Search matches only fixed destination names, display modes and related terms, including provider names and recovery actions. The existing Lock & Return action stays available. |
| Appearance → Interface size | Seven levels saved in the app’s personal.studio.interfaceSize.v1 key. A drag previews the size name and applies the layout when released. Ultra compact is the initial value. Reset to Standard only changes size. |
| Appearance → App Icon | The first row shows the selected icon and opens the icon picker. Follow it with miniature Display mode previews and the size slider. Put size above stacked controls at accessibility sizes. The arithmetic preview has been removed. Division is primary. Folded 84, Four Keys, C Equals, Twin Bars, Split 84 and Original 84 are alternate icons. Both the calculator and Library route use the system selection. |
| Appearance → Display mode | Use black and white for the controls in every mode. Ordinary media keeps its color. Dark is the default. System follows iOS. Light and Dark are fixed. Old color choices fall back to Dark without changing icon or size. No separate appearance reset. |
| Viewer → Show Details | Tap the info button or swipe up to lift a half sheet. Expand for all the controls. Show capture time in the title, never import time. Keep the read-only import date in Details. Tap a tag to edit the current visible snap. Keep backup status inline, provider choices under Backup Status, and confirmation before clearing exclusions. Sliders open the capture date and location editor. Lock & Return stays in Snap Options. The filmstrip follows the same permissions as the Library. A single approval never reveals a thumbnail. Only an explicit temporary preview grant can uncover it. |
| Library → Collections → Search | Give Search its own native tab role. Switching tabs retains filters and album navigation. On a submitted search, named album matches appear above Snaps when space permits. Only uncovered matches can contribute a cover or an album result. Tapping the active Library tab steps back one filter. Tapping the active Collections tab returns to its root. Keep Lock immediately left of Filter. The wide portrait iPhone dock on iOS 26 has + next to Search. Use that position at accessibility sizes too, with the header actions on their own line. Keep + at the top for narrow and landscape layouts. |
| Library → + → Photos & Videos | VaultModel and PhotoImportQueue keep encrypted progress on this device. Leaving the app locks the Library. Continue uses available originals. Select Photos opens the picker when access is needed. The × asks before stopping and keeps completed copies. A confirmed damaged list can be set aside. Files has an independent retry. An explicit + can add other items while earlier work is unfinished. Deletion always requires a fresh review. A picker-only stream must match its reported length and the verified saved copy. A new selection waits for prior operations in the same unlocked session. Unidentified substitutions cannot supply removal candidates. |
| Library → + → From a Backup → Review Backup | Show Backup created for an authenticated file. For several files, show each date in the ready list and the backup menu. First-time setup shows the same date. Leave missing dates unavailable. Each snap retains its original Imported and Date Taken values. Albums, folders & tags previews the whole selection. The sheet and the import controls use the same skipped-copy count. Done returns to the selection. Hide the row when there are no visible changes. Keep Cancel Review beside the primary action, stacking them at large text sizes or narrow widths. Cancel Review returns to the file chooser. Close exits the import flow. |
| Library → Select → Albums & Tags | Expand Albums for destinations. Tapping a saved tag adds it to Current Tags. Type a tag and press Return to reuse or add it. A tag’s × removes it from the selection. Save the draft once or cancel. Never infer membership, tag names or counts from a covered snap. |
| Library → Select | Start a selection with Select or a long press. Use five columns in Library, three in albums and Search, and two at accessibility sizes. Show month headings and a live scrubber. Filter and Sort remains beside Select. |
| Collections → Albums & Folders | The heading above the permanent row of top-level albums and folders opens the directory. Swipe back from a folder or the directory. The + menu here creates an album or folder. Offer Album Cover, List View, sort by date created, date modified, name or custom order, and filters for albums or folders. Show saved pins first. Mark pinned names in the full cover grid and List View. Keep the Pinned strip free of redundant symbols. Folder deletion preserves albums and snaps. Full encrypted backups retain empty folders. |
| Collections → personal album | A scrolling cover uses the same protected previews as the album tile. The gear opens cover and pin settings. The plus picks existing snaps for the album. |
| Collections → Albums & Folders → + → New Album | Save an empty album in encrypted album preferences. Full setup restores empty albums. Selected imports and cloud copies include only albums linked to included items. Creating an album cannot replace an existing album, pin or cover. Hold a personal album or tap its gear inside the album to change pin and cover. Automatic shows the first four additions in reading order. When addition history is unavailable, use import dates. One Photo fills the cover. Four Photos uses exactly four selections in tap order. A numbered preview follows the selection. Deselecting one moves the others up. Cancel discards pending changes. Preserve old custom covers and concealment. |
| Collections → Utilities | Tap the heading to see counts. Hidden and Recently Deleted use locks. Edit, drag, then confirm to save the order. The separate chevron collapses the shortcuts. Keep Favorites, Hidden, Recently Deleted, Captured by Me, Unprotected, Videos, Screenshots and On This Day. Only a camera receipt or restored marker puts an item in Captured by Me. It and Unprotected retain covers. Media groups skip hidden items. |
| Library → select snaps → Add to Album | Choose several albums, type a new name or expand Tags to reuse existing labels and type new ones. One Add or Remove action applies to every selected snap and keeps the original in Library. Only active originals with visible previews supply suggestions. Covered and mixed selections show no membership or tag counts. |
| Settings → Hide Preview | Open on Visible and choose Hidden to manage covered previews. Show Temporarily offers Show previews or Skip prompts only for 5 minutes, 15 minutes, 1 hour, this session, or until a date and time. End Now, interruption, lock and expiry restore covers. Neither choice edits stored flags or backup settings. A manual reveal can opt into all previews for this session. |
| Library → monthly grid | Show month and year in the grid. Drag the right edge scrubber to see the current month and year. Concealed items never supply dates. Filter and Sort keeps Date Captured, Date Imported, Newest First, Oldest First and Not in an Album together. |
| Calculator → mode | Open the glass panel below the mode button. All four toolbar buttons keep their positions. Mark the selected mode and angle unit here. Calculator Settings keeps Appearance and version only. Basic and Scientific accept the same code and deliberate hold on Equals. |
| Settings → Photo Lock | Select unlocked or locked items by month. Locking blocks deletion and both providers. Confirm before reapplying saved cloud settings. The same switch is in Details. |
| Backups and Privacy | Backups describes the Files archive. Cloud Backups names MEGA and Koofr. Code & Recovery puts Double Equals beside code and key management and includes recovery instructions. Use direct Settings links for the three protections and Photo Indexing. The three destinations retain their pages and checks. Connecting a folder requires a separate backup action. Check a Backup verifies a chosen file before an update. |
| Welcome → Start from Existing Backups | Choose Backup Files accepts several backups together. One complete set counts once. Open Backups checks user-supplied file passwords and recovery keys, then Add Backups to Setup keeps verified stages until setup completes. A single source keeps the existing Add Backup to Setup path. Clear Selection does not remove queued backups. |
| Library → + → From a Backup or Import from Files | Select backups together. Add Password or Paste List, then Open Backups. Automatic checks the supplied credentials locally. Prioritize a subset with Automatic or Edit. Retry keeps ready backups. Review Import precedes all library changes. Choose regular documents separately. |
| Check a Backup | Accept a single backup or the parts of one backup. Only a fully authenticated logical archive can match a previous Files receipt. Here and in Import Backup, the password field waits for Files to close and the selection to finish. Reselecting even the same file clears the previous password and ignores late edits from its keyboard. |
| Library → Back up new items | A verified Files save records its encrypted source revision and an encrypted set of included original IDs. An authenticated unlock checks the revision after unexpected termination and restores the ID set only for this library. The weekly cooldown and snooze still apply. Older copies use the saved date. |
| Backups → Create Backup | The primary action is followed by Import Backup, Check a Backup and Send via AirDrop. Backup Settings groups the folder and reminders. Recovery Key is selected by default. File Password uses an independent credential only for that encrypted Files export. Require an exact repeat and at least 14 characters. Never save it in the app. A forgotten password cannot be reset on an exported file. Cloud, connected folder, live key and calculator code stay unchanged. Check a Backup, Import Backup and fresh setup accept the credential for each source file. |
| Backups → Import Backup | A full Files archive preserves Hide Preview, Photo Lock and both provider exclusions as of export. Old copies cannot include later changes. After import, View Library closes the sheet and selects Library, including from Send via AirDrop. Close still returns one step. |
| Library → Resume Backup | Offer the prepared encrypted export again only after authentication to the same library. Reuse the existing Files picker and cancellation. Disconnect Folder clears its connection status and preserves existing files and recovery checks. |
| Settings → Privacy → Cloud Lock | Open the manager directly below Photo Lock or search for Cloud Lock. On shows items excluded from both MEGA and Koofr. Off includes items with only one exclusion. Turning it on blocks both services. Confirm before clearing the exclusions. Hide Preview and Photo Lock stay independent. |
| Library → Hold an item → Protect | Apply Hide Preview, Photo Lock or Cloud Lock to one or several items. Confirm before showing previews, unlocking or clearing both provider exclusions. The Files archive still contains the whole library. Share, Add to Album and Delete remain the three bottom actions. |
| Library → Select → Delete | Keep locked snaps selectable. In the viewer tap the padlock to review a locked snap. For a mixed selection show the eligible count, a separate review of the locked snaps and a count-specific action. Only eligible snaps can move to Recently Deleted. Permanent deletion stays separate. Photo Lock blocks deletion and new uploads, Cloud Lock alone blocks new uploads. |
| Library | The default order puts the newest snaps at the bottom and opens there. Respect a saved sort choice. Leave a gap above the dock and keep the header opaque. The round + opens import. The three-line Filter and Sort menu contains All, Photos, Videos, Favs and Not in an Album. Keep the active filter on the left and the Snaps count on the right. Hide filters and search while selecting. Search All Snaps clears only the search filter. Reselect Library to undo one filter change. Choose All, tap the filtered count or use Show All Snaps to clear the history. Switching tabs keeps the current filter and history. Search has a separate query and filter. The album path is independent. |
| Help | Backup Help groups the five guides. Matching guides open directly from Settings search, including Cloud Lock and File Password. Backups → Backup Help links to the same guides. About retains its version, support, recovery guide, privacy and notices. |
| Space checks | Omit storage totals, limits and estimates. Show an actionable warning only when space is insufficient. Keep all capacity checks, duplicate review and export safeguards. |

## Build 37

- Code & Recovery → Replace Recovery Key requires the current personal calculator code and an external verified archive. Existing backup files still use their original recovery keys or file passwords.
- Backups → Import Backup keeps authenticated sources in one review until cancellation, import or lock. Exact matches share a row. The Library original always stays.
- Library → import progress and per-item cloud activity respect current accounts, receipts and exclusions. Photo selection remains separate from backup review.


## Calc84 build 32 review

Starting commit `5774c88`, build 31. This plan precedes the presentation changes.
Design A is the normal build. Only a simulator build compiled with
`CALC84_REVIEW_B` can show design B. The two layouts use identical models,
navigation, authentication rules and storage. There is no runtime switch.

| Entry | Design A | Design B | Owner and checks |
| --- | --- | --- | --- |
| Calculator, History, mode and Settings | Themed canvas, circular basic keys, rounded digits, five rows of scientific functions and accent operators | Same geometry in every theme | Check editing, tap, half-second hold, history, rotation and the privacy lock on deactivation. |
| Library and selection | Title, quick lock and labeled + Add. Keep Photos, Videos, Favs and Hidden visible beside the sort control. A second Add Photos or Files action opens the same sheet from an empty Library. | Smaller title, grouped actions, photo/video/heart filters and denser grid on wide phones | LibraryPane keeps its tabs, native navigation, query, busy checks and existing picker. Check empty filters, cancel, lock and undo through Recently Deleted. |
| Item → Details | Readable filename and grouped metadata | Tighter grouping and file summary | MediaDetailsView displays the active item. Preserve the date editor, original files and backup status. |
| Calculator Settings or private Settings → Make it yours | 70 pt icon and miniature theme previews | 70 pt icon and one swatch row per theme | AppearanceRoot applies compact text once. All seven choices remain. Glacier follows the system with updated teal and ink colors. Bloom stays the default. Titanium and Abyss still read as Bloom. Keep stored theme and surface keys. |
| Backups, Import Backup, Check a Backup and Files | Choose Files and Choose Backup Files open pickers. Choose Backup File checks one file. Keep full-width progress and explicit warnings. | Narrower section spacing and compact progress | Existing task owners, cancellation, recovery key, picker, confirmation and wrong-key paths stay in place. Changing the input or starting a new check clears the previous success. |
| About → Third-party notices | Source-available license summary, bundled notices including legacy MIT and MediaInfo, selectable text | Same notice route | Existing navigation link, no preference changes. |

Use the original native Back and edge swipe on detail pages. Check both designs
with enlarged text, Reduce Motion and Reduce Transparency on a simulator or
device before approving layout. Source checks alone do not verify those states.

## Library and recovery tools

| Location | Added control | Behavior |
| --- | --- | --- |
| Settings | Library Tools | Review large files and exact duplicates. No automatic removal. |
| Backups | Transfer to iPhone | Send an encrypted portable archive with AirDrop. The recovery key travels separately. |
| Backups → Backup Status | Backup health and Require Cloud Backup Before Deletion | Per-item coverage. The optional deletion check uses the local preference requireCloudCopyBeforePhotoDeletion and starts off. |
| Cloud Backups → How Cloud Backups Work | Matching page titles and a separate explanation for each upload mode | Photo Lock and Never Upload continue to block new transfers. Saved remote copies remain in place. |
| Cloud Backups → Back Up Now | Separate primary action below connection status | Disabled until an account is approved or while the library is busy. Keep Pause with the running transfer. |
| Cloud Backups → Approved account | Test Connection | Confirm the account before testing an isolated encrypted sample. |
| Cloud Backups → Restore Items or Test Recovery | Choose Items to Restore | Authenticate a snapshot, then choose items or albums to import into the open library. |

Existing backup and recovery controls remain available. Gallery additions
include date navigation, smart albums and capture metadata editing.

## Cloud upload confirmation

The MEGA and Koofr detail pages add **Allow Backups**. Each approval belongs
to a single sign-in and library in the existing device-only Keychain entry.
Cloud Backups, provider details and Backup Status only offer upload actions
for approved destinations. Existing selections, exclusions, recovery and
disconnect remain available while uploads are paused.

## December 12 portable capture dates

Save or Share keeps **Save to Photos**, the two original-file actions and
**Share Photo Copies without Metadata**. For an image selection, **Photo Copies
with Capture Date** offers Save to Files or Share. These JPEG stills use the
stored or embedded capture date, including its time offset. The privacy action
continues to omit timestamps and GPS. The save confirmation appears next to the
selection count, above the export actions. No saved preferences or permissions change.

## December 12 cloud destinations

Cloud Backups and Cloud Recovery offer MEGA and Koofr. Each has its own Keychain
entry, receipt, manual selection, automatic policy and Never Upload list. Koofr
starts empty. Cloud Backups and Cloud Recovery offer only those two sign-ins.
The existing Connected Folder picker also
opens from Cloud Backups, with explicit full-library coverage and remote sync limits.
Files credentials stay with the system file provider. The version label now scrolls with the setup form so it cannot cover the saved-key switch.

## December 3 setup validation and keyboard correction

Setup and recovery retain the full recovery key, explicit saved-key acknowledgement,
last-eight-character verification, and matching 6-12-digit calculator-code gates.
Show the missing requirement beside Create Library and in the relevant section.
Welcome/Recovery and cloud restore share explicit field focus, a navigation Done
button while editing, interactive scroll dismissal, and focus clearing on navigation.
Returning from cloud recovery preserves the setup key and draft without reopening
the keyboard. No keys, existing libraries, credentials or backup formats migrate.
Cloud Recovery presents "Bring your memories back" as a noninteractive section
heading. Cloud services keep their native navigation links with prominent provider
names, recovery action descriptions, and accessibility hints. Real account sign-in
and transfers remain unverified; navigation checks do not claim provider success.

## December 2 incoming-share removal

The user explicitly clarified: remove Share -> Calc84; keep the Files picker. Remove external document-handler registration, the incoming URL route, and share-receiving instructions/empty sections. Ordinary Files import, backup selection, setup/recovery selection, and export remain available. Preserve access to copies already staged by older versions until the user imports or discards them; do not delete inbox data as part of this removal. The import help page now explains the in-app picker.

## December 2 manual backup continuation

No controls move. Manual backup progress adds a foreground/background availability hint. Create Backup's temporary-space estimate includes the encrypted snapshot, archive, and possible provider copy (three copies). Automatic backup scheduling and all stored settings remain unchanged. Files selection is foreground-only; a retained encrypted archive is offered only after authenticating the same library again. Explicit Lock and Cancel stop active manual work.

## Recovered December 1 requirements: follow-up

This section supersedes the older Storage and duplicate-review routes below.

| Action | Owner and storage | Updated location and behavior |
| --- | --- | --- |
| Largest Items | VaultModel items and VaultEngine.storageReport | Direct Settings destination. Show previews, names and measured sizes in descending order, with selection, explicit Cancel/Move confirmation and Recently Deleted recovery. No separate Storage overview or duplicate scanner. |
| Choose a backup | BackupInputModel and existing Files picker | Keep Choose Backup File; remove the separate Choose Backup Folder shortcut and its in-app folder listing from the form. Existing connected-folder backup preferences and exports are a separate feature and remain intact. |
| Cancel a prepared backup | VaultModel pendingBackup and operation gate | Cancel Backup remains available after preparation while awaiting the Files destination. Clear only the owned staged archive, retain the operation gate through cleanup, and ignore stale picker results. |

The recovered background-backup request is still open: ordinary settings navigation continues work, while actual library lock currently cancels it. Do not claim indefinite background execution or weaken privacy locking as part of this presentation pass.

## November 22 backup recovery additions

Existing settings keep their locations and saved values. Import Backup adds **Recover Intact Files** only after a failed new-format restore: BackupInputModel owns the selected copy, BackupReviewModel owns temporary staging, VaultEngine authenticates resources, and an explicit results confirmation gates the existing destination-key merge. Cancel/lock clears staged access; partial recovery retains received copies. Check a Backup retains its location and now explains when a spare catalog was needed. No new persistent preference or permission is introduced.

## November 14 refinement

The [complete journey inventory](REFINEMENT-2026-11-14.md) was written before edits. No settings destination, storage key, default, permission, confirmation or access restriction moves in this pass. Create, Import and Check retain their main Backups positions, with one-line distinctions. Import screens group file choice, key/action, progress and errors separately; models and task ownership are unchanged. Files import gains an in-place Cancel Import button calling the existing handler. The appearance hint advertises only the current theme choice. The seven-theme, fixed-glass decisions below supersede the older eight-theme/surface-picker adoption table.

## November 8 correction map (before implementation)

The user requested independent Albums navigation, fewer duplicate routes, seven themes and Liquid Glass only. This supersedes the original surface-choice preservation below.

| Feature / existing owner | New home / behavior |
| --- | --- |
| Library/Albums/Search filters and selection, LibraryView | Independent tab screens and Albums path; Recently Deleted stays in Albums; reselecting Albums pops its path |
| BackupDocumentPicker / BackupFolder bookmark / VaultModel.connectBackupFolder | Connected Folder owns its visible picker and result; validate one external directory, bookmark round-trip and real write/read before connection; cancellation and unsupported-host guidance remain visible |
| Create/Import/RecoveryTestView | Main Backups: Create Backup, Import Backup, Check a Backup; check is nondestructive and not duplicated under Help |
| Last Saved Copy / RecoveryEvidenceStore | Backup Status shows the saved filename/date and matching verification evidence in place; remove redundant historical-test and nested copy pages |
| BackupCoverageView provider links | Direct CloudProviderView(provider:) links; provider credentials and policy unchanged |
| LibraryStorageView | Settings → Storage, no Recently Deleted navigation or Open Backup Center loop; app-specific storage wording |
| privateBackupReminders / cloudUseCellular | Default true for missing preferences; preserve explicit saved false values |
| Share receipt and import models | One compact instruction component with separate Direct install and LiveContainer routes; received-copy and key gates unchanged |
| Calc84Theme / ThemeSurface / AppearanceRoot | Seven selectable themes; retired Titanium decodes to Bloom; fixed Liquid Glass with accessibility/older-iOS fallback; old surface values remain decodable |
| Back/Done/lock/progress/error/cancel | Keep native Back, existing state and security gates; no duplicate navigation roots inside pushed settings |

Prepared before moving controls, November 7, 2026. Scope: presentation and navigation grouping only. Kit 0.1.0 is a reference; the app keeps its own palette, models, persistence, and navigation owner.

## Starting state

- Main checkout: `0a4d7f8`; current working source includes the already delivered 0.12.3/build 19 changes. The matching tested build branch ends at `49a9bb34b9fd85ea2827792f4ad20dc0456bb9d1`.
- Pre-existing changes: Brand.json, CHANGELOG.md, DEVICE-CHECKS.md, Docs/NEW-CHAT-HANDOFF.md, Docs/PROJECT-MAP.md, README.md, SETUP.md, BackupFolder.swift, CalculatorView.swift, Info.plist, VaultModel.swift, VaultSettingsView.swift, BackupCopy.swift, SharedFileInbox.swift, ThemeAndInboxTests.swift; untracked BACKUP-RETENTION.md, AutomaticFolderBackups.swift, AutomaticFolderBackupTests.swift. Preserve all of these changes.
- iOS 17+, SwiftUI/SwiftPM/xtool. Existing AppearanceRoot applies compact rounded typography once and preserves accessibility categories. No repository AGENTS.md existed when inspected; supplied chat instructions apply.
- This pass does not change version/build, build an IPA, push source, publish, or modify the source kit/Elsepin. Native validation is separate from syntax/content checks.

## Feature map

All model/store names below remain the production implementations. “Unchanged” means the destination, gate, handler, and error/cancellation behavior remain, with only shared surface/row styling changing. Rows group related actions on the same real page, not unrelated capabilities.

| Setting/action | Current location → adopted location | Model/storage | Preserved behavior and gates |
|---|---|---|---|
| Display mode | Calculator or Library Settings → Appearance | `Calc84Palette.themeKey`, `Calc84Theme` | System, Light and Dark share monochrome colors. Resolve retired names to Dark. Reading a preference never writes it or rebuilds navigation. |
| Liquid Glass | Native system presentation | `ThemeSurface` | Keep the opaque fallback for accessibility and earlier iOS versions. |
| Default display | Appearance → Dark | Existing appearance key | Selecting Dark leaves the icon and size alone. |
| Calculator colors | Appearance → Display mode | Shared Calc84Palette theme | Applies immediately in Basic and Scientific. The previous calculator.useThemeColors flag is ignored and retained on disk. |
| App Icon | Appearance → App Icon | UIKit plus the last confirmed artwork in appearance.inAppIcon | Keep Division as the default. Label unsupported Home Screen changes and offer Cancel or Use in Calc84 only on system failure. Check local artwork and the system icon separately after relaunch. |
| Scientific buttons / degrees | Calculator → mode menu | calculator.scientific and session-only degrees | The mode menu saves the mode. An unset preference opens Scientific. A saved Basic or Scientific selection takes precedence. Angles, history and working values are never restored from disk. |
| Calculator mode menu/history/clear/evaluation/hold Equals | Calculator → anchored mode panel, Basic and Scientific with current selection and angle action | CalculatorView, Calculator, DeviceAccess/VaultCode | Outside settings adoption; half-second hold, evaluated-entry guard, throttling, history and lock preserved |
| App name/icon/version | Calculator Settings/About → larger appearance card + About identity; calculator version retained below controls | AppBrand, bundled Calc84Icon | Branding and identity unchanged; no icon-switch or signing behavior added |
| Backups / Cloud Backups / Code & Recovery | Settings → Library group | Existing NavigationLinks and environment objects | Native push/Back/edge-swipe; no nested stacks |
| About/help | Settings → About in Help group | AboutView, AppBrand | Same help destinations and URLs |
| Done | Settings/Calculator Settings toolbar → unchanged | Existing dismiss/Boolean closures | Dismisses original presentation; does not reconstruct settings state |
| Lock & Return to Calculator | Settings → dedicated bottom row | `vault.lock(); dismiss()` | Clears private state and closes original sheet |
| Create Backup / Files export | Backup Center → top actions | `prepareBackupForFiles`, `PreparedBackup`, sheet/activeExport/picked/preparation | Original busy gate, storage checks, save picker, onDismiss finalization/readback, cancel preparation and access lifetime retained in BackupSettingsView |
| Import Backup | Backup Center → top actions | BackupImportView, BackupInputModel, shared encrypted inbox, VaultModel | Busy gate, shared receipt, source key, import validation, progress/errors/cancellation unchanged |
| Test Backup | Backup Center → top actions | RecoveryTestView, BackupInputModel, `vault.verifyBackup` | Existing key/selection/busy gates, temporary check, feedback, secret cleanup and alert retained |
| Files/cloud backup coverage | Backup Center inline → Backup Status detail | BackupCoverageView, lastEncryptedExport, libraryNeedsBackup, lastBackupDigest, lastBackupRevision, lastBackupMembers, lastBackupLibraryID, lastBackupFilename, RecoveryEvidenceStore | A verified revision is required to mark Files current. Older receipts keep their date and filename until a new save. Cloud coverage stays separate. Manage provider and Back Up Now remain available. |
| Last Saved Copy | Backup Center → Backup Status → Last Saved Copy | lastEncryptedExport, lastBackupFilename, lastBackupFolder, libraryNeedsBackup | Original date/path/filename, selectable text, missing-copy and pending-changes feedback |
| Last recovery test | Backup Center → Backup Status | lastRecoveryTest, lastRecoveryTestIdentity | Keep historical-unidentified test wording; exact-snapshot caveat remains |
| Connected Folder | Backup Center → Save & Status group → Connected Folder | BackupFolder bookmark, backupFolderName | Real provider picker and coordinated/security-scoped access; parent continues owning picker and cancellation |
| Connect / Reconnect or Change Folder | Connected Folder → unchanged | `vault.connectBackupFolder`, `BackupFolder.configured` | Disabled while busy; original sheet receipt/finalization retained |
| Back Up to Connected Folder | Connected Folder → unchanged | `vault.backup()` | Manual save bypasses daily schedule; existing busy gate/errors/progress |
| Automatic Daily Backup | Connected Folder → unchanged | automaticFolderBackup, `scheduleAutomaticBackup()` | Existing 24-hour/7-copy policy and safety checks unchanged; no permission or backup success inferred from toggle |
| Disconnect Folder | Connected Folder → unchanged | `BackupFolder.forget()` | Existing busy gate; same action and confirmation semantics |
| Private Backup Reminders | Backups → Backup Settings inline switch | privateBackupReminders; existing library reminder/snooze storage | Same immediate toggle, private-only reminder, week/snooze semantics; no notification permission added |
| Storage | Backup Center → same overview link | LibraryStorageView, vault.engine, storage snapshot | Real measurement, largest items, Recently Deleted, duplicate scan/cancel/retry/group review retained |
| Storage item selection/restore/delete | Storage detail → unchanged | StorageItemsView, `vault.updateMany`/permanent delete | Selection and destructive confirmation, busy checks, cancellation remain |
| Export space estimate | Backup Center help area → actions footer | StorageEstimateView, resource byte counts | Real storage estimate remains visible before export; engine checks unchanged |
| How to Import from Files | Backup Center → Backup Help → same guide | SharedBackupGuide, system share flow | Instructions/received backups/host handoff unchanged |
| Recovery Key / Test a Backup & Key | Backup Center → Backup Help → Recovery Key | RecoveryKeyHelpView, RecoveryTestView | No viewable key introduced; old/new key semantics and test action preserved |
| Restore after reinstalling | Backup Center → Backup Help → same instructions | Existing informational destination | All original recovery/update/key guidance retained |
| Backup progress/errors | Backup Center and folder operation → visible status sections | vault.busy/status/message | Remains visible on overview and connected-folder page; existing settings alert and picker cancellation retained |
| Change Calculator Code | Code & Recovery → same detail | ChangeCodeView drafts; `vault.changeCode`, DeviceAccess Keychain | Current/new/repeat fields, valid-code/busy gates, save, dismiss, secret cleanup unchanged |
| Photo Indexing toggle / scan / pause / clear damaged index | Settings → Photo Indexing | `vault.textSearch`, encrypted PrivateSearchIndex, existing enabled preference | Original state/task owner, busy/power/unlocked gates, errors, post-import scheduling; no data sent to providers |
| Private storage/export-location guidance | Code & Recovery → same grouped information | Existing static text | Keep actual privacy limitations |
| Cloud Back Up Now / Pause / progress/error | Cloud Backups → unchanged | CloudBackupModel | Existing connection/busy gates, retries, pause and job ownership preserved |
| MEGA / Koofr connection and saved status | Cloud Backups → same provider rows with shared row label | cloud.connected/receipts, CloudCredentials Keychain | Check approval for each account and library |
| Allow cellular data | Cloud Backups → unchanged | cloudUseCellular, `cloud.connectionChanged()` | Immediate preference semantics and busy gate preserved |
| Cloud “How it works” | Cloud Backups long footer → How Cloud Backups Work detail | Existing text | Full eligibility, foreground, retention, verification and free-space guidance retained |
| Provider sign-in | Provider detail → unchanged | Email/password/appKey/OTP drafts, CloudBackupModel/Keychain | MEGA app-key link and warning, secure fields, sign-in gates, secret cleanup, failures unchanged |
| Provider backup / Recheck All / Test Recovery | Connected provider detail → unchanged | `cloud.backup`, CloudRestoreView | Provider-specific verification, busy gates, recovery key and test-only restrictions |
| Provider disconnect | Provider detail → unchanged | `cloud.disconnect` | Destructive confirmation retained; existing remote objects untouched |
| Manual/automatic policy / Choose Items / Never Upload | Provider detail → unchanged | CloudPolicySection, encrypted cloudPreferences, CloudSelectionView | Draft selection, Select All/Clear, explicit Save, disabled gates and blocks-overrides semantics remain |
| Find backups / choose snapshot / Load More / restore or test | Cloud recovery detail → unchanged | cloud.snapshots/nextPage, SetupSession, recovery/code drafts | Test vs fresh-library gates, pagination, source/new keys, Pause/errors/secret cleanup unchanged |
| About storage totals / support / recovery / privacy / notices | About → same destinations, larger identity | Vault resource totals/limits, AppBrand.support, bundled notices | URLs, selectable notices, recovery and screenshot/export limitations preserved |
| Retired tint/video/wallpaper types and preferences | No active settings route → still no route | SurfaceAppearanceSettings, legacy storage/assets | Not reintroduced or deleted; source/decoding compatibility stays intact |

## Validation record

Fill in Docs/SETTINGS-ADOPTION.md after checks. Source/token/syntax validation is not proof of native layout, permission flow, provider access, or actual gestures. Device acceptance must cover every moved destination, especially export picker cancellation, connected-folder actions, theme changes during navigation, large accessibility text, and Back/edge-swipe.


November 12 integration: Check a Backup stays in main Backups; shared-file guidance distinguishes direct installation and LiveContainer. Folder connection verifies the resolved bookmark before replacing saved access. The model defaults preserve explicit opt-outs. Regression coverage: SettingsNavigationTests and ThemeAndInboxTests.

## November 12 follow-up map

| Action | Existing model/storage | Updated location/behavior |
|---|---|---|
| Library/Albums/Search | LibraryTabNavigation + per-tab state | Same custom dock; hide system bar from each tab's content |
| Import backup | BackupInputModel + authenticated temporary copy | Add Choose Backup File beside existing shared-inbox import |
| Import files | SharedFilesModel encrypted inbox | Add Choose Files; feed selections through the same encrypted inbox |
| Recovery | VaultModel + DeviceAccess + encrypted VaultRepository | Keep starter entry and recovery-key authentication; add explicit destructive reset |
| Start over | New identity-checked repository erase | Recovery detail page; typed ERASE then final confirmation; external copies untouched |
| Backup help text | No stored preference changes | Short primary screens; detailed instructions remain in Backup Help/disclosures |

## November 21 reliability refinements

No setting/action moved or removed. Existing cloud connections and recovery copies remain; status is now library-specific. Received Files adds explicit confirmed removal of unreadable received copies (SharedFileInbox UUID folders), leaving originals and vault untouched. Check/Import picker cancellation remains retryable; failed replacements cannot act on old selected archives. Appearance defaults and saved controls unchanged.

## December 1 optional backup calculator code

| Action | Owner and storage | Location and behavior |
| --- | --- | --- |
| Personal calculator code | DeviceAccess local record | Setup and restore require a confirmed personal code. The former shared unlock and its preference are retired, including for existing installs. |
| Recover access | Recovery screen | Clear the calculator and hold Equals. Recovery requires the library key or legacy password and a new code. Change Code requires the current personal code. |

## Backup operation feedback (December 2026)

- Backups shows a warning when more space is required. LiveContainer destination guidance lives in Backup Help.
- Backup Activity is scoped to the current backup operation. It reports checked items, archive payload bytes, digest bytes and destination readback, with Cancel Backup while work is active.
- The model owns backup preparation. Help, Status and Done leave it running. Backups waits for the return animation to finish before it presents Files, including when a small export is ready immediately. An old request cannot present over another library session. Lock cancels the worker and keeps the operation gate held until cleanup ends.
- Files reports success, failure and cancellation through separate callbacks. Closing the picker alone does not complete an export. Files cancellation never records backup success. A saved provider copy is marked verified only after readback. If a provider reports a save without allowing readback, Check a Backup can compare the authenticated file against the last export in this session. This confirms the file contents only. It never upgrades the provider receipt. Lock, a library change or preparing another Files export clears the comparison.

## Candidate following build 41

Snap Options has shortcuts to Albums & Tags, Date & Location, Details and Lock & Return. The quick actions are Copy for a visible still, Duplicate and Hide or Show. Copy uses a metadata-free still on a local one-minute clipboard after confirmation. Duplicate stays encrypted and carries its own thumbnail and paired video. It keeps album membership, tags, favorites, capture data, provider blocks and protections. A manual upload selection applies to the original only.

| Location | Owner and behavior |
| --- | --- |
| Details → Hide Preview | Optional encrypted item flag. Confirm before making a preview visible. Independent of Photo Lock. |
| Settings → Hide Preview | Open on Visible and choose Hidden to manage covered previews. Show Temporarily offers Show previews or Skip prompts only for 5 minutes, 15 minutes, 1 hour, this session, or until a date and time. End Now, interruption, lock and expiry restore covers. Neither choice edits stored flags or backup settings. A manual reveal can opt into all previews for this session. |
| Setup and Code & Recovery → Double Equals | Local opt-in. An independent preference controls public display of completed math. Neither permission grants library access. |
