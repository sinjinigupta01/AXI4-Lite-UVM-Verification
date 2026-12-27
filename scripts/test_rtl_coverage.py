import tempfile
import unittest
from pathlib import Path

from rtl_coverage import CONSTANT_TOGGLES, METRICS, gate_failures, merge, read_database


def row(metric, count, line=1, path="rtl/axi_lite_regs.sv"):
    return f"C '\x01f\x02{path}\x01t\x02{metric}\x01l\x02{line}\x01o\x02point\x01h\x02tb.dut' {count}\n"


class CoverageTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)

    def database(self, name, first, second):
        file = self.root / name
        file.write_text("".join(row(metric, first) + row(metric, second, 2) for metric in METRICS)
                        + row("line", 5, path="tb/tb_top.sv"))
        return file

    def test_union_and_filter(self):
        report = merge([self.database("a.dat", 1, 0), self.database("b.dat", 0, 1)])
        for data in report.values():
            self.assertEqual((data["hit"], data["total"], data["percent"]), (2, 2, 100.0))
            self.assertEqual(data["uncovered"], [])

    def test_missing_points(self):
        report = merge([self.database("a.dat", 1, 0)])
        self.assertEqual(report["expr"]["uncovered"][0]["line"], "2")
        self.assertEqual(report["toggle"]["percent"], 50.0)

    def test_instrumentation_mismatch(self):
        first = self.database("a.dat", 1, 1)
        second = self.database("b.dat", 0, 1)
        second.write_text(second.read_text() + row("expr", 1, 3))
        with self.assertRaisesRegex(ValueError, "point set changed"):
            merge([first, second])

    def test_missing_metric(self):
        file = self.root / "broken.dat"
        file.write_text(row("line", 1))
        with self.assertRaisesRegex(ValueError, "missing branch"):
            read_database(file)

    def test_closure_gate(self):
        report = merge([self.database("a.dat", 1, 1)])
        report["toggle"].update(hit=688, total=692, percent=99.42,
                                uncovered=[{"point": point} for point in CONSTANT_TOGGLES])
        self.assertEqual(gate_failures(report), [])
        report["toggle"]["uncovered"][0]["point"] = "registers[0]:0->1"
        self.assertIn("1 unexpected uncovered toggle points", gate_failures(report))

    def test_duplicate_database(self):
        file = self.database("a.dat", 1, 1)
        with self.assertRaisesRegex(ValueError, "distinct"):
            merge([file, file])


if __name__ == "__main__":
    unittest.main()
