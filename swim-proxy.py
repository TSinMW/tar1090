#!/usr/bin/env python3
"""Tiny CORS proxy so the tar1090 page can read flight details from swim.vncrcc.org.

The SWIM API sends no Access-Control-Allow-Origin header, so the browser can't call it
directly. This forwards only GET /track/<CALLSIGN> to
https://swim.vncrcc.org/api/track/<CALLSIGN>, adds the CORS header, and caches each
answer for a few seconds so several open pages don't multiply the upstream load.

Usage: swim-proxy.py [PORT]   (default 8092)
Run from cron every 5 minutes; a second copy exits at once because the port is taken:
  */5 * * * * /home/linux/tar1090-fork/swim-proxy.py >> /home/linux/swim-proxy.log 2>&1
  @reboot     /home/linux/tar1090-fork/swim-proxy.py >> /home/linux/swim-proxy.log 2>&1
"""

import re
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UPSTREAM = 'https://swim.vncrcc.org/api/track/'
CACHE_SEC = 15
CALLSIGN_RE = re.compile(r'^/TRACK/([A-Z0-9]{2,8})/?$')

cache = {}  # callsign -> (time, status, body)
cache_lock = threading.Lock()


def fetch(callsign):
    now = time.time()
    with cache_lock:
        for k in [k for k, v in cache.items() if now - v[0] > CACHE_SEC]:
            del cache[k]
        if callsign in cache:
            return cache[callsign][1:]
    req = urllib.request.Request(UPSTREAM + callsign, headers={'User-Agent': 'tar1090-swim/1.0'})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            status, body = r.status, r.read()
    except urllib.error.HTTPError as e:
        status, body = e.code, e.read()
    except Exception as e:  # network error, timeout
        return 502, ('{"error":"%s"}' % type(e).__name__).encode()
    with cache_lock:
        cache[callsign] = (now, status, body)
    return status, body


class Handler(BaseHTTPRequestHandler):
    def send(self, status, body):
        self.send_response(status)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        m = CALLSIGN_RE.match(self.path.split('?')[0].upper())
        if not m:
            return self.send(404, b'{"error":"use /track/CALLSIGN"}')
        self.send(*fetch(m.group(1)))

    def log_message(self, fmt, *args):
        pass  # keep the log for start-up and errors only


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8092
    try:
        server = ThreadingHTTPServer(('0.0.0.0', port), Handler)
    except OSError:
        return  # already running
    print(time.strftime('%Y-%m-%dT%H:%M:%S'), 'swim-proxy listening on port', port, flush=True)
    server.serve_forever()


if __name__ == '__main__':
    main()
