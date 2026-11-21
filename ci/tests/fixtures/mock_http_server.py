#!/usr/bin/env python3
"""Minimal HTTP server for ci/tests/content-sync.test.sh.

Serves one URL whose response is controlled by a small text file (path in
MOCK_CONTROL_FILE), read fresh on every request so a running test can change
server behaviour between steps without restarting it. Control file format,
one value per line:
    <status code>
    <ETag header value, or blank for none>
    <path to a body file to send when status is 200, or blank>

Usage: mock_http_server.py <port>
"""
import http.server
import os
import sys


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        # /redirect always 302s to the controlled URL, the way GitHub release
        # asset and archive links redirect to their CDN - so the test can
        # prove content-sync follows redirects. Deliberately carries a decoy
        # ETag: only the final response's ETag may ever be recorded.
        if self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/content.tar.gz")
            self.send_header("ETag", '"redirect-decoy"')
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        seen_headers_path = os.environ.get("MOCK_SEEN_IF_NONE_MATCH_FILE")
        if seen_headers_path:
            with open(seen_headers_path, "w") as hf:
                hf.write(self.headers.get("If-None-Match", ""))

        control_path = os.environ["MOCK_CONTROL_FILE"]
        with open(control_path) as f:
            lines = f.read().splitlines()
        status = int(lines[0]) if len(lines) > 0 and lines[0] else 200
        etag = lines[1] if len(lines) > 1 else ""
        body_path = lines[2] if len(lines) > 2 else ""

        if status == 200:
            with open(body_path, "rb") as bf:
                body = bf.read()
            self.send_response(200)
            if etag:
                self.send_header("ETag", etag)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(status)
            self.end_headers()

    def log_message(self, format, *args):
        pass  # keep test output quiet


if __name__ == "__main__":
    port = int(sys.argv[1])
    http.server.HTTPServer(("127.0.0.1", port), Handler).serve_forever()
