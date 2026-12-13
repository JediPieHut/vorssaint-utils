from contextlib import closing, contextmanager
import http.client
import json
from pathlib import Path
import socket
import sqlite3
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch
from types import SimpleNamespace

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

    def test_desktop_dictation_and_background_notices(self):
        self.assertEqual(feed.clean_title('<|speaker:0|> [tsk] Review the latest build'), 'Review the latest build')
        self.assertFalse(feed.clean_title('[ASYNC DELEGATION BATCH COMPLETE — deleg_abc]'))

    def test_title_opt_in_uses_clean_saved_metadata_and_named_projects(self):
        for i, source in enumerate(('local', 'subagent', 'gui', 'kanban', 'telegram', 'cron')):
            self.row(i, source=source, parent=IDS[0] if i == 1 else None)
        with self.writer:
            self.writer.execute('ALTER TABLE sessions ADD COLUMN cwd TEXT')
            self.writer.execute('ALTER TABLE sessions ADD COLUMN project_id TEXT')
            self.writer.executemany('UPDATE sessions SET title=?,cwd=?,project_id=? WHERE id=?', [
                ('[System note: hidden [field] notice]\n[laughs][whisper]Repair the index[/whisper]',
                 '/work/elsewhere', 'p_a', IDS[0]),
                ('[System: switched models…', None, None, IDS[1]),
                ('[pause] <speech> </speech>', '/work/main/docs/child', None, IDS[2]),
                ('[SYSTEM] hidden notice', '/work/mainly', None, IDS[3]),
                ('Roadmap [Q4] and [laugh]notes', '/work/main', 'p_gone', IDS[4]),
                ('Cleanup', '/work/archive/docs', None, IDS[5]),
            ])
        with closing(sqlite3.connect(self.home / 'projects.db')) as projects, projects:
            projects.executescript('''CREATE TABLE projects(id TEXT, name TEXT, archived INTEGER);
                CREATE TABLE project_folders(project_id TEXT, path TEXT);
                INSERT INTO projects VALUES ('p_a','Main',0),('p_b','Docs',0),('p_c','Archive',1);
                INSERT INTO project_folders VALUES ('p_a','/work/main'),('p_b','/work/main/docs'),('p_c','/work/archive');''')
        with self.gateway([]):
            rows = {r['id']: r for r in feed.snapshot(self.home, session_titles=True)['sessions']}
        self.assertEqual([(rows[i]['title'], rows[i].get('project')) for i in IDS[:6]], [
            ('Repair the index', 'Main'), ('Subagent', 'Main'), ('Desktop session', 'Docs'),
            ('Kanban run', None), ('Roadmap [Q4] and notes', 'Main'), ('Cleanup', None),
        ])
        self.assertEqual(rows[IDS[1]]['parent_id'], IDS[0])
        self.assertNotIn('/work/', json.dumps(rows))

    def test_opt_in_on_older_schema_without_projects(self):
        self.row(0, source='tui')
        with self.writer:
            self.writer.execute('UPDATE sessions SET title=?', ('Plan the release ' * 60,))
        with self.gateway([]):
            row, = feed.snapshot(self.home, session_titles=True)['sessions']
        self.assertLessEqual(len(row['title']), 120)
        self.assertTrue(row['title'].startswith('Plan the release'))
        self.assertNotIn('project', row)
        self.assertFalse((self.home / 'projects.db').exists())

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

    def request(self, port, method, path, headers, body=None):
        conn = http.client.HTTPConnection('127.0.0.1', port, timeout=4)
        with closing(conn):
            conn.putrequest(method, path)
            for k, v in headers:
                conn.putheader(k, v)
            conn.endheaders(body)
            response = conn.getresponse()
            raw = response.read()
            return response.status, response.getheader('Cache-Control'), json.loads(raw) if raw else None

    @contextmanager
    def server(self, login='owner@example.invalid', **options):
        with feed.make_server(self.home, login=login, port=0, **options) as server:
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

    def control_file(self):
        path = self.home / 'token'
        path.write_text('a' * 64 + '\n')  # Synthetic fixture only.
        path.chmod(0o600)
        return path

    def test_control_token_file_is_strict_and_requires_tailscale(self):
        token = self.control_file()
        with self.assertRaises(ValueError):
            feed.make_server(self.home, login=None, port=0, control_token_file=token)
        with patch('sys.stderr'), self.assertRaises(SystemExit):
            feed.parse_args(['--allow-unauthenticated-local', '--control-token-file', str(token)])
        for mode, value in ((0o644, ('a'*64+'\n').encode()), (0o600, b'short\n'),
                            (0o600, ('a'*64+'\n\n').encode()), (0o600, b'a'*65536)):
            token.write_bytes(value)
            token.chmod(mode)
            with self.subTest(mode=mode, size=len(value)), self.assertRaises(ValueError):
                feed.make_server(self.home, login='owner', port=0, control_token_file=token)
        token.unlink()
        token.symlink_to(self.home / 'not-a-token')
        with self.assertRaises(ValueError):
            feed.make_server(self.home, login='owner', port=0, control_token_file=token)

    def test_control_routes_are_opt_in_and_have_separate_auth(self):
        identity = [('Tailscale-User-Login', 'owner@example.invalid')]
        bearer = [('Authorization', 'Bearer ' + 'a'*64)]
        mock_inbox = {'version': 1, 'requests': [], 'capabilities': ['approval', 'clarify']}
        with self.server() as port:
            self.assertEqual(self.request(port, 'GET', '/v1/inbox', identity + bearer)[0], 404)
        with self.server(control_token_file=self.control_file()) as port, patch.object(feed, 'load_controls') as load:
            load.return_value = SimpleNamespace(inbox=lambda home, gateway_socket=None: mock_inbox)
            for headers in (identity, bearer, identity + bearer + bearer, identity + identity + bearer,
                            identity + [('Cookie', 'token=' + 'a'*64)],
                            identity + [('Authorization', 'Bearer ' + 'b'*64)]):
                self.assertEqual(self.request(port, 'GET', '/v1/inbox', headers)[0], 403)
            self.assertEqual(self.request(port, 'GET', '/v1/inbox?token=bogus', identity + bearer)[0], 404)
            self.assertEqual(self.request(port, 'GET', '/v1/inbox', identity + bearer
                                          + [('Sec-Fetch-Site', 'same-site')])[0], 403)
            self.assertEqual(self.request(port, 'GET', '/v1/inbox', identity + bearer
                                          + [('Origin', 'https://other.invalid')])[0], 403)
            self.assertEqual(self.request(port, 'OPTIONS', '/v1/respond', identity + bearer)[0], 405)
            self.assertEqual(self.request(port, 'POST', '/v1/inbox', identity + bearer)[0], 405)
            load.assert_not_called()
            self.assertEqual(self.request(port, 'GET', '/v1/inbox', identity + bearer), (200, 'no-store', mock_inbox))
            with self.gateway([]):
                self.assertEqual(self.request(port, 'GET', '/v1/snapshot', identity)[0], 200)
            load.assert_called_once()

    def test_inbox_rejects_bad_backend_output_and_caps_response(self):
        token = self.control_file()
        headers = [('Tailscale-User-Login', 'owner@example.invalid'), ('Authorization', 'Bearer ' + 'a'*64)]
        item = {'session_id': IDS[0], 'request_id': 'request-1', 'kind': 'clarify', 'text': 'Which colour?',
                'choices': ['Blue', 'Red'], 'internal': 'do not expose'}
        with self.server(control_token_file=token) as port, patch.object(feed, 'load_controls') as load:
            backend = load.return_value.inbox
            endpoint = lambda: self.request(port, 'GET', '/v1/inbox', headers)
            backend.return_value = {'version': 1, 'requests': [item], 'capabilities': [], 'raw': 'do not expose'}
            self.assertEqual(endpoint(), (200, 'no-store', {'version': 1, 'capabilities': [],
                                 'requests': [{k: v for k, v in item.items() if k != 'internal'}]}))
            backend.return_value['requests'] = [item | {'choices': None}]
            self.assertEqual(endpoint(), (503, 'no-store', {'error': 'control unavailable'}))
            backend.return_value['requests'] = [item | {'text': '<' * 16384}] * 100
            self.assertEqual(endpoint(), (503, 'no-store', {'error': 'control unavailable'}))
            backend.side_effect = RuntimeError('private upstream text')
            self.assertEqual(endpoint(), (503, 'no-store', {'error': 'control unavailable'}))

    def test_control_post_validates_before_calling_and_requires_confirmation(self):
        origin = 'monitor.example.invalid'
        auth = [('Tailscale-User-Login', 'owner@example.invalid'), ('Authorization', 'Bearer ' + 'a'*64)]
        valid = {'session_id': IDS[0], 'request_id': 'request-1', 'kind': 'approval', 'answer': 'once'}
        data = json.dumps(valid).encode()
        token = self.control_file()
        with self.server(control_token_file=token) as port, patch.object(feed, 'load_controls') as load:
            load.return_value.respond.return_value = {'ok': True}
            load.return_value.inbox.return_value = {'version': 1, 'requests': [], 'capabilities': []}

            def post(body=data, *, origins=('https://' + origin,), type_='application/json', size='auto', extra=()):
                conn = http.client.HTTPConnection('127.0.0.1', port, timeout=4)
                with closing(conn):
                    conn.putrequest('POST', '/v1/respond', skip_host=True)
                    for k, v in [('Host', origin), *auth, *[('Origin', o) for o in origins], *extra]:
                        conn.putheader(k, v)
                    if type_ is not None:
                        conn.putheader('Content-Type', type_)
                    if size is not None:
                        conn.putheader('Content-Length', len(body) if size == 'auto' else size)
                    conn.endheaders(body)
                    response = conn.getresponse()
                    self.assertIsNone(response.getheader('Access-Control-Allow-Origin'))
                    return response.status, json.loads(response.read())

            for bad in ((), ('null',), ('http://' + origin,), ('https://other.invalid',), ('https://' + origin,)*2):
                self.assertEqual(post(origins=bad)[0], 403)
            self.assertEqual(post(extra=[('Sec-Fetch-Site', 'cross-site')])[0], 403)
            self.assertEqual(post(extra=[('Host', origin)])[0], 403)
            self.assertEqual(post(extra=[('Transfer-Encoding', 'chunked')])[0], 400)
            self.assertEqual(post(extra=[('Content-Length', str(len(data)))])[0], 400)
            self.assertEqual(post(type_='text/plain')[0], 415)
            self.assertEqual(post(type_='application/json; charset=latin-1')[0], 415)
            self.assertEqual(post(size=None)[0], 411)
            self.assertEqual(post(size='99999999')[0], 413)
            self.assertEqual(post(size='0')[0], 400)
            for bad in (b'{broken', b'[]', b'\xff', data[:-1] + b', "kind": "clarify"}',
                        *(json.dumps(valid | change).encode() for change in (
                            {'session_id': ''}, {'request_id': ''}, {'answer': 'always'},
                            {'kind': 'reply'}, {'kind': 'steer'}, {'answer': ['once']},
                            {'kind': 'future-action'}, {'secret': 'extra'}, {'kind': 'clarify', 'answer': '\ud800'},
                        ))):
                self.assertEqual(post(bad)[0], 400)
            load.assert_not_called()
            self.assertEqual(post(), (503, {'error': 'control unavailable'}))
            load.return_value.respond.assert_not_called()
            load.return_value.inbox.return_value['capabilities'] = ['approval', 'clarify', 'reply', 'steer']
            self.assertEqual(post(type_='application/json; charset=UTF-8'), (200, {'ok': True}))
            load.return_value.respond.assert_called_once_with(self.home, valid)
            for kind, answer in [('approval', 'deny'), ('clarify', 'Option A'), ('reply', 'Thanks'), ('steer', 'Stop here')]:
                payload = valid | {'kind': kind, 'answer': answer, 'request_id': '' if kind in ('reply', 'steer') else 'request-1'}
                self.assertEqual(post(json.dumps(payload).encode()), (200, {'ok': True}))
                load.return_value.respond.assert_called_with(self.home, payload)
            load.return_value.respond.return_value = {'ok': False, 'text': 'private error text'}
            self.assertEqual(post(), (503, {'error': 'control unavailable'}))
            for error, status in ((ValueError('private error text'), 400), (RuntimeError('private error text'), 503)):
                load.return_value.respond.side_effect = error
                actual, body = post()
                self.assertEqual(actual, status)
                self.assertNotIn('private', json.dumps(body))

    def test_controls_load_sibling_without_sys_path_in_isolated_python(self):
        path = self.home / 'monitor_feed.py'
        path.write_text(Path(feed.__file__).read_text().replace('sys.exit(main())',
            'assert str(Path(__file__).parent) not in sys.path\n'
            '    assert load_controls().inbox(None) == {"version": 1}'))
        (self.home / 'controls.py').write_text('from monitor_feed import external_id\n'
                                              'def inbox(_home):\n'
                                              '    assert external_id(None) is None\n'
                                              '    return {"version": 1}\n')
        result = subprocess.run(['/usr/bin/python3', '-IB', str(path)], text=True,
                                capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_control_listener_bounds_header_bytes_and_total_read_time(self):
        token = self.control_file()
        with patch.object(feed.Handler, 'timeout', 0.3), self.server(control_token_file=token) as port:
            with socket.create_connection(('127.0.0.1', port), timeout=1) as conn:
                conn.sendall(b'GET /v1/inbox HTTP/1.1\r\nX-Oversized: ' + b'x'*32768)
                self.assertEqual(conn.recv(1), b'')
            with socket.create_connection(('127.0.0.1', port), timeout=1) as conn:
                conn.sendall(b'GET /v1/inbox HTTP/1.1\r\nHost: ')
                time.sleep(0.10)
                conn.sendall(b'f')
                time.sleep(0.10)
                conn.sendall(b'o')
                time.sleep(0.15)
                conn.settimeout(0.10)
                self.assertEqual(conn.recv(1), b'')


if __name__ == '__main__':
    unittest.main()
