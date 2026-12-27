# Calc84 source map

## 0.16.0 review

See [the active settings map](SETTINGS-FEATURE-MAP.md) and [design guidance](../DESIGN.md) for current navigation. The dated notes below document earlier layouts and components. Their retired controls and historical test results do not describe the current app.

| Area | Main source files and responsibilities |
| --- | --- |
| Identity | Brand.json, AppBrand.swift, Info.plist, Calc84Identity.swift and AppIcon.png define the visible name and artwork. See [compatibility constraints](BRANDING.md). |
| Album browsing | LibrarySmartAlbum.swift and AlbumLibraryView.swift group active items. MemoryGrid.swift provides month headings and the date scrubber. CaptureMetadataEditor.swift changes the stored date and coordinates. |
| Backup verification | BackupHealth.swift, BackupHealthView.swift and PhotoBackupProof.swift scope checks to the library and connection. CloudConnectionTest.swift verifies test-only encrypted samples. |
| Large uploads and recovery | CloudParts.swift handles segmented ciphertext. CloudRecoveryReview.swift and CloudRecoveryPicker.swift authenticate a snapshot and restore selected originals and related resources. |
| Transfers and storage | OfflineTransferView.swift prepares a full encrypted archive. StorageOptimizerView.swift and StoragePlanning.swift provide duplicate review and provider forecasts. |
| Credits and licenses | AboutView.swift displays the source license, credits, earlier MIT text and component notices from Resources. [Rights and notices](../NOTICE.md) define the scope. |

## November 22 backup replacement

`Calc84BackupArchive` owns the ARITHB03 container, redundant authenticated catalogs, HKDF catalog subkeys and indexed resource copies. `VaultRepository` owns source authentication, strict or explicitly recoverable staged restoration and dependency filtering. `CloudSnapshot` v2 embeds the authenticated envelope; `validateCloudRecovery` binds the public download inventory to it. `BackupImportView` / `BackupReviewModel` own explicit partial-recovery confirmation; `BackupReviewTests` exercise its credential gate, cancellation and retry in the simulator. `IndexedBackupRecoveryTests` cover source removal, metadata redundancy, damaged-resource recovery and committed-index export guards. `AutomaticFolderBackups.Receipt.archiveExtension` preserves legacy filenames while new saves use `.calc84backup`. `Scripts/recover.py` is an independent reader with explicit salvage reporting. See [design and research](BACKUP-DESIGN-2026-11-22.md); new format work supersedes the earlier no-schema-change statement below.

## November 22 media chronology follow-up

`MediaBridge.metadata` reads EXIF/TIFF capture dates, timezone offsets, subseconds and GPS, plus QuickTime creation dates/ISO6709 coordinates. `detailsForPhotoSave` keeps saved adjustments and recovers missing capture dates from original bytes; it does not explicitly restore absent saved GPS. No encryption or backup schema changes. `MediaMetadataTests`, `PhotosRestoreTests`, and `MediaMetadataRoundTripTests` cover native media fixtures, actual simulator Photos saves after recovery, and restore/merge/re-export metadata retention. See [backup and Photos behavior](BACKUP-AND-PHOTOS.md).

## November 21 reliability changes

`VaultOperationGate` owns serial work; VaultModel/CloudBackupModel/shared preparation release only their token. `CloudReceipt.matches` scopes status to library identity. `SharedFileInbox.scan` isolates unreadable entries, `DownloadLength` checks bounded transfer lengths. `VaultRepository.updateMany/removeMany` commit selections once. `DeviceAccessBackoff` preserves existing cooldown policy. `Tests/Calc84AppTests` runs production app-model/picker/coordination tests in the generated simulator host; `Calc84UITests` exercises normal UI. See RELIABILITY-2026-11-21.md.

## November 14 source refinement

Delivered 0.12.7/build 23 from `ffb987ff` with passing GitHub native and simulator jobs (run 43657145638). [Feature/state inventory and evidence](REFINEMENT-2026-11-14.md) covers the current seven-theme, standard-glass design and supersedes historical theme/layout statements below.

