#!/usr/bin/env python3
"""Exercise the actual Sparkle updater with a throwaway app and loopback feed."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import argparse
import os
import zipfile
from pathlib import Path
import plistlib
import subprocess
import tempfile
import threading
import time
import uuid
import updates


def command(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, **kwargs)


class LocalHandler(SimpleHTTPRequestHandler):
    requests = 0

    def do_GET(self):
        LocalHandler.requests += 1
        super().do_GET()

    def log_message(self, fmt, *args):
        pass


def probe(root, sparkle):
    home = root / "installed"
    app = home / "UpdateProbe.app"
    binary = app / "Contents/MacOS/UpdateProbe"
    info = app / "Contents/Info.plist"
    binary.parent.mkdir(parents=True)
    (app / "Contents/Frameworks").mkdir()
    command("ditto", sparkle / "Sparkle.framework", app / "Contents/Frameworks/Sparkle.framework")
    command("xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "-D", "TM_SPARKLE",
            "-D", "TM_UPDATER_TEST", "-F", sparkle, "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
            "Sources/TuneMenderCore/UpdatePolicy.swift", "Sources/TuneMenderCore/LaunchWindow.swift",
            "Sources/TuneMenderApp/ReleaseUpdater.swift", "scripts/test-updater.swift", "-o", binary)
    key = root / "seed"
    # The seed never enters the app, the HTTP root, stdout or a keychain.
    public = command("xcrun", "swift", "-e", """
        import Foundation
        import CryptoKit
        let key = Curve25519.Signing.PrivateKey()
        try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: CommandLine.arguments.last!))
        print(key.publicKey.rawRepresentation.base64EncodedString())
    """, key, stdout=subprocess.PIPE).stdout.strip()
    key.chmod(0o600)
    tool = sparkle / "bin/sign_update"
    www = root / "feed"
    www.mkdir()
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(LocalHandler, directory=www))
    base = f"http://127.0.0.1:{server.server_port}"
    url = base + "/appcast.xml"
    data = updates.configure(dict(CFBundleName="UpdateProbe", CFBundleExecutable="UpdateProbe",
                                  CFBundleIdentifier="org.tunemender.updateprobe." + uuid.uuid4().hex,
                                  CFBundlePackageType="APPL", LSMinimumSystemVersion="14.0", LSUIElement=True),
                             "local", url, public)
    archive = www / "Probe.zip"
    feed = www / "appcast.xml"

    def build(number):
        data.update(CFBundleVersion=str(number), CFBundleShortVersionString=f"1.{number}")
        info.write_bytes(plistlib.dumps(data))
        command("scripts/sign-app.sh", app, stderr=subprocess.PIPE)

    build(2)
    command("ditto", "-c", "-k", "--keepParent", app, archive)
    signature = updates.sign(tool, key, archive, "-p")
    command("xcrun", "swift", "scripts/verify-update.swift", public, signature, archive)
    updates.appcast(data, archive, base + "/Probe.zip", signature, "Second build", feed)
    updates.sign(tool, key, feed)
    updates.sign(tool, key, feed, "--verify")
    valid_feed = feed.read_bytes()
    valid_archive = archive.read_bytes()
    build(1)

    # Dry-run release XML generation with a metadata-only ZIP. No public URL is opened.
    synthetic = updates.configure(dict(CFBundleName="TuneMender", CFBundleIdentifier=updates.BUNDLE,
                                     CFBundleVersion="42", CFBundleShortVersionString="1.2",
                                     LSMinimumSystemVersion="14.0"), "public",
                                  "https://github.com/example/releases-only/releases/latest/download/appcast.xml", public)
    candidate = root / "TuneMender-1.2.zip"
    with zipfile.ZipFile(candidate, "w") as package:
        package.writestr("TuneMender.app/Contents/Info.plist", plistlib.dumps(synthetic))
    notes = root / "notes.txt"
    notes.write_text("Test release & notes")
    sources = root / "TuneMender-1.2-third-party-sources.zip"
    with zipfile.ZipFile(sources, "w") as package:
        package.writestr("README.txt", "Synthetic sources")
    output = root / "candidate.xml"
    updates.publish_candidate(argparse.Namespace(archive=candidate, sources=sources, tag="v1.2", tool=tool,
                                               key=key, output=output, notes=notes, previous_build=41))
    updates.sign(tool, key, output, "--verify")
    assert "/releases/download/v1.2/TuneMender-1.2.zip" in output.read_text()

    def test(mode, witness):
        result = subprocess.run([binary, mode], text=True, capture_output=True, timeout=32)
        if result.returncode or witness not in result.stdout:
            raise RuntimeError(f"{mode}: {result.returncode} {result.stdout} {result.stderr[-1800:]}")
        if mode != "install":
            assert plistlib.loads(info.read_bytes())["CFBundleVersion"] == "1"
        print(mode, "passed", flush=True)

    try:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        feed.unlink()
        test("startup", "offline startup")
        assert LocalHandler.requests == 0
        test("offline", "rejected offline 2001")
        feed.write_bytes(valid_feed.replace(b"Second build", b"Altered feed"))
        test("bad-feed", "rejected bad-feed 1000")
        feed.write_bytes(valid_feed)
        archive.write_bytes(valid_archive[:-1] + bytes([valid_archive[-1] ^ 1]))
        test("bad-archive", "rejected bad-archive 4005")
        archive.write_bytes(valid_archive)
        test("cancel", "dismissed")
        test("install", "deferred")
        marker = home / "upgraded.txt"
        for _ in range(120):
            if marker.exists():
                break
            time.sleep(0.25)
        assert plistlib.loads(info.read_bytes())["CFBundleVersion"] == "2"
        assert marker.read_text() == "session preferences launchWindow"
        command("codesign", "--verify", "--deep", "--strict", app)
        print("Restarted build 2 preserved preferences, session and launch choice.")
    finally:
        server.server_close()
        # This test owns the unique app domain even if a probe failed early.
        subprocess.run(["defaults", "delete", data["CFBundleIdentifier"]], capture_output=True)


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    dependency = command("scripts/prepare-sparkle.sh", stdout=subprocess.PIPE).stdout.strip()
    with tempfile.TemporaryDirectory(prefix="tm-update-test-") as directory:
        probe(Path(directory), Path(dependency))
