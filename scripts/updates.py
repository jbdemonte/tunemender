#!/usr/bin/env python3
"""Build a configured plist or sign one offline GitHub Releases appcast."""
import argparse
from base64 import b64decode
import os
from pathlib import Path
import plistlib
import re
import subprocess
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET
import zipfile

BUNDLE = "io.github.jbdemonte.tunemender"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def validate_channel(mode, feed, key):
    url = urlsplit(feed)
    require(not (url.query or url.fragment or url.username or url.password), "Invalid feed URL")
    require(len(b64decode(key, validate=True)) == 32, "Expected a base64-encoded public Ed25519 key")
    if mode == "local":
        require(url.scheme == "http" and url.hostname == "127.0.0.1" and url.port and
                url.path == "/appcast.xml", "Use an explicit loopback port and /appcast.xml for tests")
    elif mode == "public":
        require(re.fullmatch(r"https://github\.com/[\w.-]+/[\w.-]+/releases/latest/download/appcast\.xml",
                             feed, re.ASCII), "Expected a public GitHub Releases appcast URL")
    else:
        raise SystemExit("UPDATE_MODE must be local or public")


def configure(info, mode, feed, key):
    validate_channel(mode, feed, key)
    if mode == "local":
        require(info["CFBundleIdentifier"] != BUNDLE, "Local updates require a separate test identifier")
        info["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
    else:
        require(info["CFBundleIdentifier"] == BUNDLE, "Unexpected release bundle identifier")
    info.update(TMUpdateMode=mode, SUFeedURL=feed, SUPublicEDKey=key,
                SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False, SUAllowsAutomaticUpdates=False,
                SUEnableSystemProfiling=False, SUScheduledCheckInterval=86400,
                SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True,
                SUVerifyUpdateBeforeExtraction=True, SUSignedFeedFailureExpirationInterval=0)
    return info


def appcast(info, archive, url, signature, notes, output):
    root = ET.Element("rss", version="2.0")
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = info["CFBundleName"]
    ET.SubElement(channel, f"{{{NS}}}bundleIdentifier").text = info["CFBundleIdentifier"]
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = info["CFBundleShortVersionString"]
    ET.SubElement(item, f"{{{NS}}}version").text = info["CFBundleVersion"]
    ET.SubElement(item, f"{{{NS}}}shortVersionString").text = info["CFBundleShortVersionString"]
    ET.SubElement(item, f"{{{NS}}}minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    ET.SubElement(item, "description", {f"{{{NS}}}descriptionFormat": "plain-text"}).text = notes
    ET.SubElement(item, "enclosure", {f"{{{NS}}}edSignature": signature}, url=url,
                  length=str(archive.stat().st_size), type="application/octet-stream")
    ET.ElementTree(root).write(output, encoding="utf-8", xml_declaration=True)


def sign(tool, key, path, *args):
    return subprocess.check_output([tool, "--ed-key-file", key, *args, path], text=True).strip()


def publish_candidate(args):
    # No uploads. Run only after making the ZIP and matching sources available.
    archive = args.archive.resolve()
    require(args.sources.is_file() and args.sources.stat().st_size > 0, "Third-party sources missing")
    with zipfile.ZipFile(archive) as package:
        info = plistlib.loads(package.read("TuneMender.app/Contents/Info.plist"))
    validate_channel(info.get("TMUpdateMode"), info.get("SUFeedURL", ""), info.get("SUPublicEDKey", ""))
    require(info["TMUpdateMode"] == "public" and info["CFBundleIdentifier"] == BUNDLE, "Not a public build")
    build = int(info["CFBundleVersion"])
    require(0 <= args.previous_build < build, "The build number must increase")
    version = info["CFBundleShortVersionString"]
    require(archive.name == f"TuneMender-{version}.zip" and
            args.sources.name == f"TuneMender-{version}-third-party-sources.zip", "Release filenames disagree")
    require(re.fullmatch(r"[\w.-]+", args.tag, re.ASCII), "Invalid GitHub release tag")
    feed = info["SUFeedURL"]
    target = feed.split("/latest/")[0] + f"/download/{args.tag}/{archive.name}"
    notes = args.notes.read_text(encoding="utf-8").strip()
    require(notes and len(notes) <= 64_000, "Provide concise UTF-8 release notes")
    key = args.key.resolve()
    require(key.is_file() and not key.is_relative_to(Path(__file__).resolve().parents[1]),
            "Use a signing key outside the source tree")
    require(not key.stat().st_mode & 0o077, "Restrict the signing key to its owner")
    require(not args.output.exists() and args.output.suffix == ".xml", "Use a new XML output file")
    signature = sign(args.tool, key, archive, "-p")
    # Verify the archive signature against the public key in the shipped app
    # before issuing an appcast. A different signing key must fail closed.
    subprocess.run(["xcrun", "swift", Path(__file__).with_name("verify-update.swift"),
                    info["SUPublicEDKey"], signature, archive], check=True)
    temp = args.output.with_name(".pending-" + args.output.name)
    require(not temp.exists(), "A pending feed already exists")
    try:
        appcast(info, archive, target, signature, notes, temp)
        sign(args.tool, key, temp)
        sign(args.tool, key, temp, "--verify")
        temp.rename(args.output)
    finally:
        if temp.exists():
            temp.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    config = commands.add_parser("configure")
    config.add_argument("plist", type=Path)
    feed = commands.add_parser("appcast")
    for option in ("tool", "key", "archive", "sources", "notes", "output"):
        feed.add_argument("--" + option, type=Path, required=True)
    feed.add_argument("--tag", required=True)
    feed.add_argument("--previous-build", type=int, required=True)
    args = parser.parse_args()
    if args.action == "configure":
        info = plistlib.loads(args.plist.read_bytes())
        configure(info, os.environ["UPDATE_MODE"], os.environ["UPDATE_FEED_URL"], os.environ["UPDATE_PUBLIC_KEY"])
        args.plist.write_bytes(plistlib.dumps(info, sort_keys=False))
    else:
        publish_candidate(args)


if __name__ == "__main__":
    main()
