# Loopback service

From the repository root, run `python3 Server/service.py`. The iOS Simulator can reach the Mac at `http://localhost:8765`. Only one server should own a store. Stop with Control-C. Restarting reopens SQLite and its generated-ID body files. To reset, stop the process and remove only the disposable `.demo-store` directory you started it with. For a separate store use `--store PATH`.

Each request uses `Authorization: Bearer local-harbor-only` or `Bearer local-meadow-only` for two fictional customers. These public demo values belong in the host. The UI smoke driver needs ports 8765 and 8766 free and creates a disposable store.

| Operation | HTTP | Successful result |
|---|---|---|
| Submit | POST /documents | 201 receipt on first commit, 200 receipt on replay |
| List | GET /documents?after=0&limit=25 | items and integer next cursor, null at end |
| Download | GET /documents/{id} | Original file bytes |
| Rename | PATCH /documents/{id} with JSON {"name":"Fictional pier"} | Updated receipt |
| Delete | DELETE /documents/{id} | 204 |

Uploads use a raw file body, Content-Length, matching Content-Type, UUID Idempotency-Key and UTF-8 filename encoded in X-Name-B64. Receipts contain id (UUID string), name, type (pdf/jpeg/png) and size (bytes). Extensions and magic bytes must match. This checks format signatures only. The default limit is 20 MiB and the service supports `--max-bytes`. Coordinate client and server limits. The service reads chunks of at most 64 KiB.

A SQLite uniqueness constraint scopes each request key to its customer. Acknowledgements follow the commit. Reusing a key with different bytes returns 409. Deleted keys retain a tombstone and return 410 on replay. Another customer receives 404 on every object operation. Missing blobs return 404 on download. Object keys are generated independently of filenames. The server disables request logging. This sample assumes one local service process, trusted local storage, foreground clients and fictional files.

The integration suite enables a test-only fault that closes the connection immediately after commit and before acknowledgement. Run `python3 -m unittest discover -s Server -v` to exercise this with a service restart and verify one document and identical bytes. The normal startup command disables fault injection.
