from contextlib import closing, contextmanager
import http.client
import json
from pathlib import Path
import socket
import sqlite3
import os
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

import monitor_feed as feed


SCHEMA = """
CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT, model TEXT, title TEXT,
    started_at REAL, last_activity_at REAL, ended_at REAL, hidden INTEGER DEFAULT 0,
    input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER,
    cache_write_tokens INTEGER, actual_cost_usd REAL, estimated_cost_usd REAL,
    cost_status TEXT, parent_session_id TEXT, cost_source TEXT);
CREATE TABLE gateway_routing (scope TEXT, session_key TEXT, entry_json TEXT);
CREATE TABLE resumable_subagents (state TEXT, owner_pid INTEGER, owner_started_at INTEGER,
    record_json TEXT);
CREATE TABLE session_turn_leases (conversation_id TEXT, holder TEXT, expires_at REAL);
CREATE TABLE messages (content TEXT);
"""

IDS = [f'20261212_101010_{i:06x}' for i in range(10)]


class FeedTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR') or Path.cwd())
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.db = self.home / 'state.db'
        self.writer = sqlite3.connect(self.db)
        self.addCleanup(self.writer.close)
        self.writer.execute('PRAGMA journal_mode=WAL')
        self.writer.executescript(SCHEMA)
        self.now = time.time()

    def row(self, i, *, age=1, ended=False, hidden=0, source='local', parent=None, cost_status='estimated'):
        self.writer.execute('INSERT INTO sessions VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,NULL)', (
            IDS[i], source, 'openai/gpt-6.2-sol', 'private message text', self.now-age-100,
            self.now-age, self.now-age+0.1 if ended else None, hidden, 4, 3, 2, 1, None,
            0.125, cost_status, parent,
        ))
        self.writer.commit()

    def route(self, key, i, scope=''):
        self.writer.execute('INSERT INTO gateway_routing VALUES (?,?,?)', (scope, key, json.dumps({'session_id': IDS[i]})))
        self.writer.commit()

    def child_record(self, i, *, owned=True, expired=False, delegation='d'):
        pid = os.getpid()
        start = int(Path(f'/proc/{pid}/stat').read_bytes().rsplit(b')', 1)[1].split()[19])
        ns = os.stat('/proc/self/ns/pid').st_ino
        self.writer.execute('INSERT INTO resumable_subagents VALUES (?,?,?,?)', (
            'running', pid, start if owned else start-1,
            json.dumps({'session_id': IDS[i], 'delegation_id': delegation, 'goal': 'private message text'}),
        ))
        self.writer.execute('INSERT INTO session_turn_leases VALUES (?,?,?)', (
            IDS[i], f'pid={pid}:pidns={ns}:turn=child:platform=test', self.now-5 if expired else self.now+60,
        ))
        self.writer.commit()

    @contextmanager
    def gateway(self, work, malformed=False, stalled=False):
        path = self.home / 'gateway.sock'
        with socket.socket(socket.AF_UNIX) as server:
            server.bind(str(path))
            server.listen(1)
            received = []
            release = threading.Event()
            def run():
                conn, _ = server.accept()
                with conn, conn.makefile('rb') as f:
                    received.append(json.loads(f.readline()))
                    if stalled:
                        release.wait(3)
                    elif malformed:
                        conn.sendall(b'{no json}\n')
                    else:
                        conn.sendall(json.dumps({'id': 1, 'protocol': 1, 'ok': True,
                            'result': {'pid': os.getpid(), 'active_work': work}}).encode() + b'\n')
            worker = threading.Thread(target=run, daemon=True)
            worker.start()
            try:
                yield
            finally:
                release.set()
                worker.join(2)
                path.unlink()
            self.assertEqual(received, [{'id': 1, 'protocol': 1, 'verb': 'active-work'}])

    def test_snapshot_metadata_only_from_real_wal_reader(self):
        self.row(0)
        self.row(1, ended=True, cost_status='unknown')
        self.row(2, hidden=1)
        self.writer.execute("INSERT INTO messages VALUES ('private secret transcript')")
        self.writer.commit()
        with self.gateway([]):
            result = feed.snapshot(self.home)
        self.assertEqual(set(result), {'version', 'generated_at', 'history_partial', 'sessions'})
        self.assertEqual(result['version'], 1)
        self.assertIs(type(result['generated_at']), int)
        rows = {r['id']: r for r in result['sessions']}
        self.assertEqual(set(rows), {IDS[0], IDS[1]})
        self.assertEqual(rows[IDS[0]], {'id': IDS[0], 'title': 'Hermes session', 'model': 'openai/gpt-6.2-sol',
            'started_at': int(self.now-101), 'updated_at': int(self.now-1), 'status': 'idle',
            'input_tokens': 4, 'output_tokens': 3, 'cache_read_tokens': 2, 'cache_write_tokens': 1,
            'cost_usd': 0.125, 'parent_id': None})
        self.assertEqual(rows[IDS[1]]['status'], 'completed')
        self.assertIsNone(rows[IDS[1]]['cost_usd'])
        self.assertNotIn('private', json.dumps(result))

    def test_live_socket_waiting_route_and_managed_id_override_recency(self):
        self.row(0, age=90000)
        self.row(1)
        self.row(2)
        self.row(3)
        self.row(4)
        self.route('chat:route', 0)
        self.route('chat:route', 0, 'extra')
        self.route('chat:ambiguous', 3)
        self.route('chat:ambiguous', 4, 'extra')
        with self.gateway([{'kind': 'chat', 'session': 'chat:route', 'waiting_for_user': True},
                           {'kind': 'managed', 'session': IDS[1]},
                           {'kind': 'chat', 'session': 'chat:ambiguous'}, {'kind': 'api'}]):
            rows = {r['id']: r['status'] for r in feed.snapshot(self.home, history_hours=1)['sessions']}
        self.assertEqual(rows, {IDS[0]: 'waiting', IDS[1]: 'running', IDS[2]: 'idle', IDS[3]: 'idle', IDS[4]: 'idle'})

    def test_child_session_live_owner_and_lease_not_parent_or_dead_child(self):
        self.row(0, age=100000)
        for i in (1, 2, 3):
            self.row(i, age=100000, source='subagent', parent=IDS[0])
        self.child_record(1)
        self.child_record(2, owned=False)
        self.child_record(3, expired=True, delegation='not-active')
        with self.gateway([{'kind': 'delegation', 'session': IDS[0], 'delegation_id': 'd', 'pid': os.getpid()}]):
            rows = {r['id']: r for r in feed.snapshot(self.home, history_limit=0)['sessions']}
        self.assertEqual(set(rows), {IDS[1]})
        self.assertEqual((rows[IDS[1]]['status'], rows[IDS[1]]['parent_id']), ('running', IDS[0]))
        self.assertNotIn('turn_started_at', rows[IDS[1]])
        with self.gateway([]):
            rows = {r['id']: r for r in feed.snapshot(self.home, history_limit=0)['sessions']}
        self.assertEqual(set(rows), {IDS[1]})

    def test_bounded_history_ignores_stale_gateway_state(self):
        for i in range(5):
            self.row(i, age=i+10)
        self.row(5, age=100000)
        (self.home/'gateway_state.json').write_text(json.dumps({'active_work': [{'kind': 'managed', 'session': IDS[0]}]}))
        with self.gateway([]):
            rows = feed.snapshot(self.home, history_limit=2, history_hours=1)['sessions']
        self.assertEqual([r['id'] for r in rows], IDS[:2])
        self.assertEqual({r['status'] for r in rows}, {'idle'})

    def test_connection_refuses_writes_and_does_not_create_missing_db(self):
        with feed.open_database(self.db) as db:
            with self.assertRaises(sqlite3.OperationalError):
                db.execute('DELETE FROM sessions')
        with self.gateway([]), self.assertRaises(sqlite3.OperationalError):
            feed.snapshot(self.home/'missing', gateway_socket=self.home/'gateway.sock')
        self.assertFalse((self.home/'missing/state.db').exists())

    def request(self, port, method, path, headers):
        conn = http.client.HTTPConnection('127.0.0.1', port, timeout=4)
        with closing(conn):
            conn.putrequest(method, path)
            for k, v in headers:
                conn.putheader(k, v)
            conn.endheaders()
            response = conn.getresponse()
            return response.status, response.getheader('Cache-Control'), json.loads(response.read())

    @contextmanager
    def server(self, login='owner@example.invalid'):
        with feed.make_server(self.home, login=login, port=0) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            try:
                yield server.server_address[1]
            finally:
                server.shutdown()
                worker.join(2)

    def test_http_requires_exactly_one_matching_identity_header(self):
        name, login = 'Tailscale-User-Login', 'owner@example.invalid'
        with self.server(login) as port:
            for headers in ([], [(name, 'wrong@example.invalid')], [(name, login), (name.lower(), login)],
                            [(name, login), (name, 'wrong')], [(name, f'{login}, {login}')]):
                status, cache, body = self.request(port, 'GET', '/v1/snapshot', headers)
                self.assertEqual((status, cache, body), (403, 'no-store', {'error': 'forbidden'}))
            with self.gateway([]):
                self.assertEqual(self.request(port, 'GET', '/v1/snapshot', [(name, login)])[0], 200)
            self.assertEqual(self.request(port, 'GET', '/elsewhere', [(name, login)])[0], 404)
            self.assertEqual(self.request(port, 'POST', '/v1/snapshot', [(name, login)])[0], 405)

    def test_local_mode_is_explicit_and_db_failures_are_generic(self):
        for args in ([], ['--tailscale-login', ''], ['--allow-unauthenticated-local', '--tailscale-login', 'owner']):
            with patch('sys.stderr'), self.assertRaises(SystemExit) as exc:
                feed.parse_args(args)
            self.assertEqual(exc.exception.code, 2)
        self.assertTrue(feed.parse_args(['--allow-unauthenticated-local']).allow_unauthenticated_local)
        with self.server(login=None) as port:
            with self.gateway([]):
                self.assertEqual(self.request(port, 'GET', '/v1/snapshot', [])[0], 200)
            with self.writer:
                self.writer.execute('DROP TABLE sessions')
            with self.gateway([]):
                self.assertEqual(self.request(port, 'GET', '/v1/snapshot', []),
                                 (503, 'no-store', {'error': 'snapshot unavailable'}))


if __name__ == '__main__':
    unittest.main()
