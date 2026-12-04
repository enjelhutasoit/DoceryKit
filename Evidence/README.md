# Verification

Run the loopback integration suite with `python3 -m unittest discover -s Server -v`. Swift package checks use `swift test --jobs 2`. For the simulator, run `python3 Scripts/simulator.py` with Xcode and a compatible installed runtime. The driver records the host OS and architecture, simulator SDK, runtime, destination and UDID.

The demo smoke test selects the fictional PDF in Files, submits it, restarts both the app and service, opens the row in Quick Look, and compares the stored bytes. The outage test submits while the service is stopped and retries with the same staged file. The simulator job archives its screenshot, silent video and inventory. On a verified release these become durable [release assets](https://github.com/enjelhutasoit/DoceryKit/releases/tag/1.0.0).

VoiceOver, accessibility text sizes and dark appearance require separate manual inspection. The automated smoke tests exercise the standard simulator appearance.
