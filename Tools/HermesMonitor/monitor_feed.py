#!/usr/bin/env python3
"""Hermes session snapshots and optional controls behind private Tailscale Serve."""

import argparse
from contextlib import contextmanager, suppress
from functools import lru_cache
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, HTTPServer
from importlib.util import module_from_spec, spec_from_file_location
from io import BufferedReader, RawIOBase
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import socket
import sqlite3
import stat
import struct
import sys
import time
from typing import ClassVar, cast
import unicodedata

HOST = '127.0.0.1'
PORT = 18764
ENDPOINT = '/v1/snapshot'
CONTROL_METHODS = {'/v1/inbox': 'GET', '/v1/respond': 'POST'}
MAX_CONTROL_BODY = 8192
MAX_CONTROL_REQUEST = 32 * 1024
MAX_INBOX_BYTES = 256 * 1024
CONTROL_KINDS = frozenset(('approval', 'clarify', 'reply', 'steer'))
CONTROL_ID = re.compile(r'[!-~]{1,256}')
BEARER = re.compile(r'(?i:Bearer) ([0-9a-fA-F]{64})')
JSON_TYPE = re.compile(r'application/json(?:\s*;\s*charset\s*=\s*(?:utf-8|"utf-8"))?', re.I | re.ASCII)
AUTHORITY = re.compile(r'([A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?)(?::([0-9]{1,5}))?')
DEFAULT_HISTORY_HOURS = 31 * 24
MAX_SESSIONS = 4000
DEFAULT_HISTORY_LIMIT = MAX_SESSIONS
MAX_SNAPSHOT_BYTES = 4 * 1024 * 1024  # HermesSnapshotClient.maximumBytes
REQUEST_TIMEOUT = 3.0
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
RICH_FALLBACKS = {**TITLES, 'local': 'Local session', 'gui': 'Desktop session',
                  'tui': 'Terminal session', 'cli': 'CLI session', 'api': 'API session',
                  'discord': 'Discord session', 'slack': 'Slack session'}
SPEECH_TAG = re.compile(
    r'\[/?(?:pause|long-pause|hum-tune|laugh|chuckle|giggle|cry|tsk|tongue-click|lip-smack|'
    r'breath|inhale|exhale|sighs?|laughs|gasp|excitedly|very slow|sarcastically|soft|whisper|loud|'
    r'build-intensity|decrease-intensity|higher-pitch|'
    r'lower-pitch|slow|fast|sing-song|singing|laugh-speak|emphasis|speech|voice|voice message)\]'
    r'|</?(?:break|prosody|say-as|speak|speech|voice|soft|whisper|loud|build-intensity|decrease-intensity|'
    r'higher-pitch|lower-pitch|slow|fast|sing-song|singing|laugh-speak|emphasis)\b(?:\s[^<>]*)?/?>', re.I)
SYSTEM_LINE = re.compile(r'^\s*\[(?:system(?: note)?\s*(?::|\])|runtime note\s*:|context (?:compaction|summary)\b|'
                         r'(?:the user sent a voice message|voice message could not be transcribed)\b)', re.I)
INLINE_NOTICE = re.compile(r'^\s*\[(?:system(?: note)?\s*:|runtime note\s*:|the user sent a voice message\s*:|'
                           r'voice message could not be transcribed\b)', re.I)
NOTICE_WRAPPER = re.compile(r'<(system-reminder|task-notification|system)\b[^>]*>.*?(?:</\1\s*>|\Z)', re.I | re.S)
MAX_LABEL_LENGTH = 120
ROW_FIELDS = '''id, source, model, started_at, ended_at, last_activity_at, parent_session_id,
    input_tokens, output_tokens, cache_read_tokens, cache_write_tokens,
    actual_cost_usd, estimated_cost_usd, cost_status,
    (cost_source='subagent' OR EXISTS(SELECT 1 FROM sessions child
        WHERE child.parent_session_id=s.id AND child.source='subagent')) AS may_include_child_cost'''
UPDATED_AT = 'MAX(started_at, COALESCE(last_activity_at, 0), COALESCE(ended_at, 0))'


