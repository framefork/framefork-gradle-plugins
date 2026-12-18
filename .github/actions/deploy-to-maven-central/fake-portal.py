"""fake-portal.py DIRECTORY: an imitation of the Central Portal for test.sh, on a free port of 127.0.0.1, which it writes into DIRECTORY/port.

It answers from files in DIRECTORY, which test.sh writes:
- published: a JSON object from group:artifact to true or false, answered as {"published": <boolean>} like the real Portal (see deploy.py);
  published-http: the HTTP status to answer with instead; published-body: the JSON to answer with instead;
- upload: a JSON object with the HTTP status and the body of the answer to the upload;
- states: a JSON list of the answers to the status requests, one after another, the last one again and again. A string is a deploymentState,
  an object with "http" is an HTTP status without a body, any other object is the answer.
- redirect: a JSON object from a path to the address that a request of that path is redirected to, with 302.
It writes every request into DIRECTORY/requests as a JSON line, and the uploaded bundle, as the multipart part named bundle, into DIRECTORY/bundle."""
import json
import re
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qsl, urlsplit

directory = Path(sys.argv[1])
status_requests = 0


def read(name, default):
    path = directory / name
    return json.loads(path.read_text()) if path.exists() else default


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *arguments):
        pass

    def answer(self, status, body=b"", content_type="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_request(self):
        global status_requests
        url = urlsplit(self.path)
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        query = dict(parse_qsl(url.query))
        with open(directory / "requests", "a") as file:
            file.write(json.dumps({"method": self.command, "path": url.path, "query": query, "authorization": self.headers.get("Authorization"),
                                   "content-type": self.headers.get("Content-Type")}) + "\n")

        if (location := read("redirect", {}).get(url.path)) is not None:
            self.send_response(302)
            self.send_header("Location", location)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        if self.command == "GET" and url.path == "/api/v1/publisher/published":
            if (http := read("published-http", None)) is not None:
                return self.answer(http, b"<html>an error page</html>", "text/html")
            if (body := read("published-body", None)) is not None:
                return self.answer(200, json.dumps(body).encode())
            published = read("published", {})
            return self.answer(200, json.dumps({"published": published.get(f"{query['namespace']}:{query['name']}", False)}).encode())

        if self.command == "POST" and url.path == "/api/v1/publisher/upload":
            boundary = re.fullmatch(r"multipart/form-data; boundary=(\S+)", self.headers.get("Content-Type", ""))[1].encode()
            for part in body.split(b"--" + boundary)[1:-1]:
                headers, _, content = part.partition(b"\r\n\r\n")
                if b'name="bundle"' in headers:
                    (directory / "bundle").write_bytes(content[: -len(b"\r\n")])
            upload = read("upload", {"status": 201, "body": "28570f16-da32-4c14-bd2e-c1acc0782365"})
            return self.answer(upload["status"], upload["body"].encode(), "text/plain")

        if self.command == "POST" and url.path == "/api/v1/publisher/status":
            states = read("states", ["PUBLISHED"])
            state = states[min(status_requests, len(states) - 1)]
            status_requests += 1
            if isinstance(state, str):
                state = {"deploymentId": query["id"], "deploymentName": "acorn-1.2.3", "deploymentState": state, "purls": []}
            if "http" in state:
                return self.answer(state["http"])
            return self.answer(200, json.dumps(state).encode())

        self.answer(404, b'{"error": "unexpected request"}')

    do_GET = do_POST = handle_request


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
(directory / "port.part").write_text(str(server.server_address[1]))
(directory / "port.part").replace(directory / "port")
server.serve_forever()