- `LibraryView`: visible sort menu bound to existing preferences, query-specific empty states and adaptive progress/action layout. Same tab stacks, grid/viewer owner, selection and export handlers.
- `CalculatorView`: header/display width independent of short-window key sizing; explicit VoiceOver display value. Authentication, gestures, history and calculation handlers are unchanged.
- `MediaBrowser`: Details also in the existing options menu; overlay controls use the existing glass group. Pager, preview, zoom, return identity and privacy cleanup are unchanged.
- `BackupImportView`, `SharedFilesImportView`: separate selection, action, progress and error sections. Files import exposes the existing cancellation handler. No staging/model/format changes.
- `VaultSettingsView`, `BackupSettingsDetails`, `SettingsComponents`, `BackupChooserView`: distinguish backup actions, readable error feedback and accurate accessibility/picker guidance. Existing real settings and task owners retained.

## Simulator validation and lifecycle follow-up

- `.github/workflows/ipa.yml`: core storage/recovery gate followed by independent native IPA and arm64 simulator jobs; simulator pins Xcode/iOS 26.2 and creates a fresh disposable device.
- `Scripts/prepare_simulator.py`: generated Xcode host built from production app sources and real MEGA dependencies; simulator-only resource adapter under ignored build output.
- `Tests/Calc84UITests/Calc84UITests.swift`: ordinary setup/authentication, calculator, tabs, backup/import/settings, lock and large-text/theme journey with screenshots.
- `.github/workflows/simulator-diagnostics.yml`: optional xcresult diagnostics export from an existing simulator artifact.
- `MemoryGrid`, `AlbumLibraryView`, `VaultModel`: removed unused published presentation flags that caused a teardown exclusivity crash; actual media privacy cleanup and lock state remain synchronous.

## 0.12.4 native settings presentation

`SettingsComponents` keeps decorative row symbols within their slots at accessibility sizes while labels retain full Dynamic Type; it contains host-themed native row labels, the larger branded appearance card and adaptive theme tiles. `Calc84Identity` shares the original artwork. `Appearance` keeps the existing root/type/storage policy and refines list surfaces/spacing/selection. `VaultSettingsView` owns the overview and backup export/picker state; `BackupSettingsDetails` provides focused folder, status, reminder and help pages without owning that export state. Calculator/Cloud/About reuse the presentation while retaining original task handlers. See [complete feature map](SETTINGS-FEATURE-MAP.md), [adoption and checks](SETTINGS-ADOPTION.md), and `UI/NativeSettingsKit` for the unlinked reference/notices.

## 0.12.3 calculator entry

`Calc84/CalculatorView` owns the 0.5-second native hold, ordinary Equals taps, one in-flight unlock request, stale-entry checks, and the animation-free successful reveal. `VaultModel.enter` and `DeviceAccess` still perform the existing verification and throttling; no shortcut opens decrypted content before authentication. Device timing and gesture checks are in `DEVICE-CHECKS.md`.

## 0.12.2 automatic folder backups

`CalcCore/AutomaticFolderBackups` owns the 24-hour policy, per-folder/per-library private receipt journal, verified-copy rotation, and seven-copy safety checks. `Calc84/BackupFolder` supplies security-scoped access and coordinated provider operations. `VaultModel` owns foreground scheduling, cancellation, manual/automatic separation, and retry feedback. `VaultSettingsView` exposes Automatic Daily Backup under Connected Folder. `AutomaticFolderBackupTests` covers destructive-cleanup failure cases and actual encrypted-archive recovery. See [retention policy](BACKUP-RETENTION.md).

## 0.12.1 polish

`LibraryView`, `SharedFilesImportView`, `PhotoImportReview`, `AlbumLibraryView`, and the button style in `MediaBrowser` contain the focused label, receipt-state, large-text, and Reduce Motion refinements described in [the October 30 polish notes](POLISH-2026-10-30.md). Data and backup code are unchanged from 0.12.0.

## Current 0.12.0 UI

| Area | Files | Responsibility |
| --- | --- | --- |
| Themes and typography | `CalcCore/Calc84Theme`, `Calc84/Appearance`, `Calc84Glass` | Eight palettes, Bloom default, Abyss migration, one root compact step, themed forms, persistent surface override |
| Library and selection | `LibraryView`, `MemoryGrid`, `GridDragSelection`, `AlbumLibraryView` | Four portrait columns, count/filters/dock, hold-to-select, batch actions, Recently Deleted |
| Viewer | `MediaBrowser`, `MediaViewerController` | Full-viewport pager, top options, upward info gesture, zoom-aware gesture gating, privacy lock |
| Shared ordinary files | `CalcCore/SharedFileInbox`, `SharedFilesImportView`, `Calc84App`, `VaultModel` | Encrypted queue and metadata, device Keychain key, scope retention, explicit import, committed-only queue removal |
| Shared backups | `SharedBackupView`, `BackupImportView` | Existing authenticated backup format; received copy + recovery key + Import; no picker on Add from Backup |
| Settings and indexing | `VaultSettingsView`, `RecoveryViews`, `LibraryTextSearch` | About separately; code update and automatic on-device Photo Indexing; storage/recovery remain in Backups |
| Regression checks | `ThemeAndInboxTests`, existing `CalcCoreTests`, `Scripts/test_recovery.py` | Theme migration/accessibility policy, encrypted inbox retry/tampering, archive compatibility |

