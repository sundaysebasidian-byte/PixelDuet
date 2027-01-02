import unittest
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import struct
import zipfile

from verify_native_ci import PACKAGE, FILES, PNG_FILES, REQUIRED, native_tests, package, desktop, sha

def event(action, test=None):
    row = {"Action": action, "Package": PACKAGE}
    if test is not None:
        row["Test"] = test
    return row

def sample():
    listing = "TestA\nTestB\nok\t" + PACKAGE + "\t0.001s\n"
    rows = [event("start"), event("run", "TestA"), event("run", "TestA/child"),
            event("pass", "TestA/child"), event("pass", "TestA"),
            event("run", "TestB"), event("pass", "TestB"), event("pass")]
    return listing, rows

class ReceiptTests(unittest.TestCase):
    def test_added_native_test_and_required_child(self):
        ls, rows = sample()
        self.assertEqual(native_tests(ls, rows, {"TestA", "TestA/child"})["topLevel"], 2)
    def test_literal_slash_in_subtest_name(self):
        ls, rows = sample()
        rows[2]["Test"] = rows[3]["Test"] = "TestA/released/canceled_beat"
        self.assertTrue(native_tests(ls, rows, {"TestA/released/canceled_beat"})["pass"])
    def test_missing_listed_test(self):
        ls, rows = sample()
        with self.assertRaises(ValueError):
            native_tests(ls, rows[:5] + rows[-1:], {"TestA"})
    def test_missing_required_child(self):
        ls, rows = sample()
        with self.assertRaises(ValueError):
            native_tests(ls, rows[:2] + rows[4:], {"TestA/child"})
    def test_skipped_failure_or_wrong_package(self):
        ls, rows = sample()
        for action in ("skip", "fail", "build-fail"):
            changed = deepcopy(rows); changed[3]["Action"] = action
            with self.subTest(action=action), self.assertRaises(ValueError):
                native_tests(ls, changed, {"TestA"})
        changed = deepcopy(rows); changed[4]["Package"] = "other/package"
        with self.assertRaises(ValueError):
            native_tests(ls, changed, {"TestA"})
    def test_duplicate_out_of_order_and_missing_terminal(self):
        ls, rows = sample()
        for changed in (rows[:-1], rows[:3] + [rows[2]] + rows[3:],
                        rows[:3] + [rows[4], rows[3]] + rows[5:], rows[:1] + rows[2:]):
            with self.subTest(rows=changed), self.assertRaises(ValueError):
                native_tests(ls, changed, {"TestA"})
    def test_list_guard(self):
        ls, rows = sample()
        for bad in (ls.replace("TestB\n", ""), ls.replace("TestB\n", "TestA\n"),
                    ls.replace("ok\t", ""), ls + "not a native test\n"):
            with self.subTest(listing=bad), self.assertRaises(ValueError):
                native_tests(bad, rows, {"TestA"})
        self.assertEqual(len(REQUIRED), 65)
    def test_package_exact_all_members(self):
        with TemporaryDirectory() as tmp:
            d = Path(tmp)
            for n in FILES:
                (d / n).write_bytes(n.encode())
            z = d / "Pixel-Duet-Windows-x64.zip"
            with zipfile.ZipFile(z, "w") as f:
                for n in FILES:
                    f.write(d / n, n)
            self.assertEqual(set(package(d)["members"]), FILES)
            (d / "recover.cmd").write_bytes(b"changed")
            with self.assertRaises(ValueError):
                package(d)
            with zipfile.ZipFile(z, "a") as f:
                f.writestr("extra.exe", b"unlisted")
            with self.assertRaises(ValueError):
                package(d)
    def test_desktop_exact_executable_and_distinct_click(self):
        # Synthetic receipt/headers only: deliberately not native image validation.
        with TemporaryDirectory() as tmp:
            d = Path(tmp); exe = d / "PixelDuet.exe"; exe.write_bytes(b"candidate")
            receipt = {"Pass": True, "ExecutableSHA256": sha(exe).upper(),
                       "Input": "real cursor, button messages only to test-owned HWNDs",
                       "Resume": "simulated power notification, no machine sleep", "DPI": 96}
            (d / "result.json").write_text(json.dumps(receipt))
            for i, n in enumerate(PNG_FILES):
                (d / n).write_bytes(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + struct.pack(">II", 10, 12) + bytes([i]))
            self.assertTrue(desktop(d, d)["pass"])
            (d / "orange-click.png").write_bytes((d / "orange.png").read_bytes())
            with self.assertRaises(ValueError):
                desktop(d, d)
            exe.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                desktop(d, d)

if __name__ == "__main__":
    unittest.main()
