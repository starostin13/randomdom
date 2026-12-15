import argparse
import hmac
import json
import os
import re
import sqlite3
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


MAX_BODY = 4 * 1024 * 1024
MAX_HEADER_LINE = 8192


def read_body(headers, stream):
    transfer_encodings = headers.get_all('Transfer-Encoding', [])
    content_lengths = headers.get_all('Content-Length', [])
    if len(transfer_encodings) > 1 or len(content_lengths) > 1:
        raise ValueError('ambiguous request framing')
    if transfer_encodings:
        if content_lengths or transfer_encodings[0].strip().lower() != 'chunked':
            raise ValueError('unsupported request framing')
        body = bytearray()
        while True:
            line = stream.readline(MAX_HEADER_LINE + 1)
            if len(line) > MAX_HEADER_LINE or not line.endswith(b'\r\n'):
                raise ValueError('invalid chunk header')
            size_text = line[:-2].split(b';', 1)[0]
            if not re.fullmatch(rb'[0-9a-fA-F]+', size_text):
                raise ValueError('invalid chunk size')
            size = int(size_text, 16)
            if size > MAX_BODY - len(body):
                raise ValueError('invalid request size')
            if size == 0:
                if stream.readline(MAX_HEADER_LINE + 1) != b'\r\n':
                    raise ValueError('chunk trailers are not supported')
                return bytes(body)
            chunk = stream.read(size)
            if len(chunk) != size or stream.read(2) != b'\r\n':
                raise ValueError('invalid chunk data')
            body.extend(chunk)
    length = int(content_lengths[0] if content_lengths else '')
    if length < 0 or length > MAX_BODY:
        raise ValueError('invalid request size')
    body = stream.read(length)
    if len(body) != length:
        raise ValueError('incomplete request body')
    return body


def timestamp(value):
    if not isinstance(value, str):
        raise ValueError('updated_at must be an ISO 8601 timestamp')
    parsed = datetime.fromisoformat(value.replace('Z', '+00:00'))
    if parsed.tzinfo is None or parsed.utcoffset() is None:
        raise ValueError('updated_at must include a timezone')
    return parsed.astimezone(timezone.utc).isoformat(timespec='microseconds')


def sync(database, todos):
    if not isinstance(todos, list):
        raise ValueError('todos must be an array')
    changes = []
    seen = set()
    for todo in todos:
        if not isinstance(todo, dict) or not isinstance(todo.get('id'), str) or not todo['id']:
            raise ValueError('each todo must have a nonempty string id')
        if todo['id'] in seen:
            raise ValueError('duplicate todo id')
        seen.add(todo['id'])
        updated = timestamp(todo.get('updated_at'))
        changes.append((todo['id'], updated, json.dumps(todo, ensure_ascii=False)))
    with sqlite3.connect(database, timeout=30) as connection:
        connection.execute('BEGIN IMMEDIATE')
        connection.execute(
            'CREATE TABLE IF NOT EXISTS todos '
            '(id TEXT PRIMARY KEY, updated_at TEXT NOT NULL, payload TEXT NOT NULL)'
        )
        connection.executemany(
            'INSERT INTO todos (id, updated_at, payload) VALUES (?, ?, ?) '
            'ON CONFLICT(id) DO UPDATE SET updated_at=excluded.updated_at, '
            'payload=excluded.payload WHERE excluded.updated_at > todos.updated_at',
            changes,
        )
        return [json.loads(row[0]) for row in connection.execute('SELECT payload FROM todos ORDER BY id')]


def make_handler(database, token):
    class Handler(BaseHTTPRequestHandler):
        def respond(self, status, payload):
            body = json.dumps(payload, ensure_ascii=False).encode('utf-8')
            self.send_response(status)
            self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self):
            if self.path != '/sync':
                self.respond(404, {'error': 'not found'})
                return
            supplied = self.headers.get('Authorization', '')
            if not hmac.compare_digest(supplied.encode('utf-8'), ('Bearer ' + token).encode('utf-8')):
                self.respond(401, {'error': 'unauthorized'})
                return
            try:
                request = json.loads(read_body(self.headers, self.rfile).decode('utf-8'))
                if not isinstance(request, dict):
                    raise ValueError('request must be an object')
                result = sync(database, request.get('todos'))
            except (ValueError, UnicodeDecodeError, OverflowError) as error:
                self.respond(400, {'error': str(error)})
                return
            self.respond(200, {'todos': result})

    return Handler


def main():
    parser = argparse.ArgumentParser(description='RandomDom todo sync server')
    parser.add_argument('--host', default='127.0.0.1')
    parser.add_argument('--port', type=int, default=8765)
    parser.add_argument('--database', default='todos.sqlite3')
    args = parser.parse_args()
    token = os.environ.get('RANDOMDOM_SYNC_TOKEN', '')
    if not token:
        parser.error('set RANDOMDOM_SYNC_TOKEN to a strong shared secret')
    with ThreadingHTTPServer((args.host, args.port), make_handler(args.database, token)) as server:
        server.serve_forever()


if __name__ == '__main__':
    main()