"""Checks on the router eval datasets (stdlib only, no model needed).

`smoke.jsonl` is illustrative, `real.jsonl` is the independent eval: every
routable category must have at least 5 real prompts and every add-on named in
the labels must exist in the registry.
"""
from __future__ import annotations

import json
import sys
import unittest
from collections import Counter
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO))

from router.registry import Registry  # noqa: E402

EXAMPLES = REPO / "router" / "examples"


def load(name: str) -> list[dict]:
    path = EXAMPLES / name
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


class RealDatasetTest(unittest.TestCase):
    def setUp(self):
        self.rows = load("real.jsonl")
        self.registry = Registry.load()

    def test_every_routable_category_has_at_least_five_real_prompts(self):
        counts = Counter(row.get("category") for row in self.rows)
        for category in self.registry.routable_categories:
            with self.subTest(category=category):
                self.assertGreaterEqual(counts[category], 5, f"{category}: {counts[category]} real prompts")

    def test_labels_are_routable_or_none(self):
        allowed = set(self.registry.routable_categories) | {None}
        for row in self.rows:
            self.assertIn(row.get("category"), allowed, row["text"])

    def test_addons_exist(self):
        known = set(self.registry.addons)
        for row in self.rows:
            for addon in row.get("addons", []):
                self.assertIn(addon, known, f"{addon} in {row['text']!r}")

    def test_no_duplicate_prompts(self):
        counts = Counter(row["text"] for row in self.rows)
        duplicates = [text for text, count in counts.items() if count > 1]
        self.assertEqual(duplicates, [])

    def test_rows_shape(self):
        for row in self.rows:
            self.assertTrue(row.get("text", "").strip(), row)
            self.assertIsInstance(row.get("addons", []), list, row)


if __name__ == "__main__":
    unittest.main()