See [UI redesign](UI-REDESIGN.md) and [new-chat handoff](NEW-CHAT-HANDOFF.md). The sections below describe historical releases; their old layout/tint/background defaults no longer describe the current UI. Legacy appearance types/assets remain for compatibility, but have no public settings entry.

## 0.10.0 library tools

| Area | Files | Notes |
| --- | --- | --- |
| Organization | `CalcCore/LibraryOrganization`, `VaultTypes`, `VaultRepository`, `AlbumTagEditor`, `AlbumLibraryView` | Optional memberships/tags, pins/covers, atomic writes, filtered cloud metadata and import ID mapping |
| Private OCR | `LibraryTextSearch`, `PrivateSearchIndex` in `CalcCore/LibraryOrganization` | Opt-in Vision, encrypted local sidecar, bounded decoding, cancellation and batches |
| Search | `LibraryContentStore`, `LibraryOrganization.matches` | AND-term matching across names, all albums, tags and recognized text |
| Storage | `CalcCore/LibraryStorage`, `StorageOptimizerView`, `SharedFilesImportView`, `StoragePreflight` | Encrypted bytes, authenticated duplicate review, import/restore estimates |
| Backup evidence | `BackupCoverageView`, `RecoveryEvidenceStore`, `CalcCore/BackupStatus`, `CloudBackupModel` | Exact snapshot/digest recovery matching and per-provider coverage |
| Wallpaper editing | `WallpaperEditor`, `Wallpaper`, `CalcCore/AppearancePolicy` | Range/crop/still-frame preferences, source retention for public re-editing, private temp cleanup |
| Verification | `LibraryToolsTests`, `test_recovery.py` | Migration, encrypted-index bounds/authentication, cloud metadata filtering, duplicate and wallpaper policy regressions |

| Area | Main files | Responsibility |
| --- | --- | --- |
| Calculator/access | CalculatorView, PrivateSpaceView, SetupSession, DeviceAccess | Calculation, explicit hold-to-unlock, recovery key setup, throttled device access |
| Library operations | VaultModel, VaultEngine, VaultRepository | Import transactions, cancellation, encrypted storage, backup/restore |
| Photo pipeline | MediaBridge, PhotoResourceWriter, PhotoImportReview | Original resources, cancellable protected streaming, verified optional deletion |
| Browsing | LibraryView, MemoryGrid, MediaBrowser, MediaPreviewStore, FilePreview, LivePhotoPreview | Grid/search/filter, native paging, bounded prepared previews, zoom, paired motion |
| Glass and backgrounds | Calc84Glass, SurfaceAppearanceSettings, Wallpaper, CalcCore/AppearancePolicy | Per-area tints, native/fallback glass, bounded own-video loops, power/accessibility gates and private playback cleanup |
| Visible identity | Calc84Identity, AppBrand, Docs/Brand, Scripts/create_icon.py | Approved purple icon, version/build display, reproducible icon export |
| Selection | GridDragSelection, LibrarySelectionSweep | Horizontal sweep, reversible ranges, edge scrolling and tap/VoiceOver fallback |
| Files picker | BackupChooserView, BackupFolder, BackupFileProbe, RecoveryViews, PrivateSpaceView | Direct file/folder selection, scoped candidate list, verified local copies and clear invalid-selection feedback |
| Export | FilePreview, MediaBridge, PrivatePhotoCopy, DatedPhotoCopy | PhotoKit restoration, original sharing, date-bearing JPEGs and optional metadata-free copies |
| Backup status | BackupStatus, BackupHealthView, VaultSettingsView | Destination-aware summary and recovery-test identity |
| Cloud | CloudBackupModel, CloudDiscovery, CloudBackup, KoofrStore, KoofrDAV, MegaStore, CalcMega | Per-provider policy, paged discovery, upload readback and restore |
| Cloud safeguards | CloudCredentials, CloudHTTP, CloudObjectPath | Per-sign-in upload approval, bounded WebDAV responses, redirect rejection and checks on object names. |
| Transfer testing | CloudProbeTests, Scripts/cloud_probe.py, Scripts/cloud_simulator.sh | [Isolated simulator testing and live test account setup](CLOUD-TESTS.md) |
| Release | Brand.json, verify_release.py, package_release.py | Fresh source-bound tests, build evidence, IPA/source kit |
| Compatibility | Docs/BRANDING.md, SECURITY.md, recover.py | Stable data identity and independent recovery |

