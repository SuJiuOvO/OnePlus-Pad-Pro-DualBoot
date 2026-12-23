#!/usr/bin/env python3
"""Unit tests for scripts/fix_sparse_zero_metadata.py and static Python name audit."""

import ast
import builtins
import struct
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPTS_DIR = REPO_ROOT / "scripts"
sys.path.insert(0, str(SCRIPTS_DIR))

import fix_sparse_zero_metadata as mod  # noqa: E402


def build_sparse_image(blk_sz: int, chunks: list[tuple[int, int, bytes]]) -> bytes:
    """Build a valid Android sparse image from (chunk_type, chunk_blocks, payload) tuples."""
    total_blks = sum(blks for _, blks, _ in chunks)
    header = struct.pack(
        "<IHHHHIIII",
        mod.SPARSE_MAGIC,
        1,
        0,
        28,
        12,
        blk_sz,
        total_blks,
        len(chunks),
        0,
    )
    parts = [header]
    for ctype, blks, payload in chunks:
        parts.append(struct.pack("<HHII", ctype, 0, blks, 12 + len(payload)))
        parts.append(payload)
    return b"".join(parts)


def parse_sparse_chunks(data: bytes) -> tuple[tuple[int, ...], list[tuple[int, int, int, bytes]]]:
    hdr = struct.unpack("<IHHHHIIII", data[:28])
    _, _, _, fhdr_sz, chdr_sz, _, _, total_chunks, _ = hdr
    pos = fhdr_sz
    out: list[tuple[int, int, int, bytes]] = []
    for _ in range(total_chunks):
        ctype, res, cblks, csz = struct.unpack("<HHII", data[pos : pos + chdr_sz])
        payload = data[pos + chdr_sz : pos + csz]
        out.append((ctype, res, cblks, payload))
        pos += csz
    assert pos == len(data), f"Trailing bytes: {len(data) - pos}"
    return hdr, out


