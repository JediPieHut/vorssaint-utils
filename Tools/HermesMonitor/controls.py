"""Read-only controls inbox on the same-user, ticketed gateway.

Canonical prompt answers and prompt.submit require an attached viewer. Creating
one with session.resume can refresh policy, rebind a route and cancel a pending
close. A monitor must not do that. session.steer is generation-fenced but lacks
an idempotency key; the monitor's empty request_id cannot bind a displayed turn
or safely retry. No write capability is advertised.

Use Desktop's existing attached connection for controls: a Desktop integration
can use host.onEvent and host.request on the verified session/profile, with the
original request ID and generation (or the open clarify server-request card).
For the external monitor, a gateway-owned non-attaching control API would need
atomic request consumption and, for new input, an idempotency key.
"""

import base64
from contextlib import contextmanager, suppress
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import sqlite3
import struct
import time
from urllib.parse import urlsplit

from monitor_feed import SESSION_ID, external_id, open_database

_TIMEOUT = 4.0
_MAX_FRAME = 2 * 1024 * 1024
_PROTO = 'hermes-gateway-v1'
_TICKET = re.compile(r'[A-Za-z0-9_-]{16,256}')
_WAITER = re.compile(r'[a-f0-9]{32}')
_OPAQUE = re.compile(r'opaque-[a-f0-9]{64}')
_READS = frozenset({'runtime.describe', 'session.active_list', 'approval.pending'})


def _remaining(deadline):
    left = deadline - time.monotonic()
    if left <= 0:
        raise TimeoutError
    return left


