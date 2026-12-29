"""Bounded C84PART1 transport reader. Payloads stay encrypted throughout."""
from __future__ import annotations
from contextlib import contextmanager
import hashlib
from itertools import islice
import os
from pathlib import Path
import shutil
import stat
import struct
import tempfile

_HEADER = struct.Struct(">8s16sQQQQQ32s32s")
_MAX_SIZE = 1024**4
_PART_BYTES = 2_000_000_000
_MAX_PARTS = (_MAX_SIZE - 1) // _PART_BYTES + 1


def _linked(info):
    return stat.S_ISLNK(info.st_mode) or (
        getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    )


@contextmanager
def _open_part(path):
    info = path.lstat()
    if _linked(info) or not stat.S_ISREG(info.st_mode):
        raise ValueError("Choose regular backup parts without links or subfolders.")
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    with os.fdopen(os.open(path, flags), "rb") as stream:
        opened = os.fstat(stream.fileno())
        if not stat.S_ISREG(opened.st_mode) or not os.path.samestat(info, opened):
            raise ValueError("A backup part changed while opening it.")
        raw = stream.read(_HEADER.size)
        if len(raw) != _HEADER.size or raw[:8] != b"C84PART1":
            raise ValueError("Choose only the parts of one split Calc84 backup.")
        _, group, number, count, total, width, length, digest, checksum = _HEADER.unpack(raw)
        if not 1 <= number <= count or not 3 <= count <= _MAX_PARTS:
            raise ValueError("Invalid backup part numbering.")
        if (hashlib.sha256(raw[:-32]).digest() != checksum
                or not 32 <= total <= _MAX_SIZE or not 1 <= width <= _PART_BYTES
                or (total > 2 * _PART_BYTES and width != _PART_BYTES)
                or count != (total - 1) // width + 1
                or length != min(width, total - (number - 1) * width)
                or opened.st_size != _HEADER.size + length):
            raise ValueError(f"Damaged header or incorrect size for part {number} of {count}.")
        yield stream, (group, count, total, width), number, length, digest


@contextmanager
def joined_archive(selection):
    """Check all headers before copying. Never use input names to order or write files."""
    if isinstance(selection, Path):
        if _linked(selection.lstat()) or not selection.is_dir():
            raise ValueError("Choose a folder containing one complete set of backup parts.")
        # Do not materialize an entire large folder just to enforce the limit.
        with os.scandir(selection) as entries:
            paths = [Path(entry.path) for entry in islice(entries, _MAX_PARTS + 1)]
    else:
        paths = selection
    pieces = {}
    identity = None
    for path in paths:
        if len(pieces) >= _MAX_PARTS:
            raise ValueError("Too many files for one split backup.")
        path = Path(path)
        with _open_part(path) as (_, group, number, _, digest):
            if identity is None:
                identity = group
            if group != identity:
                raise ValueError("The selected parts belong to different backups.")
            if number in pieces:
                raise ValueError(f"Duplicate backup part {number} of {group[1]}.")
            pieces[number] = path, digest
    if identity is None:
        raise ValueError("No backup parts selected.")
    _, count, total, _ = identity
    missing = [str(n) for n in range(1, count + 1) if n not in pieces]
    if missing:
        raise ValueError(f"Missing backup parts {', '.join(missing)}. Select all {count} parts.")

    with tempfile.TemporaryDirectory(prefix="calc84-parts-") as folder:
        if shutil.disk_usage(folder).free < total:
            raise ValueError("The temporary drive needs space for one complete encrypted backup.")
        target = Path(folder) / "archive.calc84backup"
        with target.open("xb") as output:
            os.chmod(target, 0o600)
            for index in range(1, count + 1):
                path, expected = pieces[index]
                with _open_part(path) as (stream, group, number, remaining, digest):
                    if (group, number, digest) != (identity, index, expected):
                        raise ValueError(f"Part {index} of {count} changed after selection.")
                    check = hashlib.sha256()
                    while remaining:
                        data = stream.read(min(remaining, 1024**2))
                        if not data:
                            raise ValueError(f"Incomplete part {index} of {count}.")
                        check.update(data)
                        output.write(data)
                        remaining -= len(data)
                    if stream.read(1) or check.digest() != expected:
                        raise ValueError(f"Damaged part {index} of {count}.")
            if output.tell() != total:
                raise ValueError("Incorrect split backup size.")
        # Transport checks do not authenticate the archive. The caller uses
        # the same strict v3 recovery path as for a standalone archive.
        yield target
