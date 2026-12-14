#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE. See third-party/build-scripts-LICENSE.txt.
# Pass the signed .app, or omit it to check the standalone visual helper build.
set -eu
cd "$(dirname "$0")/.."
exec python3 -B - "$@" <<'PY'
from pathlib import Path
import os
import re
import subprocess
import sys
sys.path.insert(0, "scripts/visual-engines")
from sources import digest, manifest, verify_tree


def require(condition, detail):
    if not condition:
        sys.exit(f"Visual engines: {detail}")


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def symbols(path, mode):
    return {line.split()[-1] for line in run("nm", mode, path).splitlines() if line.strip()}


def libraries(path):
    return [line.strip().split(" (compatibility")[0] for line in run("otool", "-L", path).splitlines()[1:]]


build = Path("vendor/visual-engines")
app = Path(sys.argv[1]) if len(sys.argv) > 1 else None
contents = app / "Contents" if app else build
helper = contents / "Helpers/TuneMenderVisual"
resources = contents / "Resources"
engines = {
    "libprojectM-4.4.dylib": "_projectm_",
    "libgoom.dylib": "_macamp_goom_",
    "libavs.dylib": "_avs_",
}
if app:
    run("codesign", "--verify", "--strict", "--deep", app)
    main = contents / "MacOS/TuneMender"
    arch = run("lipo", "-archs", main)
    for dependency in libraries(main):
        require(Path(dependency).name not in engines, f"app links {dependency}")
else:
    arch = os.getenv("ARCH") or os.uname().machine
require(arch in ("arm64", "x86_64"), f"unexpected architecture {arch}")
require(os.access(helper, os.X_OK), f"missing executable {helper}")
imports = symbols(helper, "-u")
for binary in [helper] + [contents / "Frameworks" / name for name in engines]:
    require(binary.is_file() and not binary.is_symlink(), f"missing or linked {binary}")
    run("codesign", "--verify", "--strict", binary)
    require(run("lipo", "-archs", binary).split() == [arch], f"wrong architecture for {binary}")
    commands = run("otool", "-l", binary)
    require(re.search(r"cmd LC_BUILD_VERSION\s+cmdsize \d+\s+platform (?:1|macos)\s+minos 14\.0\s", commands),
            f"{binary} must target macOS 14.0")
    paths = re.findall(r"cmd LC_RPATH\s+cmdsize \d+\s+path (.*?) \(offset", commands)
    require(paths == (["@executable_path/../Frameworks"] if binary == helper else []),
            f"unexpected search paths for {binary}: {paths}")
    data = binary.read_bytes()
    require(not re.search(rb"/(?:Users|private/tmp|home|opt/homebrew|usr/local|Applications/Xcode[^/]*)/", data),
            f"developer path in {binary}")
    external = [item for item in libraries(binary) if not item.startswith(("/usr/lib/", "/System/Library/"))]
    if binary == helper:
        require(sorted(external) == sorted("@rpath/" + name for name in engines), f"helper links {external}")
        require(Path("scripts/visual-engines/Info.plist").read_bytes() in data, "wrong helper Info.plist")
        continue
    require(external == ["@rpath/" + binary.name], f"{binary} links {external}")
    needed = {name for name in imports if name.startswith(engines[binary.name])}
    missing = needed - symbols(binary, "-gU")
    require(needed and not missing, f"bad linkage for {binary}, missing {missing}")
    if binary.name == "libavs.dylib":
        forbidden = {"_dlopen", "_dlsym", "_open", "_openat", "_fopen", "_freopen", "_mkdir", "_glob",
                     "_ftw", "_nftw", "_opendir", "_creat", "_unlink", "_rename", "_system", "_mprotect"}
        found = forbidden.intersection(name.split("$")[0] for name in symbols(binary, "-u"))
        require(not found, f"AVS imports {found}")
require({"_projectm_set_playback_time", "_projectm_set_memory_texture", "_projectm_load_preset_data", "_avs_preset_set_legacy",
         "_avs_audio_set_legacy", "_macamp_goom_render"} <= imports, "missing helper APIs")

prefix = "MacAmp/Resources/AVS/"
avs = {name[len(prefix):]: sha for name, sha in manifest().items() if name.startswith(prefix)}
require(len(avs) == len(set(avs.values())) == 35, "wrong AVS preset count")
verify_tree(resources / "AVS", avs)
if app:
    milk = {path.name: digest(path) for path in Path("Visualizations/MilkDrop").glob("*.milk")}
    require(len(milk) == len(set(milk.values())) == 3, "expected three distinct MilkDrop presets")
    verify_tree(resources / "MilkDrop", milk)

notices = """TuneMenderVisual-MIT.txt MacAmp-MIT.txt AVS-LICENSE.txt GOOM-LICENSE.txt
projectM-COPYING.txt projectM-LGPL-2.1.txt HLSL-parser.txt projectm-eval.txt
SSE2NEON-LICENSE.txt WDL-EEL2.txt LICENSE.json.txt LICENSE.pevents.txt
LICENSE.stb_image.txt md_fft.txt GLM.txt ETC1-Apache-2.0.txt SOIL2.txt Visual-engines.txt""".split()
for name in notices:
    path = resources / "licenses" / name
    require(path.is_file() and path.stat().st_size, f"missing licence {name}")
    original = build / "Resources/licenses" / name
    if app and original.exists():
        require(digest(path) == digest(original), f"altered licence {name}")
print(f"Visual engines verified for {arch} and macOS 14.0", file=sys.stderr)
PY
