# Files transfer and recovery checks

## Development status

The core can open an encrypted backup from a single file or from a complete set of parts. Existing single-file, connected-folder and cloud formats remain unchanged. The development branch has a shared multi-backup importer. The large-file save choice and the confirmation screen for missing details await separate design review.

## What travels together

A single authenticated catalog covers the whole library. Photos, videos, paired motion, thumbnails, dates, albums, folders, tags, chosen covers and protection flags have the same meaning in a set as in a single archive. A full setup can carry empty albums, empty folders and Recently Deleted items. A selected import into an existing library uses active items and their organization. Neither a file password nor a source recovery key becomes the destination library's new recovery key.

A complete set needs all its files and the original backup password or recovery key. Separate backups can have different credentials. At most 32 logical backups can participate in a setup or import review. All parts of one set count once. Each standalone backup is still one source.

Keep the old phone and the original backup until the complete restore has been checked. Copying one part does not create an independent backup. Splitting also does not reduce total storage.

## Selecting backups on iPhone

On a new installation, turn on **Start from Existing Backups**, tap **Choose Backup Files**, choose the files together in Files, then tap **Open**. With several backups, tap **Open Backups**. In an existing Library, use **+ → From a Backup**, **+ → Import from Files** or **Settings → Backups → Import Backup**. Keep normal documents and encrypted backups in separate selections. **Check a Backup** accepts one complete archive or all parts of one archive.

A single backup keeps the familiar password field. Several backups share a screen for the passwords or recovery keys you supply. Use **Add Password** or **Paste List** with one per line. Supply up to one entry per selected backup at a time. A password that several backups share needs only one entry. Tap **Automatic** to prioritize one or several backups, or **Edit** to select the backups first. Matching stays on this device. Retry never reopens ready backups. The owner must still confirm setup or review and import. Closing the session discards its temporary stages unless they have been handed to setup or review.

A staged setup source retains its authenticated, encrypted scratch library. Setup checks that the header and index still match, reopens it with an in-memory credential, and copies it into a new library with a separate key. A failure in any source leaves the destination unpublished. A new ordinary Files password requires at least 14 characters. It opens only the exported file or its complete numbered set. It cannot be reset by replacing the library recovery key.

## Checking a set on a computer

Keep `Scripts/backup_parts.py` alongside `Scripts/recover.py`. Use the same Python environment as for single-file recovery. To check a directory containing only one complete set, run `python3 Scripts/recover.py "/path/to/set" --verify-only`. Alternatively, provide the parts as separate paths in any order. Use `--output "/path/to/new-directory"` to recover to a new directory. Enter the password or recovery key only at the prompt.

The desktop reader temporarily assembles one encrypted archive before using the existing authenticated reader. Allow room for that file in addition to the recovered files. Missing, mixed and damaged parts stop the operation even in salvage mode. The iPhone reader does not need this extra joined file.

If the pieces themselves pass every checksum but the original archive has lost one of its two authenticated catalogs, the iPhone requires both for a split set. The desktop tool can use the surviving catalog and reports the loss of redundancy. Keep the original parts and verify the recovered files before making a fresh backup. A missing or damaged part cannot be filled in by either catalog.

## Size and integrity

The threshold uses the final encrypted archive size in decimal bytes. The archive includes metadata, encrypted resource framing and paired media. Those bytes can push a library past an exact boundary.

| Finished archive | Transport policy |
| --- | --- |
| Through 4,000,000,000 bytes | One ordinary file |
| Over 4,000,000,000 bytes | Numbered parts with up to 2,000,000,000 bytes of payload each |
| 10,000,000,000 bytes | 5 parts |
| 25,000,000,000 bytes | 13 parts |

Each part has a 128-byte header. It contains the eight bytes `C84PART1`, a 16-byte set UUID, then five big-endian UInt64 values for the one-based number, count, whole length, nominal part width and actual payload length. The next 32 bytes contain the SHA-256 of the payload. The final 32 bytes contain the SHA-256 of the first 96 header bytes. Names, dates, passwords and recovery keys are absent from the header.

Checksums detect transfer errors. Successful recovery still requires the authenticated v3 catalog, record digests and original resource authentication. A saved set's receipt is the digest of the ordered payload bytes with all part headers omitted. It must equal the digest produced while writing the encrypted archive. Never credit an incomplete set as a successful backup.

The reader uses set identity and ordinals, so it works with renamed files and an arbitrary selection order. Missing, repeated, inconsistent or damaged parts fail verification. Reads cross part boundaries directly. The app needs no second joined file for restore. Unrelated existing files and source libraries remain untouched.

Creating an export uses a private encrypted snapshot. As each record joins the archive and passes its digest check, its temporary snapshot file can be released. Preparation space is bounded by the encrypted resources plus the largest encrypted resource, catalog overhead and a reserve. The final destination and any temporary Files provider copies need space separately. A single very large movie may need substantially more preparation space than many smaller files of the same total size.

## Bringing back missing details

When all incoming active originals already match active local media, the core can project missing album memberships, tags and stricter protections. An ordinary empty selection cannot write anything. Only a separate confirmed operation can apply the projection. Matching is based on authenticated original and paired motion bytes. A match in Recently Deleted alone does not qualify.

Existing covers, placements, local favorites, timestamps, location, media bytes and unrelated provider choices stay intact. Hidden matches contribute counts without private titles or thumbnails. The repository rechecks the catalogs, the local match and incoming bytes before a single index commit. A fresh review after success should offer no repeat changes.

## Repeatable large test

Run the ordinary Swift tests and independent recovery tests first. For a separate transfer check, use a disposable checkout with the host math library prepared by `python3 Scripts/prepare_math.py`. Copy `Scripts/QA/LargeBackupRoundTrip.swift` to `Tests/CalcCoreTests/` in that checkout only. The opt-in test fixture stays out of normal test discovery.

```sh
CALC84_CORE_ONLY=1 C84_LARGE_BYTES=32000000 swift test --filter LargeBackupRoundTrip/testFilesRoundTrip
CALC84_CORE_ONLY=1 C84_LARGE_BYTES=25000000000 swift test --filter LargeBackupRoundTrip/testFilesRoundTrip
```

The small run uses shortened parts to exercise 13 boundaries. The full run writes 25 billion synthetic original bytes, checks the source, exports, splits, restores, reopens, merges with an unrelated item and repeats the review. It compares file bytes, cover mappings, organization and protection choices. It releases disposable test copies between stages to bound storage. No real library, cloud account or device is involved. Require the matching `CALC84_LARGE PASS` line for the requested size. A skipped or smaller run supplies no evidence for the 25 GB case.
