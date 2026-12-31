#!/usr/bin/env python3
"""Servery pro clicks.sh jen na 127.0.0.1: dva HTTP (cíl a cizí adresa) a HTTPS s vlastním certifikátem.

clicks-server.py <složka>  zapíše porty do <složka>/ports a běží, dokud ho skript neukončí.
"""
import base64
import http.server
import json
import ssl
import subprocess
import sys
import threading
import urllib.parse

folder = sys.argv[1]
other = 0


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, data, headers=()):
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def token(self, form):
        """Klient `clicks` s heslem `right`, z hlavičky nebo z těla."""
        header = self.headers.get("Authorization", "")
        if header.startswith("Basic "):
            user, secret = base64.b64decode(header[6:]).decode().split(":", 1)
            sent = "header"
        else:
            user, secret = form.get("client_id", ""), form.get("client_secret", "")
            sent = "body"
        if (user, secret) != ("clicks", "right"):
            return self.reply(401, {"error": "invalid_client", "error_description": "wrong secret"})
        grant = form.get("grant_type", "")
        if grant == "password" and (form.get("username"), form.get("password")) != ("dana", "pass"):
            return self.reply(400, {"error": "invalid_grant"})
        self.reply(200, {
            "access_token": f"{grant}-{sent}", "token_type": "Bearer", "refresh_token": "again", "expires_in": 3600})

    def answer(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        path = urllib.parse.urlparse(self.path).path
        if path == "/token":
            return self.token(dict(urllib.parse.parse_qsl(body)))
        if path == "/away":
            return self.reply(307, {"moved": True}, [("Location", f"http://127.0.0.1:{other}/echo")])
        port = self.server.server_address[1]
        self.reply(200, {
            "method": self.command, "path": self.path, "port": port, "body": body,
            "headers": {name.lower(): value for name, value in self.headers.items()}})

    do_GET = do_POST = do_PUT = do_DELETE = answer


def serve(secure=False):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    if secure:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(f"{folder}/cert.pem", f"{folder}/key.pem")
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


subprocess.run(
    ["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=127.0.0.1",
     "-keyout", f"{folder}/key.pem", "-out", f"{folder}/cert.pem"], check=True, capture_output=True)
main, other, tls = serve(), serve(), serve(secure=True)
with open(f"{folder}/ports", "w", encoding="utf-8") as file:
    file.write(f"{main} {other} {tls}\n")
threading.Event().wait()
