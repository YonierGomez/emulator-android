import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from watch_adv import MFR_PREFIX, mfr_for, parse_address  # noqa: E402


class WatchAdvTest(unittest.TestCase):
    def test_layout(self):
        raw = bytes.fromhex(mfr_for("AA:BB:CC:DD:EE:FF"))
        self.assertEqual(len(raw), 17)
        self.assertEqual(raw[:10], MFR_PREFIX)
        self.assertEqual(raw[10:16], bytes.fromhex("aabbccddeeff"))
        self.assertEqual(raw[16], 0)

    def test_filter_bytes_the_app_checks(self):
        raw = bytes.fromhex(mfr_for("01:02:03:04:05:06"))
        self.assertEqual(raw[1], 0x14)
        self.assertIn(raw[6], (0x80, 0x81))

    def test_exact_value(self):
        self.assertEqual(mfr_for("AA:BB:CC:DD:EE:FF"), "08140001000181080007aabbccddeeff00")

    def test_case_and_separators(self):
        self.assertEqual(mfr_for("aa-bb-cc-dd-ee-ff"), mfr_for("AA:BB:CC:DD:EE:FF"))

    def test_default_has_no_address(self):
        self.assertEqual(mfr_for(), "08140001000181080007" + "00" * 6 + "00")

    def test_invalid_addresses(self):
        for bad in ("", "AA:BB:CC:DD:EE", "AA:BB:CC:DD:EE:FF:00", "AA:BB:CC:DD:EE:GG", "AABBCCDDEEFF", "A:B:C:D:E:F"):
            with self.assertRaises(ValueError, msg=bad):
                parse_address(bad)


if __name__ == "__main__":
    unittest.main()
