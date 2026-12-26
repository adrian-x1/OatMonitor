"""Run from the repository root with python3 -B -m unittest discover -s QA/Energy."""
import unittest

from scripts.bench import FIELDS, interval, summarize


class EnergyTests(unittest.TestCase):
    def setUp(self):
        self.a = dict.fromkeys(FIELDS, 0)
        self.b = dict(self.a, ns=2_000_000_000, cpu_ns=88_000_000, cpu_nj=6_000_000,
                      interrupts=12, idle_wakeups=1, instructions=10_000, rss=2**20,
                      footprint=2**19, performance_cpu_ns=12_000_000)

    def test_normalizes_each_counter_by_actual_elapsed_time(self):
        self.assertEqual(interval(self.a, self.b), {
            'seconds': 2, 'cpu_ms_s': 44, 'cpu_mW': 3, 'interrupts_s': 6,
            'idle_wakeups_s': 0.5, 'instructions_s': 5000, 'rss_MiB': 1,
            'footprint_MiB': 0.5, 'performance_cpu_ms_s': 6,
        })

    def test_unavailable_energy_is_not_zero_power(self):
        self.assertIsNone(interval(self.a, dict(self.b, cpu_nj=0))['cpu_mW'])
        self.assertIsNone(summarize([None, 42]))

    def test_rejects_restarts_and_invalid_intervals(self):
        for key, value in [('start', 1), ('pid', 2), ('cpu_ns', -1), ('ns', 0)]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                interval(self.a, dict(self.b, **{key: value}))
