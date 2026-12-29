"""Small trace illustrating Callgrind's separate cost and jump records."""
import unittest
from io import StringIO

from runtime_coverage import measure


CODE = """0000000000600000 <first>:
./maxLogic.EventNexus.Core.pas:42
  600000: jne 600010 <target>
  600002: je 600010 <target>
./maxLogic.EventNexus.Core.pas:43
  600004: jmp 600010 <target>
./maxLogic.EventNexus.Core.pas:44
  600010: jne 600020 <next>
0000000000600020 <unknown>:
  600020: je 600040 <not mapped>
./test.pas:1
  600030: je 600040 <test>
"""
TRACE = """positions: instr
events: Ir
cob=(7) /tmp/MaxEventNexusTests
ob=(4) libc.so
0x600004 8
ob=(7)
0x600000 3
jcnd=2/3 0x600010
0x600000
0x600002 1
0x600010 2
jcnd=2/2 0x600020
0x600010
totals: 14
"""


class CoverageTests(unittest.TestCase):
    def test_sites_and_outcomes(self):
        lines, branches = measure(StringIO(CODE), StringIO(TRACE))
        unit = "maxLogic.EventNexus.Core.pas"
        self.assertEqual(lines, {(unit, 42): True, (unit, 43): False, (unit, 44): True})
        self.assertEqual(branches, {
            (unit, 42, 0x600000): (True, True),
            (unit, 42, 0x600002): (False, True),
            (unit, 44, 0x600010): (True, False),
        })

    def test_unreached_branch(self):
        code = CODE.replace("600004: jmp", "600004: je")
        _, branches = measure(StringIO(code), StringIO(TRACE))
        self.assertEqual(branches["maxLogic.EventNexus.Core.pas", 43, 0x600004], (False, False))

    def test_generic_instances_and_callee_cost(self):
        code = CODE + "./maxLogic.EventNexus.Core.pas:42\n  600050: je 600060 <copy>\n"
        trace = TRACE.replace("totals:", "calls=1 0x600020\n0x600004 7\ntotals:")
        lines, branches = measure(StringIO(code), StringIO(trace))
        self.assertEqual(len(lines), 3)
        self.assertEqual(len(branches), 4)
        self.assertFalse(lines["maxLogic.EventNexus.Core.pas", 43])

    def test_wrong_trace(self):
        for bad in ("events: Ir", "positions: instr", "totals:", "MaxEventNexusTests", "jcnd="):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                measure(StringIO(CODE), StringIO(TRACE.replace(bad, "invalid")))
