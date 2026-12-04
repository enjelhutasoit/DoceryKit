import base64
from contextlib import contextmanager
import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from uuid import uuid4

from service import Service

PDF = (Path(__file__).resolve().parents[1] / "Example/Fixtures/Harbor-Survey.pdf").read_bytes()


class ServiceTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)

    @contextmanager
    def running(self):
        with Service(self.root, 0, len(PDF), faults=True) as server:
            self.port = server.server_port
            thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02})
            thread.start()
            try:
                yield
            finally:
                server.shutdown()
                thread.join()

    def call(self, method, path="/documents", body=None, customer="harbor", **headers):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=3)
        try:
            conn.request(method, path, body, {"Authorization": f"Bearer local-{customer}-only", **headers})
            response = conn.getresponse()
            data = response.read()
            if data and response.getheader("Content-Type") == "application/json":
                data = json.loads(data)
            return response.status, data
        finally:
            conn.close()

    def upload(self, key=None, data=PDF, customer="harbor", name="Harbor.pdf", **headers):
        return self.call("POST", body=data, customer=customer, **{
            "Idempotency-Key": key or str(uuid4()), "Content-Type": "application/pdf",
            "X-Name-B64": base64.b64encode(name.encode()).decode(), **headers})

    def test_size_type_and_display_name(self):
        with self.running():
            self.assertEqual(self.upload()[0], 201)
            self.assertEqual(self.upload(data=PDF+b"x")[0], 413)
            self.assertEqual(self.upload(data=b"")[0], 415)
            self.assertEqual(self.upload(data=b"invalid")[0], 415)
            self.assertEqual(self.upload(name="../escape.pdf")[0], 422)

    def test_all_customer_boundaries(self):
        with self.running():
            key = str(uuid4())
            doc = self.upload(key)[1]
            path = "/documents/" + doc["id"]
            self.assertEqual(self.call("GET", customer="meadow")[1]["items"], [])
            for method, body in [("GET", None), ("PATCH", b'{"name":"New"}'), ("DELETE", None)]:
                self.assertEqual(self.call(method, path, body, customer="meadow")[0], 404)
            self.assertNotEqual(self.upload(key, customer="meadow")[1]["id"], doc["id"])
            self.assertEqual(self.call("GET", customer="unknown")[0], 401)

    def test_lifecycle_pagination_and_errors(self):
        with self.running():
            first, second = self.upload()[1], self.upload()[1]
            self.assertEqual(first["name"], second["name"])
            self.assertNotEqual(first["id"], second["id"])
            page = self.call("GET", "/documents?limit=1")[1]
            self.assertEqual(page["items"], [first])
            self.assertEqual(self.call("GET", f"/documents?limit=1&after={page['next']}")[1],
                             {"items": [second], "next": None})
            self.assertEqual(self.call("GET", "/documents?limit=101")[0], 400)
            path = "/documents/" + first["id"]
            self.assertEqual(self.call("GET", path), (200, PDF))
            self.assertEqual(self.call("PATCH", path, b'{"name":" " }')[0], 422)
            self.assertEqual(self.call("PATCH", path, b'{"name":"Fictional pier"}')[1]["name"], "Fictional pier")
            self.assertEqual(self.call("DELETE", path)[0], 204)
            for method in ["GET", "PATCH", "DELETE"]:
                self.assertEqual(self.call(method, path)[0], 404)
            (self.root / (second["id"] + ".body")).unlink()
            self.assertEqual(self.call("GET", "/documents/" + second["id"])[0], 404)
