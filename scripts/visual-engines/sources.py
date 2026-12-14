# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE
"""Prepare exactly the same unmodified inputs for a build or a source distribution."""

import hashlib
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile

MACAMP = "76a54046e90d14cee8db4651c9ac1cfa42317928"
PROJECTM = "libprojectM-4.1.8.tar.gz"
ARCHIVES = {
    PROJECTM: ("https://github.com/projectM-visualizer/projectm/releases/download/v4.1.8/" + PROJECTM,
               "f72135e8b8e5fd807f908537255b41ac7ba4830309265e830cb756535487239e"),
    "macamp.tar.gz": ("https://codeload.github.com/alexrel/macamp/tar.gz/" + MACAMP,
                      "e62dbad4a1e2b38001af2fef01cb22c1b27521d3a68cdae5cc91ff76fb464de2"),
}
MANIFEST = Path(__file__).with_name("macamp.sha256")


def digest(path):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        sys.exit(f"Expected a regular, unlinked file at {path}")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def manifest():
    entries = {}
    for line in MANIFEST.read_text().splitlines():
        checksum, name = line.split("  ", 1)
        entries[name] = checksum
    if len(entries) != 328:
        sys.exit("Incomplete MacAmp manifest")
    return entries


def verify_tree(root, expected):
    # Check every directory before descending. This also rejects links to directories,
    # including a symlink at the root, and unexpected empty subdirectories.
    pending = [root]
    files = set()
    directories = {root / parent for name in expected for parent in Path(name).parents}
    while pending:
        folder = pending.pop()
        if not stat.S_ISDIR(folder.lstat().st_mode):
            sys.exit(f"Expected a directory at {folder}")
        for item in folder.iterdir():
            if item in directories:
                pending.append(item)
                continue
            name = item.relative_to(root).as_posix()
            if name not in expected or digest(item) != expected[name]:
                sys.exit(f"Unexpected or modified file at {item}")
            files.add(name)
    if files != set(expected):
        sys.exit(f"Missing files in {root}: {sorted(set(expected) - files)}")


def archive(folder, name, offline):
    url, checksum = ARCHIVES[name]
    path = folder / name
    if offline or os.path.lexists(path):
        if digest(path) != checksum:
            sys.exit(f"Wrong SHA-256 for {path}")
    else:
        with tempfile.TemporaryDirectory(dir=folder) as work:
            download = Path(work) / name
            subprocess.run(["curl", "-fsSL", "--retry", "2", "-o", download, url], check=True)
            if digest(download) != checksum:
                sys.exit(f"Wrong SHA-256 for {url}")
            download.replace(path)
    return path


def extract_macamp(cache, dest, offline, expected):
    # Keep only the verified subset in the source cache. The full archive is
    # transient and is never part of a distribution.
    prefix = "macamp-" + MACAMP + "/"
    target = dest if offline else cache
    with tempfile.TemporaryDirectory(dir=target) as work:
        tree = Path(work) / "macamp"
        tree.mkdir()
        source = archive(cache if offline else Path(work), "macamp.tar.gz", offline)
        paths = ["LICENSE", "MacAmp/Vendor/GOOM", "MacAmp/Vendor/AVS", "MacAmp/Resources/AVS"]
        subprocess.run(["tar", "-xzf", source, "-C", tree, "--strip-components=1",
                        *(prefix + path for path in paths)], check=True)
        verify_tree(tree, expected)
        tree.rename(target / "macamp")
    return target / "macamp"


def prepare(dest):
    offline = os.getenv("ARCHIVES")
    cache = Path(offline or "vendor/visual-sources")
    if not offline:
        cache.mkdir(parents=True, exist_ok=True)
    dest.mkdir(parents=True, exist_ok=True)
    projectm = archive(cache, PROJECTM, offline)
    if not os.path.lexists(dest / PROJECTM):
        shutil.copyfile(projectm, dest / PROJECTM)
    if digest(dest / PROJECTM) != ARCHIVES[PROJECTM][1]:
        sys.exit("Wrong projectM archive")

    expected = manifest()
    subset = cache / "macamp"
    if not os.path.lexists(subset):
        subset = extract_macamp(cache, dest, offline, expected)
    verify_tree(subset, expected)
    if not os.path.lexists(dest / "macamp"):
        shutil.copytree(subset, dest / "macamp", symlinks=True)
    verify_tree(dest / "macamp", expected)


if __name__ == "__main__":
    try:
        prepare(Path(sys.argv[1]))
    except (OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Visual sources: {error}")