class TestFixSparseZeroMetadata(unittest.TestCase):
    def test_split_by_metadata_boundaries(self) -> None:
        meta = [(0, 1), (4, 5), (9, 9)]
        self.assertEqual(
            mod.split_by_metadata(0, 10, meta),
            [
                (True, 0, 2),
                (False, 2, 4),
                (True, 4, 6),
                (False, 6, 9),
                (True, 9, 10),
            ],
        )
        self.assertEqual(
            mod.split_by_metadata(2, 4, meta),
            [(False, 2, 4)],
        )

    def test_main_converts_metadata_blocks_in_fill_and_dont_care_to_raw(self) -> None:
        blk_sz = 4096
        total_blks = 12
        # Distinct content per block so we can verify exact raw byte extraction
        raw_blocks = [bytes([i + 1]) * blk_sz for i in range(total_blks)]
        raw_bytes = b"".join(raw_blocks)

        # Layout:
        #   blks 0..1  -> CHUNK_RAW (unchanged)
        #   blks 2..6  -> CHUNK_FILL(0) overlapping metadata blocks 3..4
        #   blks 7..11 -> CHUNK_DONT_CARE overlapping metadata blocks 7 and 10..11
        sparse_bytes = build_sparse_image(
            blk_sz,
            [
                (mod.CHUNK_RAW, 2, raw_blocks[0] + raw_blocks[1]),
                (mod.CHUNK_FILL, 5, struct.pack("<I", 0)),
                (mod.CHUNK_DONT_CARE, 5, b""),
            ],
        )
        meta_ranges = [(0, 1), (3, 4), (7, 7), (10, 11)]

        with tempfile.TemporaryDirectory() as td:
            raw_path = Path(td) / "raw.img"
            sparse_path = Path(td) / "out.sparse.img"
            raw_path.write_bytes(raw_bytes)
            sparse_path.write_bytes(sparse_bytes)

            with (
                mock.patch.object(mod, "collect_metadata_ranges", return_value=meta_ranges),
                mock.patch.object(sys, "argv", ["fix_sparse_zero_metadata.py", str(raw_path), str(sparse_path)]),
            ):
                rc = mod.main()

            self.assertEqual(rc, 0)
            hdr, chunks = parse_sparse_chunks(sparse_path.read_bytes())
            self.assertEqual(hdr[0], mod.SPARSE_MAGIC)
            self.assertEqual(hdr[5], blk_sz)
            self.assertEqual(hdr[6], total_blks)
            self.assertEqual(hdr[7], len(chunks))

            # Expected chunks:
            # 0..1: RAW (2 blks)
            # 2..2: FILL (1 blk)
            # 3..4: RAW (2 blks, exact raw_blocks[3..4])
            # 5..6: FILL (2 blks)
            # 7..7: RAW (1 blk, exact raw_blocks[7])
            # 8..9: DONT_CARE (2 blks)
            # 10..11: RAW (2 blks, exact raw_blocks[10..11])
            self.assertEqual(
                [(c[0], c[2]) for c in chunks],
                [
                    (mod.CHUNK_RAW, 2),
                    (mod.CHUNK_FILL, 1),
                    (mod.CHUNK_RAW, 2),
                    (mod.CHUNK_FILL, 2),
                    (mod.CHUNK_RAW, 1),
                    (mod.CHUNK_DONT_CARE, 2),
                    (mod.CHUNK_RAW, 2),
                ],
            )
            self.assertEqual(chunks[0][3], raw_blocks[0] + raw_blocks[1])
            self.assertEqual(chunks[1][3], struct.pack("<I", 0))
            self.assertEqual(chunks[2][3], raw_blocks[3] + raw_blocks[4])
            self.assertEqual(chunks[3][3], struct.pack("<I", 0))
            self.assertEqual(chunks[4][3], raw_blocks[7])
            self.assertEqual(chunks[5][3], b"")
            self.assertEqual(chunks[6][3], raw_blocks[10] + raw_blocks[11])

            # Confirm zero metadata blocks remain in FILL/DONT_CARE
            cur = 0
            for ctype, _, cblks, _ in chunks:
                if ctype in (mod.CHUNK_FILL, mod.CHUNK_DONT_CARE):
                    segs = mod.split_by_metadata(cur, cur + cblks, meta_ranges)
                    self.assertFalse(any(is_meta for is_meta, _, _ in segs))
                cur += cblks
            self.assertEqual(cur, total_blks)

    def test_all_repo_python_scripts_have_no_undefined_names(self) -> None:
        known_builtins = set(dir(builtins)) | {
            "__name__",
            "__file__",
            "__doc__",
            "__package__",
            "__spec__",
        }
        targets = sorted(SCRIPTS_DIR.rglob("*.py")) + [
            SCRIPTS_DIR / "rootfs_overlay" / "usr" / "local" / "bin" / "caihong-im-auto"
        ]
        for path in targets:
            tree = ast.parse(path.read_text(encoding="utf-8"), str(path))
            defined = set(known_builtins)
            for node in ast.walk(tree):
                if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                    defined.add(node.name)
                elif isinstance(node, ast.Import):
                    defined.update(a.asname or a.name.split(".")[0] for a in node.names)
                elif isinstance(node, ast.ImportFrom):
                    defined.update(a.asname or a.name for a in node.names)
                elif isinstance(node, ast.Name) and isinstance(node.ctx, (ast.Store, ast.Del)):
                    defined.add(node.id)
                elif isinstance(node, ast.arg):
                    defined.add(node.arg)
                elif isinstance(node, ast.ExceptHandler) and node.name:
                    defined.add(node.name)
                elif isinstance(node, (ast.Global, ast.Nonlocal)):
                    defined.update(node.names)
            undefined = [
                (node.lineno, node.id)
                for node in ast.walk(tree)
                if isinstance(node, ast.Name)
                and isinstance(node.ctx, ast.Load)
                and node.id not in defined
            ]
            self.assertEqual(undefined, [], f"Undefined names in {path}: {undefined}")


if __name__ == "__main__":
    unittest.main()