Use `Scripts/verify_release.py --ipa --python <recovery-venv-python>` after `Scripts/prepare_mega.py`. The verifier runs the core tests, independent recovery tests and native build sequentially. It rejects source changes during the run. Device checks are a separate layer and are never inferred from a passing build.


## 0.5.0 additions

| Files | Responsibility |
| --- | --- |
| `Sources/CalcCore/CloudSelection.swift` | Provider identities and encrypted, default-deny selection policies |
| `Sources/CalcCore/VaultRepository.swift` | Persist policies; project provider-only encrypted catalogs |
| `Sources/Calc84/CloudSelectionView.swift` | Provider mode, selection/block grids, and gallery bulk actions |
| `Sources/CalcCore/ImportFileList.swift` | Bounded folder enumeration without following links |
| `Sources/Calc84/FileImportReview.swift` | Scoped original access, coordinated snapshots, verified recoverable Trash, confirmation review |
| `Tests/CalcCoreTests/CloudPolicyTests.swift` | Selection privacy, partial recovery, compatibility regression coverage |
| `Tests/CalcCoreTests/ImportFileListTests.swift` | Folder bounds and calculator clear-entry coverage |

Start with README.md and SETUP.md; provider behavior lives in Docs/CLOUD-BACKUP.md,
and reproducible build/recovery steps live in Docs/BUILDING.md.

## 0.5.1 additions

| Files | Responsibility |
| --- | --- |
| `Sources/Calc84/MediaPreviewStore.swift` | Current/neighbor cache, background decoding, bounded prefetch, cancellation and plaintext cleanup |
| `Sources/Calc84/MediaBrowser.swift` | Native horizontal pager, settled-page playback, dedicated Details handle and accessibility controls |
| `Sources/Calc84/BackupChooserView.swift` | Inline recovery file/folder buttons and filename selection after opening a folder |
| `Sources/CalcCore/BackupFileProbe.swift` | Non-downloading folder candidates and content-based backup validation |
| `Tests/CalcCoreTests/BackupFileProbeTests.swift` | Folder enumeration and renamed-backup restore regression checks |

See Docs/UPDATE-0.5.1.md for the iOS/LiveContainer evidence and outstanding phone checks.


## 0.5.2 picker ownership

`BackupInputModel` (BackupChooserView.swift) owns request identity, selections,
folder listing and preparation. `AccessView` and `RecoveryTestView` each retain
one model and attach `backupPicker` to their Form. `BackupInputSection` renders
controls only. `BackupDocumentPicker` cleanup invalidates callbacks without
changing presentation state; only delegate events complete a selection.

## December 2 incoming-share removal

The user chose to remove Share -> Calc84 while retaining the in-app Files picker. `Calc84App` no longer has an incoming URL handler, and the app no longer declares document-handler types. The backup UTType is retained for picker/export compatibility. Share instructions and empty receiving sections are removed. `SharedBackupModel` only loads/discards older staged backups; existing authenticated import/recovery remains available for them. `SharedFilesModel` still stages files selected by the normal picker and preserves its cancellation, retry and pending-copy behavior. No stored inbox is erased automatically.

## Historical 0.5.3 shared-file receipt

`Calc84App.onOpenURL` forwards local file handoffs to the app-owned
`SharedBackupModel` in `SharedBackupView.swift`. Its serial storage actor holds
security scope and coordinates reads into `CalcCore/BackupInbox.swift`.
The inbox publishes one protected encrypted copy atomically, survives relaunch,
and never authenticates/decrypts without an explicit restore/test and secret.
The calculator receives no private filename/status UI. Setup and RecoveryViews
offer receipt instructions and Use Received Backup. BackupInboxTests covers
core persistence, input rejection, interruption, source safety and authentication.


