import json
import unittest
from unittest.mock import patch

import monitor_feed as feed
import test_monitor_feed as fixtures


class ReviewTest(unittest.TestCase):
    def setUp(self):
        fixture = fixtures.FeedTest()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.f = fixture

    def test_gateway_failure_is_http_503_not_idle(self):
        f = self.f
        f.row(0)
        with f.server(login=None) as port:
            request = lambda: f.request(port, 'GET', '/v1/snapshot', [])
            unavailable = (503, 'no-store', {'error': 'snapshot unavailable'})
            self.assertEqual(request(), unavailable)
            with f.gateway([], malformed=True):
                self.assertEqual(request(), unavailable)
            with f.gateway([None]):
                self.assertEqual(request(), unavailable)
            with f.gateway([], stalled=True), patch.object(feed, 'SOCKET_TIMEOUT', 0.1):
                self.assertEqual(request(), unavailable)
            with f.gateway([]):
                self.assertEqual(request()[0], 200)

    def test_running_and_waiting_turn_start_and_missing_elapsed(self):
        f = self.f
        for i in range(3):
            f.row(i)
        a, b, c = fixtures.IDS[:3]
        with f.gateway([{'kind': 'managed', 'session': a, 'elapsed_s': 7.5},
                        {'kind': 'session', 'session': b, 'waiting_for_user': True, 'elapsed_s': 12},
                        {'kind': 'managed', 'session': c}]):
            result = feed.snapshot(f.home)
        rows = {r['id']: r for r in result['sessions']}
        self.assertAlmostEqual(result['generated_at']-rows[a]['turn_started_at'], 7.5, delta=1)
        self.assertAlmostEqual(result['generated_at']-rows[b]['turn_started_at'], 12, delta=1)
        self.assertNotIn('turn_started_at', rows[c])

    def test_history_uses_updated_at_and_flags_short_or_truncated(self):
        f = self.f
        f.row(0, age=31 * 86400 + 4, ended=True)
        f.writer.execute('UPDATE sessions SET ended_at=? WHERE id=?', (f.now-1, fixtures.IDS[0]))
        f.row(1, age=16 * 86400)
        f.row(2, age=30.5 * 86400)
        f.row(3)
        for options, partial, indices in (({}, False, [0, 3, 1, 2]),
                                           ({'history_limit':2}, True, [0, 3]),
                                           ({'history_hours':1}, True, [0, 3])):
            with f.gateway([]):
                result = feed.snapshot(f.home, **options)
            self.assertIs(result['history_partial'], partial)
            self.assertEqual(set(r['id'] for r in result['sessions']), {fixtures.IDS[i] for i in indices})

    def test_total_cap_includes_live(self):
        f = self.f
        for i in range(4):
            f.row(i, age=i+1)
        with f.gateway([{'kind':'managed','session':fixtures.IDS[3]}]), patch.object(feed, 'MAX_SESSIONS', 3):
            result = feed.snapshot(f.home)
        self.assertTrue(result['history_partial'])
        self.assertEqual([r['id'] for r in result['sessions']], [fixtures.IDS[i] for i in (3, 0, 1)])

    def test_http_marks_partial_when_byte_limit_removes_history(self):
        f = self.f
        for i in range(3):
            f.row(i, age=i+1)
        with f.server(login=None) as port, f.gateway([]), patch.object(feed, 'MAX_SNAPSHOT_BYTES', 450):
            status, _, result = f.request(port, 'GET', '/v1/snapshot', [])
        self.assertEqual(status, 200)
        self.assertTrue(result['history_partial'])
        self.assertEqual([r['id'] for r in result['sessions']], fixtures.IDS[:1])
        self.assertLessEqual(len(json.dumps(result, separators=(',', ':')).encode()), 450)

    def test_child_rollup_uses_parent_direct_cost_only(self):
        f = self.f
        a, b, c, d, e, g = fixtures.IDS[:6]
        f.row(0)
        f.row(1, source='subagent', parent=a)
        f.row(2)
        f.row(3, source='subagent', parent=c, age=40*86400)
        f.row(4)
        f.row(5, source='subagent', parent=e, hidden=1)
        with f.writer:
            f.writer.execute('CREATE TABLE session_model_usage (session_id TEXT, estimated_cost_usd REAL, actual_cost_usd REAL, cost_status TEXT)')
            f.writer.executemany('INSERT INTO session_model_usage VALUES (?,?,?,?)', [
                (a, 0.03125, 0, 'estimated'), (a, 0.0625, 0, None),
            ])
            f.writer.execute('UPDATE sessions SET actual_cost_usd=0.25 WHERE id=?', (e,))
        with f.gateway([]):
            rows = {r['id']: r for r in feed.snapshot(f.home)['sessions']}
        self.assertEqual(rows[a]['cost_usd'], 0.09375)
        self.assertEqual(rows[b]['cost_usd'], 0.125)
        self.assertIsNone(rows[c]['cost_usd'])
        self.assertEqual(rows[e]['cost_usd'], 0.25)
        self.assertNotIn(g, rows)
