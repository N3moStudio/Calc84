# Calc84 0.17 release checks

Use disposable libraries. Keep real photos, sign-ins and recovery keys off the test runners. The rows here describe what to test. Record actual passes and gaps separately for each build.

| Area | Required behavior |
| --- | --- |
| Install and update | Clean setup, wrong code and correct code. Upgrade earlier builds in place without clearing the container. Compare original bytes, capture dates, favorites, albums, tags, deletion state, policies, opt-outs and calculator access. |
| Calculator | Basic and scientific key sizes and hit areas, rapid and off-center input, entry editing, Equals, rotation, history, clear confirmation and local copying. |
| Library | Empty, populated, selected and filtered states. Check photos, video, paired motion, documents, metadata, date order, favorites, album editing, search, Recently Deleted and viewer navigation. |
| Visual quality | Small phone, large phone and iPad. Check wrapping, contrast, clipping, separated tap targets, glass fallbacks, larger type, motion, orientation, keyboard and modal dismissal. |
| Menus | Settings, Appearance, Privacy & Access, Backup Status, Files, folder controls, provider menus, reminders, storage, indexing, help, notices and About. Back and Cancel must retain unrelated edits. |
| Backup import | Choose several archives together or append later. Test wrong key, cancelled picker, invalid file, duplicate names, recovery confirmation, storage failure, removal, cancellation, lock and retry. Compare hashes after import. |
| Review | Date-sorted thumbnails and distinct sources. Keep local matches. Skip exact repeats, preserve distinct motion and edited bytes. Changing to manual alone adds zero. Check totals across filters. |
| Export and recovery | Create, verify, cancel and restore Files and legacy backups. Reject damage and wrong keys. Test part recovery separately. Verify encrypted file bytes after saving. |
| Replacement key | Authenticate again, confirm saved key, verify a separate backup, interrupt before commit, reject stale state, preserve original device access and media. Restore old and new archives independently with matching keys. |
| MEGA and Koofr | No automatic enrollment. Verify selection, exclusions, cancellation, failure, resume, account changes, readback, receipt scope and indicator removal only after verification. Keep live provider testing separate from mock transfers. |
| Device package | Confirm bundle ID, arm64, minimum OS, resources, notices, signing state, version and digest against the exact tested revision. Keep the IPA private. |
