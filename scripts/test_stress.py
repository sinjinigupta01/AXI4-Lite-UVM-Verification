"""Negative controls for CI evidence."""

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import stress


class StressReportTest(unittest.TestCase):
    row = "STRESS_PASS 1 1024 1024 201 fff f ffffffffffff ffff 3ffff ff"

    def test_corrupt_results(self):
        for output in (
            "",
            self.row + "\n" + self.row,
            self.row + "\n%Error",
            self.row.replace("1024", "1023"),
            self.row.replace("201", "0"),
            self.row.replace("3ffff", "40000"),
            self.row.rsplit(" ", 1)[0],
        ):
            with self.subTest(output=output), self.assertRaises(ValueError):
                stress.parse_result(1, output)

    def test_wrong_seed(self):
        with self.assertRaises(ValueError):
            stress.parse_result(2, self.row)

    def test_repeated_seed(self):
        with self.assertRaisesRegex(SystemExit, "distinct"):
            stress.main([1, 1])

    def test_empty_database(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "empty.dat"
            path.touch()
            with self.assertRaisesRegex(SystemExit, "instrumentation"):
                stress.collect_points(path, {})


if __name__ == "__main__":
    unittest.main()
