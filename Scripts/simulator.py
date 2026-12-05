"""Inspect installed destinations, run the HTTP/UI smoke tests and capture real evidence."""
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import platform
import re
import signal
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Server"))
from service import Service, CUSTOMERS

PROJECT = ["xcodebuild", "-project", str(ROOT / "Example/DoceryDemo.xcodeproj"),
           "-scheme", "DoceryDemo"]
EVIDENCE = ROOT / ".evidence"


def output(command):
    return subprocess.check_output(command, text=True)


def select_device(devices, runtimes, destinations):
    live = {r["identifier"]: r for r in runtimes if r.get("isAvailable")}
    choices = []
    for runtime, entries in devices.items():
        if runtime not in live or ".iOS-" not in runtime:
            continue
        version = tuple(int(v) for v in live[runtime]["version"].split("."))
        for item in entries:
            name, uid = item["name"], item["udid"]
            match = re.search(r"\{[^{}\n]*platform:iOS Simulator[^{}\n]*\bid:\s*" + re.escape(uid) + r"[^{}\n]*\}", destinations)
            if not item.get("isAvailable") or not match or version < (17,):
                continue
            family = item.get("deviceTypeIdentifier", name)
            if "iPhone" not in family and "iPad" not in family:
                continue
            choices.append(("iPhone" not in family, tuple(-v for v in version), name, uid,
                            live[runtime]["version"], match.group()))
    return min(choices) if choices else None


class Driver:
    def __init__(self, base, uid):
        self.base, self.uid = base, uid
        self.server = self.worker = self.movie = None
        self.index = 0

    def start(self):
        self.server = Service(self.base / str(self.index), 8765)
        self.worker = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.worker.start()

    def stop(self):
        if self.server:
            self.server.shutdown()
            self.server.server_close()
            self.worker.join()
            self.server = None

    def end_movie(self):
        if self.movie:
            movie, self.movie = self.movie, None
            movie.send_signal(signal.SIGINT)
            if movie.wait(timeout=20) != 0:
                raise RuntimeError("Simulator video capture failed")

    def close(self):
        try:
            self.end_movie()
        finally:
            self.stop()

    def verify(self):
        import urllib.request
        def get(path):
            req = urllib.request.Request("http://localhost:8765/documents" + path)
            req.add_header("Authorization", next(iter(CUSTOMERS)))
            with urllib.request.urlopen(req, timeout=3) as response:
                return response.read()
        page = json.loads(get(""))
        if len(page["items"]) != 1:
            raise ValueError("Expected exactly one document")
        doc = page["items"][0]
        if get("/" + doc["id"]) != (ROOT / "Example/Fixtures/Harbor-Survey.pdf").read_bytes():
            raise ValueError("Downloaded document differs from the selected fixture")

    def event(self, event):
        if event == "/reset":
            self.stop()
            self.index += 1
            self.start()
        elif event == "/offline":
            self.stop()
        elif event == "/online":
            self.start()
        elif event == "/restart":
            self.stop()
            self.start()
        elif event == "/verify":
            self.verify()
        elif event == "/record":
            self.movie = subprocess.Popen(["xcrun", "simctl", "io", self.uid, "recordVideo",
                                           "--codec=h264", str(EVIDENCE / "walkthrough.mp4")])
        elif event == "/screenshot":
            subprocess.run(["xcrun", "simctl", "io", self.uid, "screenshot",
                            str(EVIDENCE / "my-documents.png")], check=True)
        elif event == "/finish":
            self.end_movie()
            self.verify()
        else:
            raise ValueError("Unrecognized test event")


def main():
    EVIDENCE.mkdir(exist_ok=True)
    inventory = [f"Host architecture: {platform.machine()}"]
    try:
        for cmd in [["sw_vers"], ["xcodebuild", "-version"], ["swift", "--version"],
                    ["xcodebuild", "-showsdks"], ["xcrun", "simctl", "list", "runtimes"],
                    ["xcrun", "simctl", "list", "devices", "available"], PROJECT + ["-showdestinations"]]:
            result = output(cmd)
            inventory.append(" ".join(cmd) + "\n" + result)
        destinations = result.split("Ineligible destinations")[0]
        devices = json.loads(output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
        runtimes = json.loads(output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
        choice = select_device(devices, runtimes, destinations)
        if not choice:
            raise SystemExit("No available iOS 17+ iPhone or iPad UDID matches this scheme. Local candidate evidence required.")
        _, _, name, uid, runtime, destination = choice
        sdk = output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"]).strip()
        inventory.append(f"Simulator SDK: {sdk}\nInstalled runtime: {runtime}\nDevice: {name}\nUDID: {uid}\nScheme destination: {destination}")
    finally:
        report = "\n".join(inventory)
        print(report, flush=True)
        (EVIDENCE / "toolchain.txt").write_text(report)
    args = PROJECT + ["-configuration", "Debug", "-destination", "id=" + uid, "-jobs", "2",
                      "-parallel-testing-enabled", "NO", "-maximum-concurrent-test-simulator-destinations", "1",
                      "-derivedDataPath", str(ROOT / "DerivedData"), "CODE_SIGNING_ALLOWED=NO"]
    subprocess.run(args + ["build-for-testing"], check=True)
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        driver = Driver(Path(tmp), uid)
        # Own both loopback ports before launching any tests.
        driver.start()
        stack.callback(driver.close)

        class Control(BaseHTTPRequestHandler):
            def do_POST(self):
                try:
                    driver.event(self.path)
                    self.send_response(204)
                except Exception as exc:
                    print(f"Test driver: {exc}", file=sys.stderr)
                    self.send_response(500)
                self.end_headers()

            def log_message(self, *args):
                pass

        control = stack.enter_context(HTTPServer(("127.0.0.1", 8766), Control))
        threading.Thread(target=control.serve_forever, daemon=True).start()
        stack.callback(control.shutdown)
        results = tempfile.mkdtemp(dir=EVIDENCE)
        subprocess.run(args + ["-resultBundlePath", str(Path(results) / "smoke.xcresult"),
                               "test-without-building"], check=True)
        for filename in ["my-documents.png", "walkthrough.mp4"]:
            if not (EVIDENCE / filename).stat().st_size:
                raise RuntimeError(f"Empty capture: {filename}")


if __name__ == "__main__":
    main()
