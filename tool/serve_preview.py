"""Serves the PC preview (build/web) on this computer only, and tells the
browser never to keep an old copy, so a rebuilt preview always shows at once.

usage: python tool/serve_preview.py [port]
"""
import functools
import http.server
import pathlib
import sys

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8770
WEB = pathlib.Path(__file__).resolve().parent.parent / "build" / "web"


class NoCache(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store, max-age=0")
        super().end_headers()

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    handler = functools.partial(NoCache, directory=str(WEB))
    with http.server.ThreadingHTTPServer(("127.0.0.1", PORT), handler) as srv:
        print(f"Preview at http://localhost:{PORT}  (close this window to stop)")
        srv.serve_forever()
