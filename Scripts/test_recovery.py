"""Independent Python recovery checks against fixtures produced by Swift tests."""
import json
import base64
import datetime as dt
import hashlib
import io
import os
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock
from contextlib import redirect_stdout
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from recover import recover, block, number, exact, main

SECRET = "C24144AF-B3E94438-97C89127-E373D053-9F19F720-E47CA588-7C38BF10-14C2AF32"
FIXTURES = Path(os.environ["C84_FIXTURE_DIR"])


class UnicodeFilenameRecoveryTests(unittest.TestCase):
    def test_legacy_and_portable_recovery_accept_unicode_and_budget_output_names(self):
        names = ["e\u0301" * 100 + ".txt", "\u5199" * 100 + ".jpg", "apple-epoch.mov"]
        originals = [b"document", b"photo", b"video"]
        vault_id = "00000000-0000-4000-8000-000000000001"
        salt = bytes(32)
        header = json.dumps({"version": 1, "id": vault_id, "rounds": 600000,
                             "salt": base64.b64encode(salt).decode()}).encode()
        key = hashlib.pbkdf2_hmac("sha256", SECRET.encode(), salt, 600000, 32)
        context = f"Calc84/v1/{vault_id}"

        def seal(key, plaintext, context):
            nonce = os.urandom(12)
            return nonce + AESGCM(key).encrypt(nonce, plaintext, context.encode())

        def sized(data):
            return struct.pack(">Q", len(data)) + data

        items, records, resources = [], [], []
        for index, (name, original) in enumerate(zip(names, originals), start=2):
            ident = f"00000000-0000-4000-8000-{index:012d}"
            encrypted = seal(key, original, f"{context}/{ident}")
            items.append({"id": ident, "name": name, "byteCount": len(original), "added": 700000000})
            records.append({"id": ident, "bytes": len(encrypted), "sha256": hashlib.sha256(encrypted).hexdigest()})
            resources.append(encrypted)
        # Three distinct inputs in both legacy and portable manifests.
        # The first item omits captured. The last has a genuine Jan 1, 2001 date.
        items[1]["captured"] = None
        items[2]["captured"] = 0
        index = seal(key, json.dumps({"version": 1, "items": items}).encode(), context + "/manifest")
        legacy = b"C84B0002" + sized(header) + sized(index) + struct.pack(">Q", len(records))
        legacy += b"".join(record["id"].encode() + sized(data) for record, data in zip(records, resources))

        catalog = json.dumps({"index": base64.b64encode(index).decode(), "records": records,
                              "headerSHA256": hashlib.sha256(header).hexdigest()}).encode()
        catalog_key = HKDF(algorithm=hashes.SHA256(), length=32, salt=vault_id.encode(),
                           info=b"Arithen/backup/v3/catalog").derive(key)
        sealed = seal(catalog_key, catalog, f"Arithen/backup/v3/{vault_id}")
        envelope = json.dumps({"version": 3, "snapshotID": vault_id, "vaultHeader": base64.b64encode(header).decode(),
                               "sealedCatalog": base64.b64encode(sealed).decode()}).encode()
        portable = b"ARITHB03" + sized(envelope) + b"".join(resources) + envelope + struct.pack(">Q", len(envelope)) + b"ARITHEND"

        for label, archive in (("legacy", legacy), ("portable", portable)):
            with self.subTest(format=label), tempfile.TemporaryDirectory() as directory:
                folder = Path(directory)
                if os.name == "nt" and len(str(folder)) < 135:
                    folder = folder / "nested".ljust(135 - len(str(folder)), "d")
                    folder.mkdir()
                source = folder / "backup"
                source.write_bytes(archive)
                self.assertEqual(recover(source, SECRET)["authenticatedRecords"], len(items))
                output = folder / "recovered-originals-with-metadata"
                self.assertEqual(recover(source, SECRET, output)["recoverableResources"], len(items))
                entries = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
                self.assertEqual([item["name"] for item in entries], names)
                for entry, original in zip(entries, originals):
                    exported = output / entry["exportedFilename"]
                    if os.name == "nt":
                        self.assertLessEqual(len(str(exported).encode("utf-16-le")) // 2, 259)
                    self.assertEqual(exported.suffix, Path(entry["name"]).suffix)
                    self.assertLessEqual(len(exported.name.encode("utf-8")), 255)
                    self.assertEqual(exported.read_bytes(), original)
                    self.assertEqual(entry["addedDateUTC"], "2023-03-08T20:26:40+00:00")
                    if entry["name"] == "apple-epoch.mov":
                        self.assertEqual(entry["captureDateUTC"], "2001-01-01T00:00:00+00:00")
                        self.assertEqual(entry["captureDateUnixMs"], 978307200000)
                        self.assertAlmostEqual(exported.stat().st_mtime, 978307200, delta=1)
                    else:
                        self.assertIsNone(entry["captureDateUTC"])
                        self.assertIsNone(entry["captureDateUnixMs"])
                        self.assertAlmostEqual(exported.stat().st_mtime, 1678307200, delta=1)


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.base = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_originals_dates_and_safe_filenames(self):
        output = self.base / "recovered"
        result = recover(FIXTURES / "v2.c84backup", SECRET.lower(), output)
        self.assertEqual(result["authenticatedRecords"], 3)
        records = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(len(records), 3)
        for entry in records:
            file = output / entry["exportedFilename"]
            self.assertEqual(file.parent.resolve(), output.resolve())
            data = file.read_bytes()
            if entry["name"].endswith("AUX.jpg"):
                self.assertEqual(data, b"portable original bytes")
                self.assertAlmostEqual(file.stat().st_mtime, 1680000000, delta=1)
                self.assertEqual(entry["captureDateUTC"], "2023-03-28T10:40:00+00:00")
                self.assertEqual(entry["captureDateUnixMs"], 1680000000000)
            elif entry["name"] == "video.mov":
                self.assertEqual(data, bytes([0xA7]) * (1024 * 1024 + 7))
            else:
                self.assertEqual(entry["name"], "empty.bin")
                self.assertEqual(data, b"")

    def test_legacy_backup(self):
        output = self.base / "legacy"
        result = recover(FIXTURES / "v1.c84backup", "original long password", output)
        self.assertEqual(result["authenticatedRecords"], 1)
        self.assertEqual(next(output.glob("*_legacy.txt")).read_bytes(), b"legacy original bytes")

    def test_multiple_albums_and_tags_survive_independent_recovery(self):
        for archive, secret in (("v2.c84backup", SECRET), ("fresh.c84backup", "F" * 64)):
            output = self.base / archive
            recover(FIXTURES / archive, secret, output)
            records = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
            photo = next(item for item in records if item["name"].endswith("AUX.jpg"))
            self.assertEqual(photo["album"], "Travel")
            self.assertEqual(photo["albums"], ["Travel", "Receipts"])
            self.assertEqual(photo["tags"], ["ticket", "été"])
            self.assertEqual((output / photo["exportedFilename"]).read_bytes(), b"portable original bytes")

    def test_fresh_library_export_uses_destination_key(self):
        # Fixed public fixture key, never real user key material.
        result = recover(FIXTURES / "fresh.c84backup", "F" * 64, self.base / "fresh")
        self.assertEqual(result["authenticatedRecords"], 3)
        records = json.loads((self.base / "fresh" / "metadata.json").read_text(encoding="utf-8"))
        originals = {entry["name"]: (self.base / "fresh" / entry["exportedFilename"]).read_bytes() for entry in records}
        self.assertTrue(originals["../../AUX.jpg"] == b"portable original bytes")
        self.assertTrue(originals["video.mov"] == bytes([0xA7]) * (1024 * 1024 + 7))
        self.assertTrue(originals["empty.bin"] == b"")
        with self.assertRaises(InvalidTag):
            recover(FIXTURES / "fresh.c84backup", SECRET, self.base / "must-not-exist")
        self.assertFalse((self.base / "must-not-exist").exists())

    def test_verify_only_leaves_no_plaintext(self):
        result = recover(FIXTURES / "v2.c84backup", SECRET)
        self.assertIsNone(result["output"])
        self.assertEqual(list(self.base.iterdir()), [])

    def cloud_fixture(self):
        folder = self.base / "cloud"
        (folder / "snapshots").mkdir(parents=True)
        (folder / "objects").mkdir()
        with (FIXTURES / "v2.c84backup").open("rb") as stream:
            exact(stream, 8)
            header = block(stream, 4096); index = block(stream, 4 * 1024**2)
            records = []
            for _ in range(number(stream)):
                ident = exact(stream, 36).decode()
                data = exact(stream, number(stream))
                digest = hashlib.sha256(data).hexdigest()
                (folder / "objects" / f"{ident}-{digest}.enc").write_bytes(data)
                records.append({"id": ident, "bytes": len(data), "sha256": digest})
        catalog = folder / "snapshots" / "test.c84cloud"
        catalog.write_text(json.dumps({"version": 1, "vaultID": json.loads(header)["id"],
            "header": base64.b64encode(header).decode(), "index": base64.b64encode(index).decode(), "records": records}))
        return catalog

    def test_cloud_folder_restores_dates_and_original_bytes(self):
        catalog = self.cloud_fixture()
        output = self.base / "recovered"
        result = recover(catalog, SECRET, output)
        self.assertEqual(result["authenticatedRecords"], 3)
        records = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
        photo = next(item for item in records if item["name"].endswith("AUX.jpg"))
        self.assertEqual((output / photo["exportedFilename"]).read_bytes(), b"portable original bytes")
        self.assertEqual(photo["captureDateUTC"], "2023-03-28T10:40:00+00:00")
        self.assertEqual(photo["captureDateUnixMs"], 1680000000000)

    def test_cloud_damage_and_wrong_key_leave_no_output(self):
        catalog = self.cloud_fixture()
        with self.assertRaises(Exception):
            recover(catalog, "wrong recovery secret", self.base / "output")
        target = next((catalog.parent.parent / "objects").iterdir())
        data = bytearray(target.read_bytes()); data[-1] ^= 1; target.write_bytes(data)
        with self.assertRaises(Exception):
            recover(catalog, SECRET, self.base / "output")
        self.assertFalse((self.base / "output").exists())

    def assert_rejected(self, data, secret=SECRET):
        source = self.base / "bad.c84backup"
        source.write_bytes(data)
        with self.assertRaises(Exception):
            recover(source, secret, self.base / "output")
        self.assertFalse((self.base / "output").exists())
        self.assertEqual(sorted(p.name for p in self.base.iterdir()), ["bad.c84backup"])

    def test_wrong_secret(self):
        self.assert_rejected((FIXTURES / "v2.c84backup").read_bytes(), "incorrect recovery key")

    def test_modified_ciphertext_cleans_partial_output(self):
        data = bytearray((FIXTURES / "v2.c84backup").read_bytes())
        data[-1] ^= 1
        self.assert_rejected(data)

    def test_truncated_backup_cleans_partial_output(self):
        self.assert_rejected((FIXTURES / "v2.c84backup").read_bytes()[:-8])

    def test_trailing_bytes_are_rejected(self):
        self.assert_rejected((FIXTURES / "v2.c84backup").read_bytes() + b"extra")

    def test_oversize_header_is_rejected_without_allocating_it(self):
        self.assert_rejected(b"C84B0002" + struct.pack(">Q", 2**63))

    def test_existing_folder_is_untouched(self):
        output = self.base / "existing"
        output.mkdir()
        keep = output / "keep.txt"
        keep.write_bytes(b"existing data")
        with self.assertRaises(ValueError):
            recover(FIXTURES / "v2.c84backup", SECRET, output)
        self.assertEqual(keep.read_bytes(), b"existing data")
        self.assertEqual(len(list(output.iterdir())), 1)


class SplitRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.output = self.base / "recovered"
        self.folder = self.base / "parts"
        self.archive = (FIXTURES / "v3.c84backup").read_bytes()

    def split(self, payload, folder=None):
        # Independently wrap a real encrypted Swift archive so tests can
        # change one transport field at a time without changing its contents.
        folder = folder or self.folder
        folder.mkdir()
        width = (len(payload) - 5) // 3
        group = os.urandom(16)
        result = []
        for number, offset in enumerate(range(0, len(payload), width), 1):
            data = payload[offset:offset + width]
            header = struct.pack(">8s16sQQQQQ32s", b"C84PART1", group, number, 4, len(payload),
                                 width, len(data), hashlib.sha256(data).digest())
            path = folder / f"renamed-{5 - number}"
            path.write_bytes(header + hashlib.sha256(header).digest() + data)
            result.append(path)
        return result

    def test_swift_writer_with_recovery_key_and_file_password(self):
        if not (FIXTURES / "v3-parts").exists():
            self.skipTest("Regenerate Calc84RecoveryFixtureTests to exercise Swift split output.")
        for folder, password in (("v3-parts", SECRET), ("v3-password-parts", "Synthetic file password")):
            with self.subTest(folder=folder):
                result = recover(FIXTURES / folder, password)
                self.assertTrue(result["complete"])
                self.assertEqual(result["authenticatedRecords"], 3)
                self.assertEqual(result["metadataCopies"], ["front", "footer"])
                self.assertIn("backupCreatedUTC", result)

    def test_unsorted_paths_and_explicit_directory_use_original_v3_recovery(self):
        parts = self.split(self.archive)
        before = [p.read_bytes() for p in parts]
        console = io.StringIO()
        with mock.patch("sys.argv", ["recover.py", *map(str, reversed(parts)), "--verify-only"]), \
             mock.patch("recover.getpass.getpass", return_value=SECRET), redirect_stdout(console):
            self.assertEqual(main(), 0)
        self.assertEqual(json.loads(console.getvalue())["authenticatedRecords"], 3)
        self.assertEqual(list(self.base.iterdir()), [self.folder])
        result = recover(self.folder, SECRET, self.output)
        self.assertTrue(result["complete"])
        entries = json.loads((self.output / "metadata.json").read_text(encoding="utf-8"))
        item = next(x for x in entries if x["name"].endswith("AUX.jpg"))
        self.assertEqual((self.output / item["exportedFilename"]).read_bytes(), b"portable original bytes")
        with self.assertRaises(ValueError):
            recover(parts, SECRET, self.output)
        self.assertEqual([p.read_bytes() for p in parts], before)

    def test_incomplete_duplicate_mixed_and_nonpart_selections_are_refused(self):
        parts = self.split(self.archive)
        other = self.split(self.archive, self.base / "other")
        for selection in ([], parts[-1], parts[:-1], parts + [parts[0]], parts[:2] + other[2:],
                          parts + [FIXTURES / "v3.c84backup"]):
            with self.assertRaises(ValueError):
                recover(selection, SECRET, self.output, salvage=True)
            self.assertFalse(self.output.exists())

    def test_links_are_never_used_as_parts(self):
        parts = self.split(self.archive)
        link = self.base / "link"
        folder_link = self.base / "folder-link"
        try:
            link.symlink_to(parts[0])
            folder_link.symlink_to(self.folder, target_is_directory=True)
        except OSError:
            self.skipTest("This filesystem does not permit creating test symlinks.")
        for selection in ([link, *parts[1:]], link, folder_link):
            with self.assertRaises(ValueError):
                recover(selection, SECRET, self.output)
        self.assertFalse(self.output.exists())

    def test_invalid_transport_sizes_and_checksums_never_reach_extraction(self):
        parts = self.split(self.archive)
        original = parts[1].read_bytes()
        cases = [original[:127], original[:-1], original + b"x"]
        for offset, number in ((24, 0), (32, 551), (40, 1024**4 + 1), (48, 0), (56, 2**64 - 1)):
            changed = bytearray(original)
            struct.pack_into(">Q", changed, offset, number)
            changed[96:128] = hashlib.sha256(changed[:96]).digest()
            cases.append(changed)
        for offset in (96, 130):
            changed = bytearray(original)
            changed[offset] ^= 1
            cases.append(changed)
        with mock.patch("recover.recover_v3", side_effect=AssertionError("Unchecked transport")), \
             mock.patch.object(tempfile, "tempdir", str(self.base)):
            for damaged in cases:
                parts[1].write_bytes(damaged)
                with self.assertRaises(ValueError):
                    recover(parts, SECRET, self.output, salvage=True)
                self.assertEqual(list(self.base.iterdir()), [self.folder])

    def test_valid_part_checksums_cannot_authorize_a_damaged_archive(self):
        damaged = bytearray(self.archive)
        body = 16 + struct.unpack_from(">Q", damaged, 8)[0]
        damaged[body] ^= 1
        parts = self.split(damaged)
        with mock.patch.object(tempfile, "tempdir", str(self.base)):
            with self.assertRaisesRegex(ValueError, "Resource .* damaged"):
                recover(parts, SECRET, self.output)
        self.assertEqual(list(self.base.iterdir()), [self.folder])


class RedundantRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.base = Path(self.temp.name)
        self.data = (FIXTURES / "v3.c84backup").read_bytes()
        self.envelope_size = struct.unpack(">Q", self.data[8:16])[0]
        self.raw = self.data[16:16 + self.envelope_size]
        self.body_start = 16 + self.envelope_size
        self.footer_start = len(self.data) - 16 - self.envelope_size
        self.envelope = json.loads(self.raw)
        # Independent test-only derivation for authenticated malformed fixtures.
        # The real valid fixture itself is always written by Swift, not Python.
        header = json.loads(base64.b64decode(self.envelope["vaultHeader"]))
        compact = SECRET.replace("-", "")
        wrapping = hashlib.pbkdf2_hmac("sha256", compact.encode(), base64.b64decode(header["salt"]), 600000, 32)
        sealed = base64.b64decode(header["wrappedKey"])
        self.key = AESGCM(wrapping).decrypt(sealed[:12], sealed[12:], f'Calc84/v2/{header["id"]}/key'.encode())
        self.catalog_key = HKDF(algorithm=hashes.SHA256(), length=32, salt=self.envelope["snapshotID"].encode(),
                                info=b"Arithen/backup/v3/catalog").derive(self.key)
        self.aad = ("Arithen/backup/v3/" + self.envelope["snapshotID"]).encode()
        sealed = base64.b64decode(self.envelope["sealedCatalog"])
        self.catalog = json.loads(AESGCM(self.catalog_key).decrypt(sealed[:12], sealed[12:], self.aad))

    def tearDown(self):
        self.temp.cleanup()

    def write(self, data, name="source.c84backup"):
        source = self.base / name
        source.write_bytes(data)
        return source

    def assert_rejected(self, data, salvage=False, secret=SECRET):
        source = self.write(data)
        output = self.base / "must-not-exist"
        with self.assertRaises(Exception):
            recover(source, secret, output, salvage=salvage)
        self.assertFalse(output.exists())
        self.assertFalse(any(path.name.startswith(".calc84-recovery-") for path in self.base.iterdir()))

    def rewritten(self, catalog=None, envelope=None, body=None):
        envelope = dict(self.envelope if envelope is None else envelope)
        if catalog is not None:
            nonce = os.urandom(12)
            sealed = nonce + AESGCM(self.catalog_key).encrypt(nonce, json.dumps(catalog).encode(), self.aad)
            envelope["sealedCatalog"] = base64.b64encode(sealed).decode()
        raw = json.dumps(envelope).encode()
        body = self.data[self.body_start:self.footer_start] if body is None else body
        return b"ARITHB03" + struct.pack(">Q", len(raw)) + raw + body + raw + struct.pack(">Q", len(raw)) + b"ARITHEND"

    def test_all_three_portable_suffixes_recover_identical_swift_payloads(self):
        for ext in ("calc84backup", "arithenbackup", "c84backup"):
            with self.subTest(suffix=ext):
                alias = self.base / ("archive." + ext)
                alias.write_bytes(self.data)
                output = self.base / ("recovered-" + ext)
                result = recover(alias, SECRET, output)
                self.assertTrue(result["complete"])
                self.assertEqual(result["authenticatedRecords"], 3)
                metadata = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
                item = next(x for x in metadata if x["name"].endswith("AUX.jpg"))
                self.assertEqual((output / item["exportedFilename"]).read_bytes(), b"portable original bytes")

    def test_swift_v3_originals_dates_locations_and_empty_resource(self):
        output = self.base / "recovered"
        result = recover(FIXTURES / "v3.c84backup", SECRET.lower(), output)
        self.assertTrue(result["complete"])
        self.assertEqual(result["authenticatedRecords"], 3)
        self.assertEqual(result["metadataCopies"], ["front", "footer"])
        created = dt.datetime.fromtimestamp(self.catalog["createdAtUnixSeconds"], dt.timezone.utc).isoformat()
        self.assertEqual(result["backupCreatedUTC"], created)
        self.assertEqual(json.loads((output / "recovery-report.json").read_text())["backupCreatedUTC"], created)
        metadata = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
        photo = next(item for item in metadata if item["name"].endswith("AUX.jpg"))
        self.assertEqual((output / photo["exportedFilename"]).read_bytes(), b"portable original bytes")
        self.assertEqual(photo["captureDateUTC"], "2023-03-28T10:40:00.125000+00:00")
        self.assertEqual(photo["captureDateUnixMs"], 1680000000125)
        self.assertEqual((photo["latitude"], photo["longitude"]), (-33.75, -118.25))
        self.assertEqual(photo["albums"], ["Travel", "Receipts"])
        self.assertEqual(photo["tags"], ["ticket", "été"])
        self.assertAlmostEqual((output / photo["exportedFilename"]).stat().st_mtime, 1680000000.125, delta=0.01)
        video = next(item for item in metadata if item["name"] == "video.mov")
        self.assertEqual((output / video["exportedFilename"]).read_bytes(), bytes([0xA7]) * (1024 * 1024 + 7))
        empty = next(item for item in metadata if item["name"] == "empty.bin")
        self.assertEqual((output / empty["exportedFilename"]).read_bytes(), b"")
        self.assertTrue(json.loads((output / "recovery-report.json").read_text())["complete"])

    def test_earlier_backup_has_no_date_even_after_rename_and_download(self):
        catalog = dict(self.catalog)
        catalog.pop("createdAtUnixSeconds", None)
        source = self.write(self.rewritten(catalog=catalog), "Library-2022-03-04-150000-copy.calc84backup")
        os.utime(source, (1750000000, 1750000000))
        result = recover(source, SECRET)
        self.assertTrue(result["complete"])
        self.assertNotIn("backupCreatedUTC", result)

    def test_footer_recovers_damaged_front_envelope_magic_and_length(self):
        for label, data in (("envelope", bytearray(self.data)), ("magic", bytearray(self.data)),
                            ("length", bytearray(self.data)), ("nonobject-json", bytearray(self.data))):
            with self.subTest(label=label):
                if label == "envelope":
                    data[16] ^= 1
                elif label == "magic":
                    data[0] ^= 1
                elif label == "length":
                    data[8:16] = struct.pack(">Q", 2**63)
                else:
                    data[16:self.body_start] = b"[]" + b" " * (self.envelope_size - 2)
                result = recover(self.write(data), SECRET)
                self.assertTrue(result["complete"])
                self.assertEqual(result["metadataCopies"], ["footer"])
                self.assertIn("redundancyWarning", result)

    def test_front_recovers_damaged_or_missing_footer(self):
        damaged = bytearray(self.data)
        damaged[self.footer_start] ^= 1
        for data in (damaged, self.data[:-8], self.data[:self.footer_start]):
            with self.subTest(size=len(data)):
                result = recover(self.write(data), SECRET)
                self.assertTrue(result["complete"])
                self.assertEqual(result["metadataCopies"], ["front"])

    def test_wrong_key_and_both_damaged_copies_never_salvage(self):
        for salvage in (False, True):
            self.assert_rejected(self.data, salvage=salvage, secret="wrong key")
            damaged = bytearray(self.data)
            damaged[16] ^= 1
            damaged[self.footer_start] ^= 1
            self.assert_rejected(damaged, salvage=salvage)

    def test_damaged_resource_strict_rejection_and_explicit_partial_salvage(self):
        damaged = bytearray(self.data)
        damaged[self.body_start + self.catalog["records"][0]["bytes"] - 1] ^= 1
        self.assert_rejected(damaged)
        output = self.base / "partial"
        result = recover(self.write(damaged), SECRET, output, salvage=True)
        self.assertFalse(result["complete"])
        self.assertEqual(result["status"], "partial")
        self.assertEqual(result["authenticatedRecords"], 2)
        self.assertEqual(result["expectedRecords"], 3)
        self.assertEqual([record["id"] for record in result["omittedRecords"]], [self.catalog["records"][0]["id"]])
        metadata = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(len(metadata), 2)
        self.assertNotIn(self.catalog["records"][0]["id"], {item["id"] for item in metadata})
        self.assertEqual(json.loads((output / "recovery-report.json").read_text())["status"], "partial")

    def test_truncated_body_salvages_only_whole_authenticated_resources(self):
        last = self.catalog["records"][-1]
        data = self.data[:self.footer_start - last["bytes"] + last["bytes"] // 2]
        self.assert_rejected(data)
        output = self.base / "partial"
        result = recover(self.write(data), SECRET, output, salvage=True)
        self.assertFalse(result["complete"])
        self.assertEqual(result["authenticatedRecords"], 2)
        self.assertEqual(result["omittedRecords"][0]["id"], last["id"])
        self.assertFalse(any(path.name.startswith(last["id"]) for path in output.iterdir()))

    def test_disagreeing_authenticated_catalogs_and_extra_bytes_are_rejected(self):
        second = (FIXTURES / "v3-other.c84backup").read_bytes()
        size = struct.unpack(">Q", second[-16:-8])[0]
        ambiguous = self.data[:self.footer_start] + second[-size - 16:]
        for salvage in (False, True):
            self.assert_rejected(ambiguous, salvage=salvage)
            self.assert_rejected(self.data + b"extra", salvage=salvage)
        altered = json.loads(json.dumps(self.catalog))
        altered["index"] = base64.b64encode(bytes(28)).decode()
        damaged_index = self.rewritten(catalog=altered)
        size = struct.unpack(">Q", damaged_index[-16:-8])[0]
        # Authentication of both catalogs must be compared before attempting to
        # decode either index, even when one catalog contains an unusable index.
        self.assert_rejected(damaged_index[:-size - 16] + self.data[self.footer_start:], salvage=True)

    def test_header_binding_rejects_even_valid_rewrapped_header_json(self):
        envelope = dict(self.envelope)
        header = json.loads(base64.b64decode(envelope["vaultHeader"]))
        header["unrecognizedField"] = "Header bytes must be bound even if decoding ignores this field."
        envelope["vaultHeader"] = base64.b64encode(json.dumps(header).encode()).decode()
        self.assert_rejected(self.rewritten(envelope=envelope), salvage=True)

    def test_catalog_hash_and_resource_aead_are_independently_required(self):
        catalog = json.loads(json.dumps(self.catalog))
        digest = catalog["records"][0]["sha256"]
        catalog["records"][0]["sha256"] = ("0" if digest[0] != "0" else "1") + digest[1:]
        result = recover(self.write(self.rewritten(catalog=catalog)), SECRET, salvage=True)
        self.assertFalse(result["complete"])
        self.assertEqual(result["authenticatedRecords"], 2)
        # A matching outer digest still cannot authenticate corrupted ciphertext.
        body = bytearray(self.data[self.body_start:self.footer_start])
        length = self.catalog["records"][0]["bytes"]
        body[length - 1] ^= 1
        catalog["records"][0]["sha256"] = hashlib.sha256(body[:length]).hexdigest()
        result = recover(self.write(self.rewritten(catalog=catalog, body=body)), SECRET, salvage=True)
        self.assertFalse(result["complete"])
        self.assertEqual(result["authenticatedRecords"], 2)

    def test_duplicate_inventory_and_oversized_lengths_are_rejected(self):
        catalog = json.loads(json.dumps(self.catalog))
        catalog["records"][1] = dict(catalog["records"][0])
        self.assert_rejected(self.rewritten(catalog=catalog), salvage=True)
        catalog = json.loads(json.dumps(self.catalog))
        catalog["records"][0]["bytes"] = 2**63
        self.assert_rejected(self.rewritten(catalog=catalog), salvage=True)

    def test_salvage_does_not_overwrite_existing_folder_or_accept_legacy(self):
        output = self.base / "existing"
        output.mkdir()
        keep = output / "keep.txt"
        keep.write_bytes(b"existing data")
        with self.assertRaises(ValueError):
            recover(FIXTURES / "v3.c84backup", SECRET, output, salvage=True)
        self.assertEqual(keep.read_bytes(), b"existing data")
        with self.assertRaises(ValueError):
            recover(FIXTURES / "v2.c84backup", SECRET, self.base / "legacy", salvage=True)
        self.assertFalse((self.base / "legacy").exists())

    def cloud_fixture(self):
        folder = self.base / "cloud-v2"
        (folder / "snapshots").mkdir(parents=True)
        (folder / "objects").mkdir()
        offset = self.body_start
        for record in self.catalog["records"]:
            data = self.data[offset:offset + record["bytes"]]
            offset += record["bytes"]
            (folder / "objects" / f'{record["id"]}-{record["sha256"]}.enc').write_bytes(data)
        header = json.loads(base64.b64decode(self.envelope["vaultHeader"]))
        catalog = folder / "snapshots" / "portable.c84cloud"
        catalog.write_text(json.dumps({"version": 2, "vaultID": header["id"],
            "header": self.envelope["vaultHeader"], "index": self.catalog["index"],
            "records": self.catalog["records"], "archiveEnvelope": base64.b64encode(self.raw).decode()}))
        return catalog

    def test_v2_cloud_snapshot_reassembles_redundant_archive_and_preserves_metadata(self):
        output = self.base / "recovered"
        result = recover(self.cloud_fixture(), SECRET, output)
        self.assertEqual(result["formatVersion"], 3)
        self.assertEqual(result["authenticatedRecords"], 3)
        self.assertEqual(result["metadataCopies"], ["front", "footer"])
        self.assertTrue(result["complete"])
        metadata = json.loads((output / "metadata.json").read_text(encoding="utf-8"))
        photo = next(item for item in metadata if item["name"].endswith("AUX.jpg"))
        self.assertEqual((output / photo["exportedFilename"]).read_bytes(), b"portable original bytes")
        self.assertEqual(photo["captureDateUTC"], "2023-03-28T10:40:00.125000+00:00")
        self.assertEqual(photo["captureDateUnixMs"], 1680000000125)
        self.assertEqual((photo["latitude"], photo["longitude"]), (-33.75, -118.25))

    def test_segmented_cloud_recovers_and_rejects_changed_parts(self):
        catalog = self.cloud_fixture()
        snapshot = json.loads(catalog.read_text())
        record = snapshot["records"][0]
        snapshot.update(version=3, segmentedIDs=[record["id"]])
        catalog.write_text(json.dumps(snapshot))
        obj = catalog.parent.parent / "objects" / f'{record["id"]}-{record["sha256"]}.enc'
        data = obj.read_bytes()
        obj.unlink()
        with mock.patch("recover.CLOUD_PART_BYTES", 16):
            for i in range(0, len(data), 16):
                obj.with_name(f"{obj.name}.part-{i // 16}").write_bytes(data[i:i+16])
            result = recover(catalog, SECRET, self.base / "recovered")
            self.assertTrue(result["complete"])
            obj.with_name(f"{obj.name}.part-0").write_bytes(bytes(16))
            with self.assertRaises(ValueError):
                recover(catalog, SECRET, self.base / "corrupt")
            self.assertFalse((self.base / "corrupt").exists())

    def test_v2_cloud_outer_inventory_tampering_and_missing_objects_leave_no_output(self):
        catalog = self.cloud_fixture()
        snapshot = json.loads(catalog.read_text())
        changed = json.loads(json.dumps(snapshot))
        changed["records"][0]["sha256"] = "0" * 64
        catalog.write_text(json.dumps(changed))
        with self.assertRaises(ValueError):
            recover(catalog, SECRET, self.base / "output")
        self.assertFalse((self.base / "output").exists())
        catalog.write_text(json.dumps(snapshot))
        next((catalog.parent.parent / "objects").iterdir()).unlink()
        with self.assertRaises(Exception):
            recover(catalog, SECRET, self.base / "output")
        self.assertFalse((self.base / "output").exists())

    def test_salvage_command_reports_partial_recovery_and_nonzero_exit(self):
        damaged = bytearray(self.data)
        damaged[self.body_start + self.catalog["records"][0]["bytes"] - 1] ^= 1
        source = self.write(damaged)
        output = self.base / "partial"
        console = io.StringIO()
        with mock.patch("sys.argv", ["recover.py", str(source), "--output", str(output), "--salvage"]), \
             mock.patch("recover.getpass.getpass", return_value=SECRET), redirect_stdout(console):
            self.assertEqual(main(), 2)
        self.assertIn("PARTIAL RECOVERY ONLY", console.getvalue())
        self.assertIn('"complete": false', console.getvalue())


if __name__ == "__main__":
    unittest.main(verbosity=2)
