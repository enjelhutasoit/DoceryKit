"""Loopback reference service. All credentials and content are for a local demo."""
import argparse
import base64
import binascii
from contextlib import closing
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import sqlite3
import tempfile
import unicodedata
from urllib.parse import parse_qs, urlsplit
from uuid import UUID, uuid4

LIMIT = 20 * 1024 * 1024
CUSTOMERS = {"Bearer local-harbor-only": "harbor", "Bearer local-meadow-only": "meadow"}
FORMATS = {"pdf": ("pdf", b"%PDF-"), "jpg": ("jpeg", b"\xff\xd8\xff"),
           "jpeg": ("jpeg", b"\xff\xd8\xff"), "png": ("png", b"\x89PNG\r\n\x1a\n")}
MIME = {"pdf": "application/pdf", "jpeg": "image/jpeg", "png": "image/png"}


class Problem(Exception):
    def __init__(self, status):
        self.status = status


def display_name(value):
    if not isinstance(value, str):
        raise Problem(422)
    name = value.strip()
    if not 1 <= len(name) <= 200 or any(c in "/\\" or unicodedata.category(c) == "Cc" for c in name):
        raise Problem(422)
    return name


def document(row):
    return {key: row[key] for key in ("id", "name", "type", "size")}


class Service(ThreadingHTTPServer):
    def __init__(self, root, port, max_bytes=LIMIT, faults=False):
        self.root = Path(root)
        self.root.mkdir(parents=True, exist_ok=True)
        self.limit, self.faults = max_bytes, faults
        with closing(self.connect()) as db, db:
            db.execute("""CREATE TABLE IF NOT EXISTS docs (
                seq INTEGER PRIMARY KEY, customer TEXT NOT NULL, request TEXT NOT NULL,
                id TEXT NOT NULL UNIQUE, name TEXT NOT NULL, type TEXT NOT NULL,
                size INTEGER NOT NULL, digest TEXT NOT NULL, deleted INTEGER DEFAULT 0,
                UNIQUE(customer,request))""")
            # A single service owns this store. Reap crash leftovers before listening.
            live = {r[0] for r in db.execute("SELECT id FROM docs WHERE deleted=0")}
            for path in self.root.glob("*.body"):
                if path.stem not in live:
                    path.unlink()
            for path in self.root.glob("incoming-*"):
                path.unlink()
        super().__init__(("127.0.0.1", port), Handler)

    def connect(self):
        db = sqlite3.connect(self.root / "documents.sqlite3", timeout=10)
        db.row_factory = sqlite3.Row
        return db


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def setup(self):
        super().setup()
        self.connection.settimeout(30)

    def reply(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def length(self, maximum):
        if self.headers.get("Transfer-Encoding") or len(self.headers.get_all("Content-Length", [])) != 1:
            raise Problem(411)
        value = self.headers["Content-Length"]
        if not value.isascii() or not value.isdecimal() or len(value) > 18:
            raise Problem(400)
        size = int(value)
        if size > maximum:
            raise Problem(413)
        return size

    def upload(self, db, customer):
        size = self.length(self.server.limit)
        try:
            key = str(UUID(self.headers.get("Idempotency-Key", "")))
            name = display_name(base64.b64decode(self.headers.get("X-Name-B64", ""),
                                                validate=True).decode())
        except (ValueError, UnicodeError, binascii.Error):
            raise Problem(400)
        fmt = FORMATS.get(Path(name).suffix.lower()[1:])
        if not fmt or self.headers.get("Content-Type") != MIME[fmt[0]]:
            raise Problem(415)
        digest = hashlib.sha256()
        with tempfile.NamedTemporaryFile(dir=self.server.root, prefix="incoming-", delete=False) as tmp:
            path = Path(tmp.name)
        try:
            with path.open("wb") as dst:
                remaining = size
                prefix = b""
                while remaining:
                    chunk = self.rfile.read(min(65536, remaining))
                    if not chunk:
                        raise Problem(400)
                    if not prefix:
                        prefix = chunk[:8]
                    dst.write(chunk)
                    digest.update(chunk)
                    remaining -= len(chunk)
                if not prefix.startswith(fmt[1]):
                    raise Problem(415)
            db.execute("BEGIN IMMEDIATE")
            old = db.execute("SELECT * FROM docs WHERE customer=? AND request=?", (customer, key)).fetchone()
            if old:
                if old["deleted"]:
                    raise Problem(410)
                if old["digest"] != digest.hexdigest() or old["type"] != fmt[0]:
                    raise Problem(409)
                db.commit()
                return self.reply(200, document(old))
            doc_id = str(uuid4())
            blob = self.server.root / (doc_id + ".body")
            os.replace(path, blob)
            try:
                db.execute("""INSERT INTO docs(customer,request,id,name,type,size,digest)
                              VALUES (?,?,?,?,?,?,?)""", (customer, key, doc_id, name, fmt[0], size, digest.hexdigest()))
                db.commit()
            except Exception:
                blob.unlink(missing_ok=True)
                raise
            if self.server.faults and self.headers.get("X-Demo-Fault") == "lose-first-ack":
                self.close_connection = True
                return
            self.reply(201, {"id": doc_id, "name": name, "size": size, "type": fmt[0]})
        finally:
            path.unlink(missing_ok=True)

    def dispatch(self):
        customer = CUSTOMERS.get(self.headers.get("Authorization"))
        if not customer:
            raise Problem(401)
        url = urlsplit(self.path)
        with closing(self.server.connect()) as db, db:
            if url.path == "/documents":
                if self.command == "POST":
                    return self.upload(db, customer)
                if self.command != "GET":
                    raise Problem(405)
                params = parse_qs(url.query)
                try:
                    after = int(params.get("after", ["0"])[0])
                    limit = int(params.get("limit", ["25"])[0])
                    if not 0 <= after < 2**63 or not 1 <= limit <= 100:
                        raise ValueError()
                except ValueError:
                    raise Problem(400)
                rows = db.execute("""SELECT * FROM docs WHERE customer=? AND deleted=0 AND (?=0 OR seq<?)
                                     ORDER BY seq DESC LIMIT ?""", (customer, after, after, limit + 1)).fetchall()
                return self.reply(200, {"items": list(map(document, rows[:limit])),
                                        "next": rows[limit-1]["seq"] if len(rows) > limit else None})
            parts = url.path.split("/")
            if len(parts) != 3 or parts[1] != "documents":
                raise Problem(404)
            try:
                doc_id = str(UUID(parts[2]))
            except ValueError:
                raise Problem(404)
            # Serialize mutations and opening the blob against concurrent deletes.
            db.execute("BEGIN IMMEDIATE")
            row = db.execute("SELECT * FROM docs WHERE customer=? AND id=? AND deleted=0",
                             (customer, doc_id)).fetchone()
            if not row:
                raise Problem(404)
            blob = self.server.root / (doc_id + ".body")
            if self.command == "GET":
                try:
                    src = blob.open("rb")
                except FileNotFoundError:
                    raise Problem(404)
                with src:
                    db.commit()
                    self.send_response(200)
                    self.send_header("Cache-Control", "no-store")
                    self.send_header("Content-Length", str(row["size"]))
                    self.send_header("Content-Type", MIME[row["type"]])
                    self.end_headers()
                    shutil.copyfileobj(src, self.wfile, 65536)
            elif self.command == "PATCH":
                try:
                    data = json.loads(self.rfile.read(self.length(4096)))
                except (ValueError, UnicodeError):
                    raise Problem(400)
                name = display_name(data.get("name") if isinstance(data, dict) else None)
                db.execute("UPDATE docs SET name=? WHERE id=?", (name, doc_id))
                db.commit()
                self.reply(200, {**document(row), "name": name})
            elif self.command == "DELETE":
                db.execute("UPDATE docs SET deleted=1 WHERE id=?", (doc_id,))
                db.commit()
                blob.unlink(missing_ok=True)
                self.reply(204)
            else:
                raise Problem(405)

    def handle_request(self):
        try:
            self.dispatch()
        except Problem as exc:
            self.reply(exc.status, {"error": exc.status})
        except (ConnectionError, TimeoutError):
            self.close_connection = True
        except (OSError, sqlite3.Error):
            self.reply(500, {"error": 500})

    do_GET = do_POST = do_PATCH = do_DELETE = handle_request


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--store", default=".demo-store")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--max-bytes", type=int, default=LIMIT)
    args = parser.parse_args()
    with Service(args.store, args.port, args.max_bytes) as server:
        print(f"Docery demo listening on http://localhost:{server.server_port}", flush=True)
        server.serve_forever()
