#!/usr/bin/env python3
"""Read-only Hermes session snapshots for a local Tailscale Serve backend."""

import argparse
from contextlib import contextmanager, suppress
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import math
import os
from pathlib import Path
import re
import socket
import sqlite3
import struct
import sys
import time
from typing import cast

HOST = '127.0.0.1'
PORT = 18764
ENDPOINT = '/v1/snapshot'
DEFAULT_HISTORY_HOURS = 168
DEFAULT_HISTORY_LIMIT = 100
MAX_HISTORY_LIMIT = 500
MAX_LIVE = 256
SOCKET_TIMEOUT = 1.5
MAX_GATEWAY_REPLY = 1024 * 1024
LOGIN_HEADER = 'Tailscale-User-Login'

# Custom API session IDs can contain arbitrary material. Keep the installed Hermes ID formats.
SESSION_ID = re.compile(r'(?:[0-9]{8}_[0-9]{6}_[a-f0-9]{6,16}|local-[a-f0-9]{64})')
MODEL_ID = re.compile(r'[A-Za-z0-9][A-Za-z0-9_.:+/-]{0,95}')
TOKEN_SHAPE = re.compile(r'(?:^|/)(?:sk[-_]|gh[pousr]_|github_pat_|xox[baprs]-|eyJ)|[A-Za-z0-9_]{32,}', re.I)
TURN_OWNER = re.compile(r'^pid=([0-9]{1,10}):pidns=([0-9]{1,20}):turn=')
TITLES = {'subagent': 'Subagent', 'cron': 'Scheduled run', 'kanban': 'Kanban run',
          'oneshot': 'One-shot run', 'telegram': 'Telegram session'}
ROW_FIELDS = '''id, source, model, started_at, ended_at, last_activity_at, parent_session_id,
    input_tokens, output_tokens, cache_read_tokens, cache_write_tokens,
    actual_cost_usd, estimated_cost_usd, cost_status'''


