# Verification

Run the loopback integration suite with `python3 -m unittest discover -s Server -v`. Swift package checks use `swift test --jobs 2`. For the simulator, run `python3 Scripts/simulator.py` with Xcode and a compatible installed runtime. The driver records the host OS and architecture, simulator SDK, runtime, destination and UDID.

The demo smoke test selects the fictional PDF in Files, submits it, restarts both the app and service, opens the row in Quick Look, and compares the stored bytes. The outage test submits while the service is stopped and retries with the same staged file. The simulator job archives its screenshot, silent video and inventory. On a verified release these become durable [release assets](https://github.com/enjelhutasoit/DoceryKit/releases/tag/1.0.0).

VoiceOver, accessibility text sizes and dark appearance require separate manual inspection. The automated smoke tests exercise the standard simulator appearance.

## Clean checkout HTTP checks

Executed under Debian GNU/Linux 13 (trixie), x86_64, Python 3.12.16. The suite uses a real loopback TCP socket, SQLite, a temporary document directory and the bundled fictional PDF. Tests cover lost acknowledgement, server restart, concurrent replay, interrupted body transfer, name conflicts, pagination, customer isolation, format and size validation, rename, delete and download integrity.

~~~text
test_all_customer_boundaries (test_service.ServiceTests.test_all_customer_boundaries) ... ok
test_concurrent_duplicates_share_one_receipt (test_service.ServiceTests.test_concurrent_duplicates_share_one_receipt) ... ok
test_disconnect_mid_body_preserves_no_partial_document (test_service.ServiceTests.test_disconnect_mid_body_preserves_no_partial_document) ... ok
test_jpeg_png_and_content_type_validation (test_service.ServiceTests.test_jpeg_png_and_content_type_validation) ... ok
test_lifecycle_pagination_and_errors (test_service.ServiceTests.test_lifecycle_pagination_and_errors) ... ok
test_lost_ack_restart_and_retry (test_service.ServiceTests.test_lost_ack_restart_and_retry) ... ok
test_size_type_and_display_name (test_service.ServiceTests.test_size_type_and_display_name) ... ok

----------------------------------------------------------------------
Ran 7 tests in 0.237s

OK
~~~

Fixture SHA-256: `7e3f5e40c25e32d5493e933361ebd0a995a84472f50b2f8d7e39b942fb05286e`.
