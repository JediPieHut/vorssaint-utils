from contextlib import closing, contextmanager
import importlib
import json
from pathlib import Path
import socket
import sqlite3
import tempfile
import time
import unittest
from unittest.mock import patch


class ControlsTests(unittest.TestCase):
    def setUp(self):
        self.controls = importlib.import_module('controls')
        self.home = Path('/fictional/profile')

    def test_custom_socket_reaches_inbox(self):
        c = self.controls
        path = self.home / 'custom.sock'
        with patch.object(c, '_control', side_effect=RuntimeError('offline')) as call:
            with self.assertRaises(RuntimeError):
                c.inbox(self.home, gateway_socket=path)
            self.assertEqual(call.call_args.args[0], path)

    def test_inbox_is_observational_and_hides_gateway_text(self):
        c = self.controls
        with patch.object(c, '_pending_approvals', return_value=[
            ('private stored key', 'd4e5f6'), ('private stored key', 'd4e5f6'),
        ]):
            self.assertEqual(c.inbox(self.home), {
                'version': 1, 'requests': [{
                    'session_id': c.external_id('private stored key'), 'request_id': 'd4e5f6',
                    'kind': 'approval', 'text': 'Approval pending in Hermes Desktop.', 'choices': [],
                }], 'capabilities': [],
            })

    def test_unsupported_response_never_contacts_gateway(self):
        c = self.controls
        with patch.object(c, '_pending_approvals', side_effect=AssertionError('unexpected gateway call')):
            for kind, request_id, answer in [('approval', 'd4e5f6', 'once'), ('approval', 'd4e5f6', 'deny'),
                                             ('clarify', 'd4e5f6', 'a'), ('reply', '', 'a'), ('steer', '', 'a')]:
                with self.subTest(kind=kind), self.assertRaises(RuntimeError):
                    c.respond(self.home, dict(session_id='20261213_110000_abcdef', request_id=request_id,
                                              kind=kind, answer=answer))

    def test_invalid_payload_is_rejected(self):
        c = self.controls
        base = dict(session_id='20261213_110000_abcdef', request_id='d4e5f6', kind='approval', answer='once')
        for change in ({'answer': 'always'}, {'request_id': ''}, {'kind': 'reply'},
                       {'session_id': 'not-an-external-id'}, {'extra': 123}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                c.respond(self.home, {**base, **change})

    def test_unavailable_is_not_an_empty_inbox(self):
        c = self.controls
        with patch.object(c, '_pending_approvals', side_effect=RuntimeError('Gateway unavailable')):
            with self.assertRaises(RuntimeError):
                c.inbox(self.home)

    def test_only_exact_visible_waiting_desktop_ids_reach_approval_pending(self):
        c = self.controls
        waiting = 'fictional stored key'
        request = 'd4e5f6' * 5 + 'd4'
        calls = []

        @contextmanager
        def gateway(_home, gateway_socket=None):
            def rpc(method, **params):
                calls.append((method, params))
                if method == 'session.active_list':
                    return {'sessions': [
                        {'id': sid, 'status': status}
                        for sid, status in [(waiting, 'waiting'), ('idle', 'idle'), ('unknown', 'waiting'),
                                            ('other', 'waiting'), ('hidden', 'waiting'), ('ended', 'waiting')]
                    ]}
                return {'approvals': [{'request_id': request, 'command': 'fixture private command'},
                                      {'request_id': 'invalid request'}, {'request_id': request}]}
            yield rpc

        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            with closing(sqlite3.connect(home / 'state.db')) as db, db:
                db.execute('CREATE TABLE sessions (id TEXT, created_source TEXT, hidden INT, ended_at INT)')
                db.executemany('INSERT INTO sessions VALUES (?, ?, ?, ?)', [
                    (waiting, 'desktop', 0, None), ('idle', 'desktop', 0, None),
                    ('other', 'tui', 0, None), ('hidden', 'desktop', 1, None), ('ended', 'desktop', 0, 100),
                ])
            with patch.object(c, '_gateway', gateway):
                result = c.inbox(home)
        self.assertEqual(calls, [('session.active_list', {}), ('approval.pending', {'session_id': waiting})])
        self.assertEqual([r['session_id'] for r in result['requests']], [c.external_id(waiting)])
        self.assertEqual([r['request_id'] for r in result['requests']], [request])
        self.assertNotIn('fixture private command', json.dumps(result))

    def test_rpc_discards_unsolicited_requests_and_uses_the_matching_reply(self):
        c = self.controls
        client, peer = socket.socketpair()
        with client, peer:
            websocket = c._ReadSocket(client, time.monotonic() + 1)
            frames = [json.dumps(frame, separators=(',', ':')).encode() for frame in (
                {'jsonrpc': '2.0', 'id': 1, 'method': 'clarify', 'params': {}},
                {'jsonrpc': '2.0', 'id': 1, 'result': {'approvals': []}},
            )]
            # Unsolicited request has the same ID; it is not a response. Fragment the real response.
            peer.sendall(bytes([0x81, len(frames[0])]) + frames[0]
                         + b'\x01\x08' + frames[1][:8]
                         + bytes([0x80, len(frames[1]) - 8]) + frames[1][8:])
            self.assertEqual(websocket.rpc('approval.pending', session_id='fixture'), {'approvals': []})
            peer.settimeout(1)
            wire = peer.recv(4096)
            self.assertEqual(wire[0], 0x81)
            self.assertEqual(wire[1], 0x80 | (len(wire) - 6))
            sent = bytes(byte ^ wire[2 + i % 4] for i, byte in enumerate(wire[6:]))
            self.assertEqual(json.loads(sent), {'jsonrpc': '2.0', 'id': 1, 'method': 'approval.pending',
                                                'params': {'session_id': 'fixture'}})

    def test_socket_allowlist_refuses_mutating_rpcs_before_sending(self):
        c = self.controls
        client, peer = socket.socketpair()
        with client, peer:
            websocket = c._ReadSocket(client, time.monotonic() + 1)
            for method in ('session.resume', 'approval.received', 'approval.respond', 'clarify.respond',
                           'prompt.submit', 'session.steer'):
                with self.subTest(method=method), self.assertRaises(RuntimeError):
                    websocket.rpc(method)
            peer.setblocking(False)
            with self.assertRaises(BlockingIOError):
                peer.recv(1)
