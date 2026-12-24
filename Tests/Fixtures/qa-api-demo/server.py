#!/usr/bin/env python3
"""Isolated loopback API fixture. No external services, credentials or persistence."""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

items = {}
next_id = 1
writes = 0
requests = []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, body=None, headers=None):
        data = json.dumps(body).encode() if body is not None else b''
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def dispatch(self):
        path = urlsplit(self.path).path
        length = int(self.headers.get('Content-Length', 0))
        raw = self.rfile.read(length)
        try:
            body = json.loads(raw) if raw else {}
        except ValueError:
            return self.reply(400, {'error': 'invalid JSON'})
        requests.append((self.command, path))
        if path.startswith('/items'):
            return self.items_route(path, body)
        ROUTES.get(path, Handler.not_found)(self, body)

    def not_found(self, _body=None):
        self.reply(404, {'error': 'not found'})

    def stats(self, _body):
        self.reply(200, {'requests': requests, 'writes': writes})

    def write_once(self, _body):
        global writes
        writes += 1
        self.reply(201, {'writes': writes})

    def slow(self, _body):
        time.sleep(4)
        self.reply(200, {'ok': True})

    def large(self, _body):
        self.reply(200, {'value': 'x' * (3 * 1024 * 1024)})

    def redirect(self, _body):
        self.reply(302, {}, {'Location': 'http://127.0.0.1:1/leak'})

    def login(self, body):
        if self.command != 'POST':
            return self.not_found()
        if body != {'username': 'alice', 'password': 'fixture-secret'}:
            return self.reply(401, {'error': 'invalid credentials'})
        self.reply(200, {'token': 'fixture-bearer', 'password': body['password']},
                   {'Set-Cookie': 'session=alice; Path=/; HttpOnly'})

    def session(self, _body):
        signed_in = self.headers.get('Cookie') == 'session=alice'
        self.reply(200 if signed_in else 401, {'signedIn': signed_in})

    def echo(self, body):
        self.reply(200, body)

    def types(self, _body):
        self.reply(200, {'boolean': True, 'number': 1, 'null': None, 'a/b': {'~key': [3]}})

    def items_route(self, path, body):
        if self.headers.get('Authorization') != 'Bearer fixture-bearer':
            return self.reply(401, {'error': 'unauthorized'})
        if path == '/items' and self.command == 'POST':
            return self.create_item(body)
        self.existing_item(path.removeprefix('/items/'), body)

    def create_item(self, body):
        global next_id
        if not isinstance(body.get('name'), str) or not body['name']:
            return self.reply(422, {'error': 'name is required'})
        item = dict(id=next_id, name=body['name'])
        items[str(next_id)] = item
        next_id += 1
        self.reply(201, item)

    def existing_item(self, key, body):
        if key not in items:
            return self.not_found()
        if self.command == 'PATCH':
            items[key]['name'] = body['name']
        if self.command == 'DELETE':
            del items[key]
            return self.reply(204)
        self.reply(200, items[key])

    do_GET = do_POST = do_PATCH = do_DELETE = dispatch


ROUTES = {
    '/stats': Handler.stats,
    '/write-once': Handler.write_once,
    '/slow': Handler.slow,
    '/large': Handler.large,
    '/redirect': Handler.redirect,
    '/login': Handler.login,
    '/session': Handler.session,
    '/echo': Handler.echo,
    '/types': Handler.types,
}

server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
with open(sys.argv[1], 'w') as file:
    file.write(str(server.server_port))
server.serve_forever()
