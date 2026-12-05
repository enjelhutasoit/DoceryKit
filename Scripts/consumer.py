"""Build an isolated remote-revision or exact-tag consumer and exercise it against real HTTP."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Server"))
from service import Service

REMOTE = "https://github.com/enjelhutasoit/DoceryKit.git"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("revision", "tag"))
    parser.add_argument("sha", help="verified full main commit SHA")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.sha):
        parser.error("a full lowercase commit SHA is required")
    ref = "refs/heads/main" if args.mode == "revision" else "refs/tags/1.0.0^{}"
    refs = subprocess.check_output(["git", "ls-remote", REMOTE, ref], text=True).splitlines()
    if len(refs) != 1 or refs[0].split()[0] != args.sha:
        sys.exit("Remote ref does not identify the verified commit")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        consumer = root / "Consumer"
        shutil.copytree(ROOT / "Example/Consumer", consumer, ignore=shutil.ignore_patterns(".build", ".swiftpm", "Package.resolved"))
        manifest = consumer / "Package.swift"
        if args.mode == "revision":
            manifest.write_text(manifest.read_text().replace('exact: "1.0.0"', f'revision: "{args.sha}"'))
        isolated = ["--cache-path", str(root / "cache"), "--config-path", str(root / "configuration"),
                    "--security-path", str(root / "security"), "--disable-dependency-cache"]
        subprocess.run(["swift", "package", *isolated, "resolve"], cwd=consumer, check=True)
        pins = json.loads((consumer / "Package.resolved").read_text())["pins"]
        if len(pins) != 1 or pins[0]["location"] != REMOTE or pins[0]["state"]["revision"] != args.sha:
            sys.exit("Package.resolved does not match the remote SDK")
        if args.mode == "tag" and pins[0]["state"].get("version") != "1.0.0":
            sys.exit("Package.resolved does not contain version 1.0.0")
        with Service(root / "reference", 0) as server:
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                subprocess.run(["swift", "run", *isolated, "--jobs", "2", "AdoptionProbe",
                                f"http://localhost:{server.server_port}",
                                str(ROOT / "Example/Fixtures/Harbor-Survey.pdf")], cwd=consumer, check=True)
            finally:
                server.shutdown()
                thread.join()
        print(f"Verified {args.mode} at {args.sha}")


if __name__ == "__main__":
    main()