def _control(path, verb, params, deadline):
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(_remaining(deadline))
        conn.connect(str(path))
        pid, uid, _ = struct.unpack('3i', conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
        if pid <= 0 or uid != os.getuid():
            raise RuntimeError('Unverified gateway control peer')
        conn.sendall(json.dumps({'id': 1, 'protocol': 1, 'verb': verb, 'params': params}).encode() + b'\n')
        buffer = bytearray()
        while b'\n' not in buffer:
            conn.settimeout(_remaining(deadline))
            chunk = conn.recv(4096)
            if not chunk or len(buffer) + len(chunk) > 65536:
                raise RuntimeError('Invalid gateway control reply')
            buffer.extend(chunk)
    reply = json.loads(buffer.partition(b'\n')[0])
    if (not isinstance(reply, dict) or reply.get('ok') is not True
            or type(reply.get('id')) is not int or reply['id'] != 1
            or type(reply.get('protocol')) is not int or reply['protocol'] != 1
            or not isinstance(reply.get('result'), dict)):
        raise RuntimeError('Invalid gateway control reply')
    return pid, reply['result']


class _ReadSocket:
    """Minimal client for the gateway's uncompressed text WebSocket RPC frames."""

    def __init__(self, conn, deadline):
        self.conn = conn
        self.deadline = deadline
        self.incoming = bytearray()
        self.sequence = 0

    def send(self, data, opcode=1):
        size = len(data)
        if size > 65535:
            raise RuntimeError('Gateway controls request too large')
        size_field = (bytes([0x80 | size]) if size < 126 else
                      b'\xfe' + struct.pack('!H', size))
        mask = os.urandom(4)
        self.conn.settimeout(_remaining(self.deadline))
        self.conn.sendall(bytes([0x80 | opcode]) + size_field + mask
                          + bytes(byte ^ mask[i % 4] for i, byte in enumerate(data)))

    def _recv(self, size):
        self.conn.settimeout(_remaining(self.deadline))
        chunk = self.conn.recv(size)
        if not chunk:
            raise RuntimeError('Gateway closed the controls socket')
        self.incoming.extend(chunk)

    def upgrade(self, host, ticket):
        key = base64.b64encode(os.urandom(16)).decode('ascii')
        self.conn.settimeout(_remaining(self.deadline))
        self.conn.sendall((f'GET /api/ws HTTP/1.1\r\nHost: {host}\r\nUpgrade: websocket\r\n'
                           f'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n'
                           f'Sec-WebSocket-Protocol: {_PROTO}, hermes-gateway-ticket.{ticket}\r\n\r\n').encode('ascii'))
        while b'\r\n\r\n' not in self.incoming and len(self.incoming) < 16384:
            self._recv(4096)
        raw, separator, self.incoming = self.incoming.partition(b'\r\n\r\n')
        lines = raw.decode('ascii').split('\r\n')
        if not separator or len(raw) >= 16384 or lines[0].split()[:2] != ['HTTP/1.1', '101']:
            raise RuntimeError('Gateway controls connection refused')
        headers = {}
        for line in lines[1:]:
            name, colon, value = line.partition(':')
            if not colon or name.lower() in headers:
                raise RuntimeError('Invalid gateway controls upgrade')
            headers[name.lower()] = value.strip()
        # RFC 6455 specifies SHA-1 for this handshake, not for authentication.
        expected = base64.b64encode(hashlib.sha1((key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode(),
                                                 usedforsecurity=False).digest()).decode('ascii')
        if (headers.get('sec-websocket-accept') != expected or headers.get('sec-websocket-protocol') != _PROTO
                or headers.get('upgrade', '').lower() != 'websocket'
                or 'upgrade' not in [w.strip() for w in headers.get('connection', '').lower().split(',')]
                or 'sec-websocket-extensions' in headers):
            raise RuntimeError('Invalid gateway controls upgrade')

    def _take(self, size):
        while len(self.incoming) < size:
            self._recv(min(65536, size - len(self.incoming)))
        data = bytes(self.incoming[:size])
        del self.incoming[:size]
        return data

    def receive(self):
        data = bytearray()
        started = False
        while True:
            a, b = self._take(2)
            final, opcode, size = bool(a & 128), a & 15, b & 127
            if a & 112 or b & 128 or opcode not in (0, 1, 8, 9, 10):
                raise RuntimeError('Invalid gateway controls frame')
            if opcode >= 8:
                if not final or size > 125 or opcode == 8:
                    raise RuntimeError('Gateway closed the controls socket')
                control = self._take(size)
                if opcode == 9:
                    self.send(control, opcode=10)
                continue
            if (opcode == 0) != started:
                raise RuntimeError('Invalid gateway controls frame')
            started = True
            if size == 126:
                size = int.from_bytes(self._take(2), 'big')
            elif size == 127:
                size = int.from_bytes(self._take(8), 'big')
            if size > _MAX_FRAME - len(data):
                raise RuntimeError('Gateway controls frame too large')
            data.extend(self._take(size))
            if final:
                return json.loads(data.decode('utf-8'))

    def rpc(self, method, **params):
        if method not in _READS:
            raise RuntimeError('Unsupported gateway controls method')
        self.sequence += 1
        self.send(json.dumps(dict(jsonrpc='2.0', id=self.sequence, method=method, params=params)).encode())
        while True:
            reply = self.receive()
            if not isinstance(reply, dict):
                raise RuntimeError('Invalid gateway RPC reply')
            if 'method' in reply:  # no subscriptions; ignore unsolicited events, never answer server requests
                continue
            if (reply.get('jsonrpc') != '2.0' or type(reply.get('id')) is not int or reply['id'] != self.sequence
                    or 'error' in reply or not isinstance(reply.get('result'), dict)):
                raise RuntimeError('Gateway controls read was not confirmed')
            return reply['result']


@contextmanager
def _gateway(home, gateway_socket=None):
    deadline = time.monotonic() + _TIMEOUT
    control = gateway_socket or (home / 'gateway.sock')
    pid, desc = _control(control, 'identify', {}, deadline)
    origin = urlsplit(desc.get('api_origin', ''))
    instance = desc.get('instance_id')
    if (desc.get('state') != 'ready' or desc.get('runtime_protocol') != 1 or desc.get('pid') != pid
            or not isinstance(instance, str) or not instance
            or origin.scheme != 'http' or origin.hostname not in ('127.0.0.1', '::1') or not origin.port
            or origin.username is not None or origin.path not in ('', '/') or origin.query or origin.fragment):
        raise RuntimeError('Unverified local gateway descriptor')
    ticket_pid, grant = _control(control, 'session-ticket', {
        'profile_id': str(home), 'instance_id': instance, 'purpose': 'interactive', 'restart_wait': 'refuse',
    }, deadline)
    ticket = grant.get('ticket')
    if (ticket_pid != pid or grant.get('profile_id') != str(home) or grant.get('instance_id') != instance
            or grant.get('runtime_protocol') != 1 or not isinstance(ticket, str) or not _TICKET.fullmatch(ticket)):
        raise RuntimeError('Unverified local gateway grant')
    with socket.create_connection((origin.hostname, origin.port), timeout=_remaining(deadline)) as conn:
        ws = _ReadSocket(conn, deadline)
        ws.upgrade(origin.netloc, ticket)
        try:
            runtime = ws.rpc('runtime.describe')
            if runtime.get('profile_id') != str(home) or runtime.get('instance_id') != instance:
                raise RuntimeError('Gateway profile changed')
            yield ws.rpc
        finally:
            with suppress(OSError):
                ws.send(b'\x03\xe8', opcode=8)


def _pending_approvals(home, gateway_socket=None):
    found = []
    home = home.resolve()
    with _gateway(home, gateway_socket) as rpc:
        rows = rpc('session.active_list').get('sessions')
        if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
            raise RuntimeError('Invalid gateway session list')
        waiting = {row['id'] for row in rows if row.get('status') == 'waiting'
                   and isinstance(row.get('id'), str) and row['id']}
        if not waiting:
            return found
        with open_database(home / 'state.db') as db:
            desktop_ids = [row[0] for row in db.execute('''SELECT id FROM sessions
                WHERE hidden=0 AND ended_at IS NULL AND created_source='desktop'
                AND id IN (SELECT value FROM json_each(?)) ORDER BY id''', (json.dumps(list(waiting)),))]
        for sid in desktop_ids:
            rows = rpc('approval.pending', session_id=sid).get('approvals')
            if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
                raise RuntimeError('Invalid gateway approval list')
            for row in rows:
                request_id = row.get('request_id')
                if isinstance(request_id, str) and _WAITER.fullmatch(request_id):
                    found.append((sid, request_id))
    return found


def inbox(home: Path, *, gateway_socket=None) -> dict:
    try:
        approvals = _pending_approvals(home, gateway_socket)
    except (OSError, ValueError, TypeError, RecursionError, RuntimeError, sqlite3.Error):
        raise RuntimeError('Gateway controls inbox unavailable') from None
    # Do not export commands, descriptions, prompts or action choices without a supported action path.
    requests = [dict(session_id=external_id(sid), request_id=rid, kind='approval',
                     text='Approval pending in Hermes Desktop.', choices=[])
                for sid, rid in sorted(set(approvals))]
    return {'version': 1, 'requests': requests, 'capabilities': []}


def respond(home: Path, payload: dict) -> dict:
    if (not isinstance(payload, dict) or set(payload) != {'session_id', 'request_id', 'kind', 'answer'}
            or not all(isinstance(value, str) for value in payload.values())):
        raise ValueError('Invalid control response')
    session, request, kind, answer = (payload[key] for key in ('session_id', 'request_id', 'kind', 'answer'))
    if (not (SESSION_ID.fullmatch(session) or _OPAQUE.fullmatch(session))
            or kind not in ('approval', 'clarify', 'reply', 'steer')
            or bool(request) != (kind in ('approval', 'clarify'))
            or (kind == 'approval' and answer not in ('once', 'deny'))
            or (kind in ('reply', 'steer') and not answer.strip())):
        raise ValueError('Invalid control response')
    raise RuntimeError('Respond in the attached Hermes Desktop session')
