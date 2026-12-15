import json
import io
import tempfile
import threading
import unittest
from email.message import Message
from http.client import HTTPConnection
from pathlib import Path
from http.server import ThreadingHTTPServer

from app import MAX_BODY, make_handler, read_body, sync


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.database = str(Path(self.directory.name) / 'todos.sqlite3')

    def test_last_write_wins_and_tombstones_survive(self):
        original = {'id': 'one', 'updated_at': '2024-01-01T10:00:00Z', 'title': 'old'}
        deleted = {'id': 'one', 'updated_at': '2024-01-01T12:00:00+01:00', 'deleted': True}
        self.assertEqual(sync(self.database, [original]), [original])
        self.assertEqual(sync(self.database, [deleted]), [deleted])
        self.assertEqual(sync(self.database, [original]), [deleted])
        self.assertEqual(sync(self.database, [dict(deleted, deleted=False)]), [deleted])

    def test_invalid_batch_is_not_partially_written(self):
        with self.assertRaises(ValueError):
            sync(self.database, [{'id': 'one', 'updated_at': '2024-01-01T00:00:00Z'}, {'id': 'bad'}])
        self.assertEqual(sync(self.database, []), [])

    def test_chunked_body_rejects_invalid_or_ambiguous_framing(self):
        headers = Message()
        headers['Transfer-Encoding'] = 'chunked'
        for body in [b'zz\r\n', b'1\r\naXX', b'0\r\nTrailer: value\r\n\r\n',
                     f'{MAX_BODY + 1:x}\r\n'.encode()]:
            with self.subTest(body=body), self.assertRaises(ValueError):
                read_body(headers, io.BytesIO(body))
        headers['Content-Length'] = '0'
        with self.assertRaises(ValueError):
            read_body(headers, io.BytesIO(b'0\r\n\r\n'))

    def test_endpoint_requires_token(self):
        server = ThreadingHTTPServer(('127.0.0.1', 0), make_handler(self.database, 'secret'))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        connection = HTTPConnection('127.0.0.1', server.server_port, timeout=5)
        self.addCleanup(connection.close)
        body = json.dumps({'todos': []})
        connection.request('POST', '/sync', body, {'Content-Type': 'application/json'})
        response = connection.getresponse()
        self.assertEqual(response.status, 401)
        response.read()
        connection.request('POST', '/sync', body, {'Authorization': 'Bearer secret'})
        response = connection.getresponse()
        self.assertEqual(response.status, 200)
        self.assertEqual(json.loads(response.read()), {'todos': []})

    def test_endpoint_accepts_chunked_sync(self):
        server = ThreadingHTTPServer(('127.0.0.1', 0), make_handler(self.database, 'secret'))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        connection = HTTPConnection('127.0.0.1', server.server_port, timeout=5)
        self.addCleanup(connection.close)
        connection.request('POST', '/sync', [b'{"todos":', b'[]}'],
                           {'Authorization': 'Bearer secret', 'Transfer-Encoding': 'chunked'},
                           encode_chunked=True)
        response = connection.getresponse()
        self.assertEqual(response.status, 200)
        self.assertEqual(json.loads(response.read()), {'todos': []})


if __name__ == '__main__':
    unittest.main()