import runpy
import tempfile
import unittest
from pathlib import Path

import pymupdf as pdf

root = Path(__file__).resolve().parents[1]
prepare = runpy.run_path(str(root / "skills/exam-paper-layout/scripts/duplex.py"))["prepare"]


class DuplexTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)

    def make(self, name, pages, width=1032):
        path = self.base / name
        with pdf.open() as doc:
            for text in pages:
                page = doc.new_page(width=width, height=728)
                if text:
                    page.insert_text((100, 100), text)
            doc.save(str(path))
        return path

    def read(self, name):
        with pdf.open(str(self.base / name)) as doc:
            return [p.get_text().strip() for p in doc]

    def test_pairing(self):
        files = [self.make("exam.pdf", ["a", "b", "c"]), self.make("key.pdf", ["d", "e"])]
        prepare(files, self.base / "auto", "auto")
        self.assertEqual(self.read("auto/duplex.pdf"), ["a", "b", "c", "", "d", "e"])
        for folder, reverse in [("forward", False), ("reverse", True)]:
            prepare(files, self.base / folder, "manual", reverse)
            self.assertEqual(self.read(folder + "/1-front.pdf"), ["a", "d", "c"])
            self.assertEqual(self.read(folder + "/2-back.pdf"), ["e", "b"] if reverse else ["b", "e"])

    def test_single_and_overwrite(self):
        files = [self.make("card.pdf", ["card"])]
        prepare(files, self.base / "single", "manual")
        self.assertFalse((self.base / "single/2-back.pdf").exists())
        with self.assertRaises(FileExistsError):
            prepare(files, self.base / "single", "manual")

    def test_invalid_input(self):
        for path in [self.make("blank.pdf", ["x", ""]), self.make("wrong.pdf", ["x"], 900)]:
            with self.assertRaises(ValueError):
                prepare([path], self.base / "invalid", "auto")