def gateway_work(path):
    """Ask only the read-only active-work verb; never use the persisted gateway state."""
    deadline = time.monotonic() + SOCKET_TIMEOUT
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(SOCKET_TIMEOUT)
            conn.connect(str(path))
            peer_pid, peer_uid, _ = struct.unpack('3i', conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            if peer_uid != os.getuid() or peer_pid <= 0:
                return []
            conn.sendall(b'{"id":1,"protocol":1,"verb":"active-work"}\n')
            raw = bytearray()
            while len(raw) < MAX_GATEWAY_REPLY:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return []
                conn.settimeout(remaining)
                chunk = conn.recv(min(65536, MAX_GATEWAY_REPLY - len(raw)))
                if not chunk:
                    return []
                raw.extend(chunk)
                if b'\n' in chunk:
                    break
            if b'\n' not in raw:
                return []
            reply = json.loads(raw.partition(b'\n')[0])
            if (not isinstance(reply, dict) or reply.get('ok') is not True
                    or reply.get('id') != 1 or reply.get('protocol') != 1):
                return []
            result = reply.get('result')
            if not isinstance(result, dict) or result.get('pid') != peer_pid:
                return []
            units = result.get('active_work')
            if not isinstance(units, list):
                return []
            return [unit for unit in units if isinstance(unit, dict)][:MAX_LIVE]
    except (OSError, ValueError, RecursionError):
        return []


@contextmanager
def open_database(path):
    # mode=ro preserves WAL visibility. Do not use immutable=1 on a live Hermes store.
    db = sqlite3.connect(path.resolve().as_uri() + '?mode=ro', uri=True, timeout=1.0)
    try:
        db.row_factory = sqlite3.Row
        db.execute('PRAGMA query_only=ON')
        db.execute('BEGIN')
        yield db
    finally:
        db.close()


def schema_tables(db):
    return {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}


def resolved_route(db, key):
    # Multiplex/federated copies can have the same route. Do not pick a target if they disagree.
    matches = db.execute('''SELECT DISTINCT s.id FROM gateway_routing r
        JOIN sessions s ON s.id=CASE WHEN json_valid(r.entry_json)
            THEN json_extract(r.entry_json, '$.session_id') END
        WHERE r.session_key=? LIMIT 2''', (key,)).fetchall()
    return matches[0][0] if len(matches) == 1 else None


def owner_birth(pid):
    try:
        fields = Path(f'/proc/{pid}/stat').read_bytes().rsplit(b')', 1)[1].split()
        return int(fields[19]) if fields[0] not in (b'Z', b'X', b'x') else None
    except (OSError, ValueError, IndexError):
        return None


def live_children(db, now):
    try:
        ns = str(os.stat('/proc/self/ns/pid').st_ino)
    except OSError:
        return
    # The resumable ledger has a process birth stamp; the lease has a namespace and expiry.
    # Read only the session ID from record_json, which also holds private task text.
    births = {}
    rows = db.execute('''SELECT s.id, r.owner_pid, r.owner_started_at, l.holder
        FROM resumable_subagents r
        JOIN sessions s ON s.id=CASE WHEN json_valid(r.record_json)
            THEN json_extract(r.record_json, '$.session_id') END
        JOIN session_turn_leases l ON l.conversation_id=s.id
        WHERE r.state='running' AND s.source='subagent' AND s.ended_at IS NULL
          AND s.hidden=0 AND l.expires_at>? LIMIT ?''', (now, MAX_LIVE))
    for sid, pid, started, holder in rows:
        m = TURN_OWNER.match(holder) if isinstance(holder, str) else None
        if not m or m[2] != ns or int(m[1]) != pid or started is None:
            continue
        if pid not in births:
            births[pid] = owner_birth(pid)
        if births[pid] == started:
            yield sid


def live_statuses(db, units, now):
    tables = schema_tables(db)
    active = {}
    for unit in units:
        kind, sid = unit.get('kind'), unit.get('session')
        if kind not in ('managed', 'session', 'chat') or not isinstance(sid, str) or not sid:
            # A delegation's session names its parent, not the live child.
            continue
        if kind == 'chat':
            sid = resolved_route(db, sid) if 'gateway_routing' in tables else None
        if sid:
            status = 'waiting' if unit.get('waiting_for_user') is True else 'running'
            if active.get(sid) != 'waiting':
                active[sid] = status
    if {'resumable_subagents', 'session_turn_leases'} <= tables:
        for sid in live_children(db, now):
            if len(active) >= MAX_LIVE:
                break
            active.setdefault(sid, 'running')
    return active


def external_id(value):
    if not value:
        return None
    return value if SESSION_ID.fullmatch(value) else 'opaque-' + hashlib.sha256(value.encode()).hexdigest()


def model_id(value):
    return value if (isinstance(value, str) and MODEL_ID.fullmatch(value)
                     and '://' not in value and not TOKEN_SHAPE.search(value)) else 'unknown'


def cost_for(row):
    for value in (row['actual_cost_usd'], row['estimated_cost_usd']
                  if row['cost_status'] in ('estimated', 'included') else None):
        if isinstance(value, (int, float)) and math.isfinite(value) and value >= 0:
            return value
    return None


def session_payload(row, active):
    ended = row['ended_at']
    status = active.get(row['id']) if ended is None else 'completed'
    data = {
        'id': external_id(row['id']), 'title': TITLES.get(row['source'], 'Hermes session'),
        'model': model_id(row['model']), 'started_at': int(row['started_at']),
        'updated_at': int(max(row['started_at'], row['last_activity_at'] or 0, ended or 0)),
        'status': status or 'idle', 'cost_usd': cost_for(row),
        'parent_id': external_id(row['parent_session_id']),
    }
    for field in ('input_tokens', 'output_tokens', 'cache_read_tokens', 'cache_write_tokens'):
        data[field] = max(0, int(row[field] or 0))
    return data


def snapshot(home, *, gateway_socket=None, history_hours=DEFAULT_HISTORY_HOURS, history_limit=DEFAULT_HISTORY_LIMIT):
    units = gateway_work(gateway_socket or (home / 'gateway.sock'))
    now = time.time()
    with open_database(home / 'state.db') as db:
        active = live_statuses(db, units, now)
        ids = json.dumps(list(active))
        live = db.execute(f'''SELECT {ROW_FIELDS} FROM sessions WHERE hidden=0 AND ended_at IS NULL
            AND id IN (SELECT value FROM json_each(?))''', (ids,)).fetchall()
        history = db.execute(f'''SELECT {ROW_FIELDS} FROM sessions WHERE hidden=0
            AND COALESCE(last_activity_at, started_at)>=?
            AND (ended_at IS NOT NULL OR id NOT IN (SELECT value FROM json_each(?)))
            ORDER BY COALESCE(last_activity_at, started_at) DESC, started_at DESC, id LIMIT ?''',
            (now - history_hours * 3600, ids, history_limit)).fetchall()
    groups = (sorted((session_payload(row, active) for row in group),
                     key=lambda s: (-s['updated_at'], s['id'])) for group in (live, history))
    return {'version': 1, 'generated_at': int(now), 'sessions': [item for group in groups for item in group]}


class Handler(BaseHTTPRequestHandler):
    timeout = 3.0

    def log_message(self, format, *args):
        # Request lines and headers are not telemetry.
        pass

    def send_json(self, status, payload):
        body = json.dumps(payload, allow_nan=False, separators=(',', ':')).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Content-Length', str(len(body)))
        if status == 405:
            self.send_header('Allow', 'GET')
        self.end_headers()
        if self.command != 'HEAD':
            with suppress(OSError):
                self.wfile.write(body)

    def send_error(self, code, message=None, explain=None):
        self.send_json(code, {'error': 'invalid request'})

    def handle_endpoint(self):
        server = cast(FeedServer, self.server)
        if server.login is not None and (self.headers.defects
                or self.headers.get_all(LOGIN_HEADER) != [server.login]):
            return self.send_json(403, {'error': 'forbidden'})
        if self.path != ENDPOINT:
            return self.send_json(404, {'error': 'not found'})
        if self.command != 'GET':
            return self.send_json(405, {'error': 'method not allowed'})
        try:
            payload = snapshot(server.home, **server.snapshot_options)
        except (sqlite3.Error, OSError, TypeError, ValueError, OverflowError):
            return self.send_json(503, {'error': 'snapshot unavailable'})
        return self.send_json(200, payload)

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = handle_endpoint


class FeedServer(HTTPServer):
    def __init__(self, address, home, login, snapshot_options):
        self.login = login
        self.home = home
        self.snapshot_options = snapshot_options
        super().__init__(address, Handler)

    def handle_error(self, request, client_address):
        print('Monitor request failed', file=sys.stderr)


def make_server(home, *, login, port=PORT, **snapshot_options):
    return FeedServer((HOST, port), home, login, snapshot_options)


def bounded_int(low, high):
    def parse(value):
        number = int(value)
        if not low <= number <= high:
            raise argparse.ArgumentTypeError(f'expected an integer between {low} and {high}')
        return number
    return parse


def parse_args(args=None):
    parser = argparse.ArgumentParser(description=__doc__)
    auth = parser.add_mutually_exclusive_group(required=True)
    auth.add_argument('--tailscale-login', metavar='LOGIN', help='Require this exact Tailscale-User-Login value')
    auth.add_argument('--allow-unauthenticated-local', action='store_true', help='Allow localhost requests without an identity')
    parser.add_argument('--hermes-home', type=Path, default=Path(os.environ.get('HERMES_HOME') or '~/.hermes'),
                        help='Hermes profile directory (default: HERMES_HOME or ~/.hermes)')
    parser.add_argument('--gateway-socket', type=Path, help='Override the gateway control socket path')
    parser.add_argument('--history-hours', type=bounded_int(1, 720), default=DEFAULT_HISTORY_HOURS)
    parser.add_argument('--history-limit', type=bounded_int(0, MAX_HISTORY_LIMIT), default=DEFAULT_HISTORY_LIMIT)
    options = parser.parse_args(args)
    login = options.tailscale_login
    if login is not None and (',' in login or not re.fullmatch(r'[!-~]{1,254}', login)):
        parser.error('--tailscale-login must be a nonempty ASCII value without spaces or commas')
    return options


def main():
    options = parse_args()
    try:
        with make_server(options.hermes_home.expanduser(), login=options.tailscale_login,
                         gateway_socket=options.gateway_socket.expanduser() if options.gateway_socket else None,
                         history_hours=options.history_hours, history_limit=options.history_limit) as server:
            server.serve_forever()
    except KeyboardInterrupt:
        return 0
    except OSError:
        print(f'Could not listen on {HOST}:{PORT}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
