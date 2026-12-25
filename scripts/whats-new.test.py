"""python3 scripts/whats-new.test.py (needs Pillow)"""

import importlib.util
import tempfile
import unittest
from pathlib import Path

from PIL import Image

spec = importlib.util.spec_from_file_location("whats_new", Path(__file__).with_name("whats-new.py"))
whats_new = importlib.util.module_from_spec(spec)
spec.loader.exec_module(whats_new)

CHANGELOG = """# What's new

## 0.2.51 (2026-12-24)

> A headline

### New
- **[Search] Find in the note:** it has its own bar.
- **Tables:** redrawn.
- A plain line.

## 0.2.50 (2026-12-23)

### Fixed
- The caret.
"""


class WhatsNewTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        (self.home / "CHANGELOG.md").write_text(CHANGELOG)
        self.app = {"home": self.home, "stage": (496, 296), "scale": 2, "title": 44, "text": 170}
        self.shot = self.home / "shot.png"
        Image.new("RGB", (1600, 1000), (250, 250, 250)).save(self.shot)

    def draw(self, scheme, title="Find in the note"):
        return whats_new.stage(self.app, scheme, self.shot, (100, 100, 800, 500), "0.2.51", title)

    def test_a_picture_is_named_after_its_title(self):
        # The same words as in ReleaseTourTests.swift: the app looks for this file.
        self.assertEqual(whats_new.slug("Kore’s own bar, in 2 taps"), "kore-s-own-bar-in-2-taps")

    def test_the_feed_puts_each_picture_under_its_highlight(self):
        self.draw("light"), self.draw("dark")
        lines = whats_new.feed(self.home, "0.2.51", "https://example.com/WhatsNew", "https://example.com/own.jpg").splitlines()
        self.assertEqual(lines[0], "## 0.2.51 (2026-12-24)")
        at = lines.index("- **[Search] Find in the note:** it has its own bar.")
        self.assertEqual(
            lines[at + 1],
            "![light](https://example.com/WhatsNew/0.2.51/find-in-the-note-light.jpg)"
            " ![dark](https://example.com/WhatsNew/0.2.51/find-in-the-note-dark.jpg)",
        )
        self.assertEqual(lines[at + 2], "- **Tables:** redrawn.")
        self.assertLess(lines.index("![](https://example.com/own.jpg)"), lines.index("## 0.2.50 (2026-12-23)"))

    def test_the_feed_starts_at_the_version_that_ships(self):
        self.assertTrue(whats_new.feed(self.home, "0.2.50", "https://example.com").startswith("## 0.2.50"))
        with self.assertRaises(SystemExit):
            whats_new.feed(self.home, "0.2.52", "https://example.com")

    def test_a_staged_pair_passes(self):
        self.draw("light"), self.draw("dark")
        self.assertEqual(whats_new.faults(self.app), [])

    def test_a_windows_black_corner_is_refused(self):
        Image.new("RGB", (1600, 1000), (0, 0, 0)).save(self.shot)
        with self.assertRaises(SystemExit):
            self.draw("light")

    def test_what_does_not_fit_is_named(self):
        self.draw("light")
        self.draw("light", "No such title"), self.draw("dark", "No such title")
        Image.new("RGB", (992, 592), (0, 0, 0)).save(self.home / "WhatsNew/0.2.51/tables-light.jpg")
        Image.new("RGB", (500, 300), whats_new.STAGE["dark"]).save(self.home / "WhatsNew/0.2.51/tables-dark.jpg")
        found = "\n".join(whats_new.faults(self.app))
        self.assertIn("find-in-the-note-dark.jpg is missing", found)
        self.assertIn("no-such-title-light.jpg: no highlight", found)
        self.assertIn("tables-light.jpg: its corner is not the light stage", found)
        self.assertIn("tables-dark.jpg: 500 x 300", found)
        self.assertEqual(len(found.splitlines()), 5)


if __name__ == "__main__":
    unittest.main()
