import unittest
from lookahead_program import host_writes, crc8_table


class Sparse(unittest.TestCase):
    def test_banks(self):
        table = crc8_table()
        for lane in [0, 1]:
            for key in range(256):
                old = bytearray(table)
                old[key] ^= 1
                patch = host_writes(0, table, lane=lane, previous=old)
                index = key & ~1
                self.assertEqual(patch[:2], [(32, lane*128 + index//2),
                                             (33, table[index] + 256*table[index+1])])
                self.assertEqual(patch[2:], host_writes(0, table, lane=lane, previous=table))
                self.assertEqual(host_writes(0, table, lane=lane, commands=[key, key ^ 1]), patch)

    def test_cost(self):
        table = crc8_table()
        for options, beats in [({}, 1486), (dict(commands=range(8)), 122),
                               (dict(previous=table), 73), (dict(commands=[49, 17, 33, 1]), 137)]:
            writes = host_writes(0, table, **options)
            self.assertEqual(sum(5 if value < 256 else 11 for _, value in writes), beats)
        for invalid in [dict(commands=[]), dict(commands=[0], feedback=True),
                        dict(previous=b''), dict(commands=[1], previous=table)]:
            with self.assertRaises(ValueError):
                host_writes(0, table, **invalid)


if __name__ == "__main__":
    unittest.main()