class GatewayUnavailable(OSError):
    pass


class ControlConfigurationError(ValueError):
    pass


def gateway_work(path):
    """Ask only the read-only active-work verb; never use the persisted gateway state."""
    deadline = time.monotonic() + SOCKET_TIMEOUT
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(SOCKET_TIMEOUT)
            conn.connect(str(path))
            peer_pid, peer_uid, _ = struct.unpack('3i', conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            if peer_uid != os.getuid() or peer_pid <= 0:
                raise GatewayUnavailable
            conn.sendall(b'{"id":1,"protocol":1,"verb":"active-work"}\n')
            raw = bytearray()
            while len(raw) < MAX_GATEWAY_REPLY:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise GatewayUnavailable
                conn.settimeout(remaining)
                chunk = conn.recv(min(65536, MAX_GATEWAY_REPLY - len(raw)))
                if not chunk:
                    raise GatewayUnavailable
                raw.extend(chunk)
                if b'\n' in chunk:
                    break
            if b'\n' not in raw:
                raise GatewayUnavailable
            reply = json.loads(raw.partition(b'\n')[0])
            if (not isinstance(reply, dict) or reply.get('ok') is not True
                    or type(reply.get('id')) is not int or reply['id'] != 1
                    or type(reply.get('protocol')) is not int or reply['protocol'] != 1):
                raise GatewayUnavailable
            result = reply.get('result')
            if not isinstance(result, dict) or result.get('pid') != peer_pid:
                raise GatewayUnavailable
            units = result.get('active_work')
            if not isinstance(units, list):
                raise GatewayUnavailable
            for unit in units:
                if not isinstance(unit, dict) or not isinstance(unit.get('kind'), str) or not unit['kind']:
                    raise GatewayUnavailable
                if unit['kind'] in ('chat', 'managed', 'session') and (
                        not isinstance(unit.get('session'), str) or not unit['session']):
                    raise GatewayUnavailable
            return units
    except (OSError, ValueError, RecursionError):
        raise GatewayUnavailable('gateway active-work is unavailable') from None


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
          AND s.hidden=0 AND l.expires_at>?''', (now,))
    for sid, pid, started, holder in rows:
        m = TURN_OWNER.match(holder) if isinstance(holder, str) else None
        if not m or m[2] != ns or int(m[1]) != pid or started is None:
            continue
        if pid not in births:
            births[pid] = owner_birth(pid)
        if births[pid] == started:
            yield sid


def live_statuses(db, tables, units, now):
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
            elapsed = unit.get('elapsed_s')
            turn_started = now - elapsed if type(elapsed) in (float, int) and 0 <= elapsed <= now else None
            old_status, old_started = active.get(sid, ('running', None))
            active[sid] = ('waiting' if 'waiting' in (old_status, status) else 'running',
                           turn_started if turn_started is not None else old_started)
    if {'resumable_subagents', 'session_turn_leases'} <= tables:
        for sid in live_children(db, now):
            active.setdefault(sid, ('running', None))
    return active


def external_id(value):
    if not value:
        return None
    return value if SESSION_ID.fullmatch(value) else 'opaque-' + hashlib.sha256(value.encode()).hexdigest()


def model_id(value):
    return value if (isinstance(value, str) and MODEL_ID.fullmatch(value)
                     and '://' not in value and not TOKEN_SHAPE.search(value)) else 'unknown'


def usd(value):
    return value if isinstance(value, (int, float)) and 0 <= value <= 1_000_000_000 else None


def cost_for(db, tables, row):
    actual = usd(row['actual_cost_usd'])
    if actual is not None:
        return actual  # Hermes rolls children into estimated cost only.
    if not row['may_include_child_cost']:
        return usd(row['estimated_cost_usd']) if row['cost_status'] in ('estimated', 'included') else None
    if 'session_model_usage' not in tables:
        return None
    # Per-model entries are incremental usage. Parent rollups affect absolute estimates.
    own = []
    for estimate, actual, status in db.execute('''SELECT estimated_cost_usd, actual_cost_usd, cost_status
            FROM session_model_usage WHERE session_id=?''', (row['id'],)):
        if usd(actual) and actual > 0:
            own.append(actual)
        elif status in ('estimated', 'included') or (status is None and usd(estimate) and estimate > 0):
            if (cost := usd(estimate)) is not None:
                own.append(cost)
    return usd(math.fsum(own)) if own else None


def session_payload(db, tables, row, active):
    ended = row['ended_at']
    status, turn_started = active.get(row['id'], ('idle', None)) if ended is None else ('completed', None)
    data = {
        'id': external_id(row['id']), 'title': TITLES.get(row['source'], 'Hermes session'),
        'model': model_id(row['model']), 'started_at': int(row['started_at']),
        'updated_at': int(max(row['started_at'], row['last_activity_at'] or 0, ended or 0)),
        'status': status, 'cost_usd': cost_for(db, tables, row),
        'parent_id': external_id(row['parent_session_id']),
    }
    for field in ('input_tokens', 'output_tokens', 'cache_read_tokens', 'cache_write_tokens'):
        data[field] = max(0, int(row[field] or 0))
    if turn_started is not None:
        data['turn_started_at'] = turn_started
    return data


def display_label(value):
    if not isinstance(value, str):
        return ''
    text = ''.join(' ' if c.isspace() else c for c in value
                   if c.isspace() or unicodedata.category(c) not in ('Cc', 'Cf', 'Cs'))
    text = ' '.join(text.split())
    return text if len(text) <= MAX_LABEL_LENGTH else text[:MAX_LABEL_LENGTH - 1].rstrip() + '…'


def clean_title(value):
    if not isinstance(value, str):
        return ''
    value = re.sub(r'<\|speaker:\d+\|>', '', value, flags=re.I)
    value = NOTICE_WRAPPER.sub('', SPEECH_TAG.sub('', value))
    if value.lstrip().upper().startswith(('[ASYNC DELEGATION BATCH COMPLETE', '[INTERNAL NOTIFICATION')):
        return ''
    lines = []
    for line in value.splitlines():
        # Keep text after closed notices, but discard unfinished/system-only material.
        while (match := INLINE_NOTICE.match(line)) is not None:
            depth = 1
            for position in range(match.end(), len(line)):
                depth += (line[position] == '[') - (line[position] == ']')
                if depth == 0:
                    line = line[position + 1:]
                    break
            if depth:
                return display_label(' '.join(lines))
        if SYSTEM_LINE.match(line):
            break
        lines.append(line)
    title = display_label(' '.join(lines))
    return title if any(c.isalnum() for c in title) else ''


def project_paths(home):
    try:
        with open_database(home / 'projects.db') as db:
            names = {pid: label for pid, name in db.execute('SELECT id, substr(name, 1, 512) FROM projects WHERE archived=0')
                     if (label := display_label(name))}
            paths = {}
            for pid, path in db.execute('SELECT project_id, path FROM project_folders'):
                if pid in names and (folder := workspace_path(path)) is not None:
                    paths.setdefault(folder, set()).add(pid)
            return names, paths
    except (OSError, sqlite3.Error):
        return {}, {}


def workspace_path(value):
    if isinstance(value, str) and value.startswith('/') and '\x00' not in value:
        return PurePosixPath(os.path.normpath(value))
    return None


def enrich_sessions(db, home, rows, sessions, metadata_fields):
    names, paths = project_paths(home)
    parents = {row['id']: row for row in rows}

    def project_for(row):
        seen = set()
        for _ in range(16):
            if row is None or row['id'] in seen:
                return None
            seen.add(row['id'])
            if row['project_id'] in names:
                return names[row['project_id']]
            folder = workspace_path(row['cwd'])
            if folder is not None:
                for candidate in (folder, *folder.parents):
                    if ids := paths.get(candidate):
                        return names[next(iter(ids))] if len(ids) == 1 else None
            parent_id = row['parent_session_id']
            if not parent_id:
                return None
            if parent_id not in parents:
                parents[parent_id] = db.execute(f'''SELECT id, parent_session_id, {metadata_fields}
                    FROM sessions WHERE id=? AND hidden=0''', (parent_id,)).fetchone()
            row = parents[parent_id]
        return None

    for row, data in zip(rows, sessions):
        data['title'] = clean_title(row['saved_title']) or RICH_FALLBACKS.get(row['source'], data['title'])
        if names and (project := project_for(row)):
            data['project'] = project


def snapshot(home, *, gateway_socket=None, history_hours=DEFAULT_HISTORY_HOURS, history_limit=DEFAULT_HISTORY_LIMIT,
             session_titles=False):
    units = gateway_work(gateway_socket or (home / 'gateway.sock'))
    now = time.time()
    with open_database(home / 'state.db') as db:
        tables = schema_tables(db)
        active = live_statuses(db, tables, units, now)
        ids = json.dumps(list(active))
        fields = ROW_FIELDS
        metadata_fields = None
        if session_titles:
            columns = {row['name'] for row in db.execute('PRAGMA table_info(sessions)')}
            title_field = 'substr(title, 1, 2048)' if 'title' in columns else 'NULL'
            metadata_fields = ', '.join(name if name in columns else f'NULL AS {name}' for name in ('cwd', 'project_id'))
            fields += f', {title_field} AS saved_title, {metadata_fields}'
        live = db.execute(f'''SELECT {fields} FROM sessions s WHERE hidden=0 AND ended_at IS NULL
            AND id IN (SELECT value FROM json_each(?))
            ORDER BY CAST({UPDATED_AT} AS INTEGER) DESC, id LIMIT ?''', (ids, MAX_SESSIONS + 1)).fetchall()
        live_partial = len(live) > MAX_SESSIONS
        live = live[:MAX_SESSIONS]
        history_limit = min(history_limit, MAX_SESSIONS - len(live))
        history = db.execute(f'''SELECT {fields} FROM sessions s WHERE hidden=0
            AND {UPDATED_AT}>=?
            AND (ended_at IS NOT NULL OR id NOT IN (SELECT value FROM json_each(?)))
            ORDER BY CAST({UPDATED_AT} AS INTEGER) DESC, id LIMIT ?''',
            (int(now) - history_hours * 3600, ids, history_limit + 1)).fetchall()
        history_partial = live_partial or len(history) > history_limit or history_hours < DEFAULT_HISTORY_HOURS
        rows = live + history[:history_limit]
        sessions = [session_payload(db, tables, row, active) for row in rows]
        if metadata_fields is not None:
            enrich_sessions(db, home, rows, sessions, metadata_fields)
    return {'version': 1, 'generated_at': int(now), 'history_partial': history_partial, 'sessions': sessions}


def json_bytes(payload):
    return json.dumps(payload, allow_nan=False, separators=(',', ':')).encode()


def snapshot_bytes(payload):
    body = json_bytes(payload)
    if len(body) <= MAX_SNAPSHOT_BYTES:
        return body
    # Keep the ordered prefix that fits, with live rows first. Reserve the envelope
    # and commas before adding rows so the client never receives over its byte cap.
    envelope = dict(payload, history_partial=True, sessions=[])
    size = len(json_bytes(envelope))
    rows = []
    for row in payload['sessions']:
        size += len(json_bytes(row)) + bool(rows)
        if size > MAX_SNAPSHOT_BYTES:
            break
        rows.append(row)
    return json_bytes(dict(envelope, sessions=rows))


def read_control_token(path):
    message = 'Control token file must be a regular, owner-only (0600) file with one 64-hex token'
    try:
        # Check the opened inode, not a path that could be swapped between stat and open.
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            info = os.fstat(fd)
            if (not stat.S_ISREG(info.st_mode) or stat.S_IMODE(info.st_mode) != 0o600
                    or info.st_uid != os.geteuid() or info.st_size not in (64, 65)):
                raise ControlConfigurationError(message)
            value = os.read(fd, 66)
        finally:
            os.close(fd)
    except OSError:
        raise ControlConfigurationError(message) from None
    if not re.fullmatch(rb'[0-9a-fA-F]{64}\n?', value):
        raise ControlConfigurationError(message)
    return value.removesuffix(b'\n').decode('ascii')


@lru_cache(maxsize=1)
def load_controls():
    # -I drops the script directory from sys.path. Load only the trusted sibling.
    name = '_hermes_monitor_controls'
    spec = spec_from_file_location(name, Path(__file__).resolve().with_name('controls.py'))
    if spec is None or spec.loader is None:
        raise ImportError('Control module unavailable')
    module = module_from_spec(spec)
    sys.modules[name] = module
    try:
        spec.loader.exec_module(module)
    except BaseException:
        sys.modules.pop(name, None)
        raise
    return module


def distinct_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('duplicate JSON key')
    return result


def respond_payload(raw):
    payload = json.loads(raw.decode('utf-8'), object_pairs_hook=distinct_object)
    if not isinstance(payload, dict) or set(payload) != {'session_id', 'request_id', 'kind', 'answer'}:
        raise ValueError('invalid fields')
    if not all(isinstance(value, str) for value in payload.values()):
        raise ValueError('invalid field types')
    sid, rid, kind, answer = (payload[key] for key in ('session_id', 'request_id', 'kind', 'answer'))
    if not CONTROL_ID.fullmatch(sid) or kind not in CONTROL_KINDS or not answer.strip() or '\x00' in answer:
        raise ValueError('invalid action')
    if kind in ('approval', 'clarify') and not CONTROL_ID.fullmatch(rid):
        raise ValueError('missing or invalid request id')
    if kind in ('reply', 'steer') and rid != '':
        raise ValueError('unexpected request id')
    if kind == 'approval' and answer not in ('once', 'deny'):
        raise ValueError('invalid approval decision')
    answer.encode('utf-8')  # JSON escapes can otherwise introduce unpaired surrogates.
    return payload


def inbox_capabilities(payload):
    if not isinstance(payload, dict) or type(payload.get('version')) is not int or payload['version'] != 1:
        raise ValueError('invalid inbox version')
    capabilities = payload.get('capabilities')
    if (not isinstance(capabilities, list) or len(capabilities) > 16
            or not all(isinstance(c, str) and 0 < len(c) <= 64 for c in capabilities)):
        raise ValueError('invalid capabilities')
    return capabilities


def inbox_bytes(payload):
    capabilities = inbox_capabilities(payload)
    requests = payload.get('requests')
    if not isinstance(requests, list) or len(requests) > 256:
        raise ValueError('invalid inbox')
    prefix = b'{"version":1,"capabilities":' + json_bytes(capabilities) + b',"requests":['
    size = len(prefix) + 2
    items = []
    for request in requests:
        if not isinstance(request, dict):
            raise ValueError('invalid request')
        sid, rid, kind, text, choices = (request.get(key) for key in ('session_id', 'request_id', 'kind', 'text', 'choices'))
        if (not isinstance(sid, str) or not CONTROL_ID.fullmatch(sid)
                or not isinstance(rid, str) or not CONTROL_ID.fullmatch(rid)
                or kind not in ('approval', 'clarify') or not isinstance(text, str) or len(text) > 16384
                or not isinstance(choices, list) or len(choices) > 64
                or not all(isinstance(c, str) and len(c) <= 1024 for c in choices)):
            raise ValueError('invalid request')
        item = json_bytes(dict(session_id=sid, request_id=rid, kind=kind, text=text, choices=choices))
        size += len(item) + bool(items)
        if size > MAX_INBOX_BYTES:
            raise ValueError('inbox too large')
        items.append(item)
    return prefix + b','.join(items) + b']}'


def https_origin(host):
    match = AUTHORITY.fullmatch(host)
    if not match or '..' in match[1]:
        return None
    port = int(match[2]) if match[2] else 443
    if not 1 <= port <= 65535:
        return None
    return 'https://' + match[1].lower() + (f':{port}' if port != 443 else '')


class BoundedRequestReader(RawIOBase):
    def __init__(self, conn, timeout):
        self.conn = conn
        self.deadline = time.monotonic() + timeout
        self.remaining = MAX_CONTROL_REQUEST

    def readable(self):
        return True

    def readinto(self, buffer):
        left = self.deadline - time.monotonic()
        if left <= 0 or self.remaining <= 0:
            raise TimeoutError('request read budget exceeded')
        self.conn.settimeout(left)
        received = self.conn.recv_into(buffer, min(len(buffer), self.remaining))
        self.remaining -= received
        return received


class Handler(BaseHTTPRequestHandler):
    timeout: ClassVar[float | None] = REQUEST_TIMEOUT

    def setup(self):
        super().setup()
        if cast(FeedServer, self.server).control_token is not None:
            self.rfile.close()
            self.rfile = BufferedReader(BoundedRequestReader(self.connection, self.timeout or REQUEST_TIMEOUT))

    def log_message(self, format, *args):
        # Request lines and headers are not telemetry.
        pass

    def send_json(self, status, payload, *, snapshot_response=False, allow=None):
        body = snapshot_bytes(payload) if snapshot_response else json_bytes(payload)
        self.send_json_bytes(status, body, allow=allow)

    def send_json_bytes(self, status, body, *, allow=None):
        self.connection.settimeout(self.timeout)
        self.send_response(status)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Content-Length', str(len(body)))
        if allow:
            self.send_header('Allow', allow)
        self.end_headers()
        if self.command != 'HEAD':
            with suppress(OSError):
                self.wfile.write(body)

    def send_error(self, code, message=None, explain=None):
        if code == 501 and getattr(self, 'path', None) in CONTROL_METHODS:
            return self.handle_endpoint()
        self.send_json(code, {'error': 'invalid request'})

    def check_origin(self, post):
        hosts = self.headers.get_all('Host') or []
        origins = self.headers.get_all('Origin') or []
        fetch_site = self.headers.get_all('Sec-Fetch-Site') or []
        expected = https_origin(hosts[0]) if len(hosts) == 1 else None
        return (expected is not None and fetch_site in ([], ['same-origin'])
                and (origins == [expected] or (not post and not origins)))

    def handle_control(self, server, method):
        headers = self.headers.get_all('Authorization') or []
        match = BEARER.fullmatch(headers[0]) if len(headers) == 1 else None
        if server.control_token is None or not match or not hmac.compare_digest(server.control_token, match[1]):
            return self.send_json(403, {'error': 'forbidden'})
        if self.command != method:
            return self.send_json(405, {'error': 'method not allowed'}, allow=method)
        post = method == 'POST'
        if not self.check_origin(post):
            return self.send_json(403, {'error': 'forbidden'})
        if self.headers.get_all('Transfer-Encoding') or self.headers.get_all('Expect'):
            return self.send_json(400, {'error': 'invalid request'})
        lengths = self.headers.get_all('Content-Length') or []
        if not post:
            if lengths not in ([], ['0']):
                return self.send_json(400, {'error': 'invalid request'})
            try:
                body = inbox_bytes(load_controls().inbox(server.home, gateway_socket=server.snapshot_options.get('gateway_socket')))
            except Exception:
                return self.send_json(503, {'error': 'control unavailable'})
            return self.send_json_bytes(200, body)

        content_types = self.headers.get_all('Content-Type') or []
        if (len(content_types) != 1 or not JSON_TYPE.fullmatch(content_types[0])
                or self.headers.get_all('Content-Encoding')):
            return self.send_json(415, {'error': 'expected UTF-8 JSON'})
        if not lengths:
            return self.send_json(411, {'error': 'content length required'})
        if len(lengths) != 1 or not re.fullmatch(r'[0-9]+', lengths[0]):
            return self.send_json(400, {'error': 'invalid content length'})
        length = int(lengths[0]) if len(lengths[0]) <= 4 else MAX_CONTROL_BODY + 1
        if length > MAX_CONTROL_BODY:
            return self.send_json(413, {'error': 'request body too large'})
        try:
            raw = self.rfile.read(length)
            if len(raw) != length:
                raise ValueError('truncated body')
            payload = respond_payload(raw)
        except TimeoutError:
            return self.send_json(408, {'error': 'request timed out'})
        except (OSError, ValueError, RecursionError):
            return self.send_json(400, {'error': 'invalid response'})
        try:
            controls = load_controls()
            available = controls.inbox(server.home, gateway_socket=server.snapshot_options.get('gateway_socket'))
            if payload['kind'] not in inbox_capabilities(available):
                return self.send_json(503, {'error': 'control unavailable'})
        except Exception:
            return self.send_json(503, {'error': 'control unavailable'})
        try:
            result = controls.respond(server.home, payload)
            if isinstance(result, dict) and result.get('ok') is True:
                return self.send_json(200, {'ok': True})
        except ValueError:
            return self.send_json(400, {'error': 'invalid response'})
        except Exception:
            pass  # Never include upstream diagnostics, which may contain private content.
        return self.send_json(503, {'error': 'control unavailable'})

    def handle_endpoint(self):
        server = cast(FeedServer, self.server)
        if server.login is not None and (self.headers.defects
                or self.headers.get_all(LOGIN_HEADER) != [server.login]):
            return self.send_json(403, {'error': 'forbidden'})
        if server.control_token is not None and self.path in CONTROL_METHODS:
            return self.handle_control(server, CONTROL_METHODS[self.path])
        if self.path != ENDPOINT:
            return self.send_json(404, {'error': 'not found'})
        if self.command != 'GET':
            return self.send_json(405, {'error': 'method not allowed'}, allow='GET')
        try:
            payload = snapshot(server.home, **server.snapshot_options)
        except (sqlite3.Error, OSError, TypeError, ValueError, OverflowError):
            return self.send_json(503, {'error': 'snapshot unavailable'})
        return self.send_json(200, payload, snapshot_response=True)

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = handle_endpoint


class FeedServer(HTTPServer):
    def __init__(self, address, home, login, snapshot_options, control_token=None):
        self.login = login
        self.home = home
        self.snapshot_options = snapshot_options
        self.control_token = control_token
        super().__init__(address, Handler)

    def handle_error(self, request, client_address):
        print('Monitor request failed', file=sys.stderr)


def make_server(home, *, login, port=PORT, control_token_file=None, **snapshot_options):
    token = None
    if control_token_file is not None:
        if not login:
            raise ControlConfigurationError('Controls require a Tailscale login')
        token = read_control_token(control_token_file)
    return FeedServer((HOST, port), home, login, snapshot_options, token)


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
    parser.add_argument('--history-hours', type=bounded_int(1, DEFAULT_HISTORY_HOURS), default=DEFAULT_HISTORY_HOURS)
    parser.add_argument('--history-limit', type=bounded_int(0, MAX_SESSIONS), default=DEFAULT_HISTORY_LIMIT)
    parser.add_argument('--session-titles', action='store_true', help='Include saved titles and named projects')
    parser.add_argument('--control-token-file', type=Path, help='Enable controls with a dedicated bearer token file')
    options = parser.parse_args(args)
    login = options.tailscale_login
    if login is not None and (',' in login or not re.fullmatch(r'[!-~]{1,254}', login)):
        parser.error('--tailscale-login must be a nonempty ASCII value without spaces or commas')
    if options.control_token_file is not None and login is None:
        parser.error('--control-token-file requires --tailscale-login')
    return options


def main():
    options = parse_args()
    try:
        with make_server(options.hermes_home.expanduser(), login=options.tailscale_login,
                         gateway_socket=options.gateway_socket.expanduser() if options.gateway_socket else None,
                         history_hours=options.history_hours, history_limit=options.history_limit,
                         session_titles=options.session_titles, control_token_file=(
                             options.control_token_file.expanduser() if options.control_token_file is not None else None
                         )) as server:
            server.serve_forever()
    except KeyboardInterrupt:
        return 0
    except ControlConfigurationError as exc:
        print(str(exc), file=sys.stderr)
        return 1
    except OSError:
        print(f'Could not listen on {HOST}:{PORT}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    # Give the sibling access to the already loaded helpers, even under -I.
    sys.modules['monitor_feed'] = sys.modules[__name__]
    sys.exit(main())
