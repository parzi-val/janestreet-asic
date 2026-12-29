"""Check encoding and useful diagnostics without an HDL simulator."""

from dataclasses import replace
import unittest

from . import CompileError, Drive, Event, Protocol, Rule, Serial, Shift, compile_protocol
from .examples import spi_target


class CompilerTests(unittest.TestCase):
    def setUp(self):
        self.spec = Protocol(0, 0, 1, "idle", ())

    def compile_rules(self, *rules, **config):
        return compile_protocol(replace(self.spec, rules=rules, **config))

    def test_exact_rule_precedes_wildcard_and_all_old_rows_are_cleared(self):
        exact = Rule("idle", Event.RISE, "active", Drive.LOW)
        default = Rule("*", Event.RISE, "idle", Drive.RELEASE)
        program = self.compile_rules(default, exact)
        self.assertEqual([item.rule for item in program.placements], [exact, default])
        self.assertEqual(program.states, ("idle", "active"))
        writes = dict(program.writes)
        self.assertEqual(writes[0x08] >> 7 & 0x7F, 0x7F)
        self.assertEqual(writes[0x09] >> 7 & 0x7F, 0x60)
        self.assertEqual([writes[row] for row in range(0x0A, 0x10)], [0] * 6)

    def test_cold_branch_and_implicit_loops_stay_in_lane_one(self):
        cold = Rule("idle", Event.RISE, "matched", sample=(1, "miss"), sram=True)
        program = self.compile_rules(cold, lane=1, output_pin=5, secondary_pin=1)
        self.assertEqual(program.start, (0x10, 1))
        self.assertEqual(program.stop, (0x10, 2))
        self.assertEqual(program.implicit_sram_rules, 11)
        key = program.placements[0].sram_keys[0]
        self.assertEqual(key, 0xA0)
        word = program.writes[program.writes.index((0x20, key)) + 1][1]
        self.assertEqual(word & 0x7FFF, 0x6201)

    def test_resident_limit_identifies_overflow(self):
        rules = tuple(Rule(f"state_{index}", Event.RISE, "idle") for index in range(9))
        with self.assertRaisesRegex(CompileError, r"needs 9 resident rules.*state_8/RISE"):
            self.compile_rules(*rules)

    def test_incompatible_rules(self):
        tests = (
            ((Rule("idle", Event.RISE, "idle"),) * 2, {}, "duplicate rule"),
            ((Rule("idle", Event.RISE, "idle", shift=Shift.CAPTURE, sram=True),),
             {"serial": Serial(2, 3)}, "must be resident"),
            ((Rule("idle", Event.TIMEOUT, "idle"),), {"secondary_pin": 1}, "unavailable"),
            ((Rule("idle", Event.RISE, "idle", Drive.HIGH),), {"open_drain": True}, "open-drain"),
            ((Rule("*", Event.FALL, "idle"), Rule("idle", Event.FALL, "idle", sram=True)),
             {}, "shadowed"),
            ((Rule("idle", Event.TIMEOUT, "idle", check_start=True, sram=True),),
             {"serial": Serial(2, 3, framing="tx")}, "framed RX SRAM timeout"),
            ((Rule("idle", Event.TIMEOUT, "idle", check_start=True),),
             {"serial": Serial(2, 3, framing="rx")}, "framed RX SRAM timeout"),
        )
        for rules, config, message in tests:
            with self.subTest(message=message), self.assertRaisesRegex(CompileError, message):
                self.compile_rules(*rules, **config)

    def test_lookup_requires_resident_coverage_and_exclusive_bank(self):
        with self.assertRaisesRegex(CompileError, "on FALL needs a resident rule"):
            self.compile_rules(Rule("idle", Event.RISE, "idle"), serial=Serial(2, 3, responses=bytes(256)))
        with self.assertRaisesRegex(CompileError, "owns this lane's SRAM"):
            self.compile_rules(Rule("idle", Event.RISE, "idle", sram=True),
                               serial=Serial(2, 3, responses=bytes(256)))
        program = spi_target(lane=1, responses=bytes(range(256)))
        self.assertEqual(program.implicit_sram_rules, 0)
        self.assertEqual(program.response_words, 128)
        self.assertEqual([data for address, data in program.writes if address == 0x20], [128])
        words = [data for address, data in program.writes if address == 0x21]
        self.assertEqual((len(words), words[0], words[-1]), (128, 0x0100, 0xFFFE))


if __name__ == "__main__":
    unittest.main()
