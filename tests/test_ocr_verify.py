"""Unit tests for the OCR verification harness helpers (stdlib only).

    python3 -m unittest discover -s tests -v
"""
from __future__ import annotations

import sys
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from services.rag import verify  # noqa: E402

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "ocr"


class MaxRssTests(unittest.TestCase):
    def test_parses_gnu_time_output(self) -> None:
        out = (
            "\tCommand being timed: \"./ai parse tests/fixtures/ocr\"\n"
            "\tMaximum resident set size (kbytes): 148736\n"
            "\tExit status: 0\n"
        )
        self.assertEqual(verify.max_rss_kb(out), 148736)

    def test_missing_or_empty_output_returns_none(self) -> None:
        self.assertIsNone(verify.max_rss_kb(""))
        self.assertIsNone(verify.max_rss_kb("Elapsed (wall clock) time: 0:00.01\n"))


class FindMarkerTests(unittest.TestCase):
    def test_matches_body_or_title(self) -> None:
        first = verify.FIXTURE_MARKERS["ocr-table.png"]
        second = verify.FIXTURE_MARKERS["native-text.docx"]
        hits = [
            {"file": "a.md", "title": "Other", "body": "nothing here"},
            {"file": "b.md", "title": first, "body": "table"},
        ]
        self.assertEqual(verify.find_marker(hits, first)["file"], "b.md")
        self.assertEqual(
            verify.find_marker([{"file": "c.md", "title": "t", "body": second}],
                               second)["file"],
            "c.md",
        )

    def test_missing_marker_returns_none(self) -> None:
        marker = verify.FIXTURE_MARKERS["ocr-table.png"]
        self.assertIsNone(verify.find_marker([], marker))
        self.assertIsNone(
            verify.find_marker([{"file": "a.md", "title": "t", "body": "b"}], marker)
        )


class FixtureTests(unittest.TestCase):
    def test_markers_are_distinct(self) -> None:
        markers = list(verify.FIXTURE_MARKERS.values())
        self.assertEqual(len(markers), 2)  # both fixtures must be present, not vacuous
        self.assertEqual(len(set(markers)), len(markers))
        self.assertTrue(all(markers))

    def test_fixtures_exist_and_contain_their_marker(self) -> None:
        for name, marker in verify.FIXTURE_MARKERS.items():
            path = FIXTURES / name
            self.assertTrue(path.is_file(), name)
            self.assertGreater(path.stat().st_size, 0, name)

        png = (FIXTURES / "ocr-table.png").read_bytes()
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")

        with zipfile.ZipFile(FIXTURES / "native-text.docx") as docx:
            document = docx.read("word/document.xml").decode("utf-8")
        self.assertIn(verify.FIXTURE_MARKERS["native-text.docx"], document)


if __name__ == "__main__":
    unittest.main()