## 0.6.0 visual and backup map

| Change | Primary files |
| --- | --- |
| Six layout names, initial choice, dimensions | `Sources/CalcCore/LibraryPresentation.swift` (`GalleryStyle`) |
| Header, filters, bottom navigation, received card, add routes | `Sources/Calc84/LibraryView.swift` |
| Native reusable grid and timeline mosaics | `Sources/Calc84/MemoryGrid.swift` |
| Album collages | `Sources/Calc84/AlbumLibraryView.swift` |
| Layout, appearance and calculator color preferences; glass fallback | `Sources/Calc84/Appearance.swift` |
| Calculator geometry and session history | `Sources/Calc84/CalculatorView.swift` |
| Four settings destinations | `Sources/Calc84/VaultSettingsView.swift` |
| Authenticated preview and item selection | `Sources/Calc84/BackupImportView.swift` |
| Atomic archive addition and duplicate/cloud policies | `Sources/CalcCore/VaultRepository.swift` |
| Chunked re-encryption without plaintext files | `Sources/CalcCore/VaultStream.swift` |
| Merge regression tests | `Tests/CalcCoreTests/BackupImportTests.swift` |

`galleryStyle` defaults to Clear Glass and remembers later choices. Old
`libraryLayout` is retained but no longer drives the new gallery. Changing a
visual style does not touch media, encryption identifiers, or cloud preferences.

## 0.7.0 fresh-key setup

| Surface or behavior | Primary files |
| --- | --- |
| New key display, saved acknowledgment, last-eight confirmation | `Sources/Calc84/NewRecoveryKeySection.swift`, `Sources/CalcCore/SetupSession.swift` |
| Files setup queue with one old key per backup | `Sources/Calc84/PrivateSpaceView.swift` |
| Setup-owned key shared through cloud navigation | `Sources/Calc84/CloudBackupView.swift` |
| New-destination transaction and re-encryption | `Sources/CalcCore/VaultRepository.swift` (`initializeFromBackups`) |
| File/cloud setup calls; existing access recovery unchanged | `Sources/Calc84/VaultModel.swift`, `Sources/Calc84/CloudBackupModel.swift` |
| Version-aware key help | `Sources/Calc84/VaultSettingsView.swift` |
| Cross-key, rollback, metadata, legacy and empty-source checks | `Tests/CalcCoreTests/FreshLibraryTests.swift`, `Scripts/test_recovery.py` |

The low-level `restore` method remains source-key-preserving for verification,
preview and offline-format compatibility. User-facing new-library setup must
call `initializeFromBackups`. Existing-library `Add from Backup` remains separate.

## 0.8.0 motion and presentation

| Surface or behavior | Primary files |
| --- | --- |
| Native iOS 18 zoom, fallback, dismissal and privacy cleanup | `Sources/Calc84/MediaViewerController.swift` |
| Current thumbnail lookup, viewport retention, grid crossfade | `Sources/Calc84/MemoryGrid.swift` |
| Cached visible items, sections and albums | `Sources/Calc84/LibraryContentStore.swift` |
| Clear Glass highlight and cached-grid wiring | `Sources/Calc84/LibraryView.swift` |
| Paging request/commit arbitration and scroll bounds | `Sources/CalcCore/MediaPagingState.swift` |
| Gesture cancellation, queued requests, viewport regression tests | `Tests/CalcCoreTests/MediaMotionTests.swift` |
| Preparing/authenticating/importing feedback | `Sources/Calc84/OperationProgressView.swift`, `Sources/Calc84/BackupImportView.swift` |

The calculator's existing press feedback, all six layouts, Clear Glass default,
encrypted storage and backup compatibility remain unchanged by the motion work.


### Direct Files and locked reset follow-up

- `SharedFilesImportView.swift`: direct multi-file system picker and existing encrypted inbox staging.
- `BackupImportView.swift`: direct backup picker plus shared-backup route.
- `EraseLibraryView.swift`: typed ERASE plus destructive confirmation; `VaultModel.eraseLockedLibrary` coordinates reset, `VaultRepository.erase(expectedID:)` limits deletion to the confirmed library.
- `VaultResetTests.swift`: old identity rejection, fresh vault keys, external backup preservation.
- `.github/workflows/validate.yml`: core/recovery tests and native compilation without IPA packaging.
