#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE
"""Exercise the actual TuneMenderVisual executable. Run on a Mac with a GPU.

    python3 -B scripts/test-visual-engines.py build/TuneMender.app
    python3 -B scripts/test-visual-engines.py vendor/visual-engines

Use --expect-no-gl in an environment that denies accelerated OpenGL.
"""
import argparse
import contextlib
import fcntl
import math
import os
from pathlib import Path
import select
import signal
import struct
import subprocess
import tempfile
import time


MAGIC = 0x32564D54
MILK, GOOM, AVS = range(1, 4)
OK, REJECTED, NO_GL = range(3)
SILENCE = bytes(4096 * 4)
SIZE = (320, 240)


def tone(channel):
    samples = [0.0] * 4096
    samples[channel::2] = [0.82 * math.sin(2 * math.pi * 440 * i / 44100) for i in range(2048)]
    return struct.pack("<4096f", *samples)


LEFT, RIGHT = tone(0), tone(1)
PULSE = struct.pack("<4096f", *([0.0] * 3072 + [1.0, -1.0] * 512))


def header(engine, size=SIZE, length=0, trigger=0, elapsed=33, options=0):
    return struct.pack("<8I", MAGIC, engine, *size, length, trigger, elapsed, options)


def write(fd, data):
    while data:
        n = os.write(fd, data)
        assert n > 0
        data = data[n:]


def read(fd, count):
    data = bytearray()
    while len(data) < count:
        part = os.read(fd, count - len(data))
        if not part:
            raise EOFError(f"helper closed after {len(data)} of {count} bytes")
        data.extend(part)
    return bytes(data)


def spawn(exe, commands, replies):
    # Reserve sources above 4 so dup2 never aliases another action or retains CLOEXEC.
    source = fcntl.fcntl(commands, fcntl.F_DUPFD_CLOEXEC, 5)
    target = fcntl.fcntl(replies, fcntl.F_DUPFD_CLOEXEC, 5)
    actions = [(os.POSIX_SPAWN_OPEN, fd, "/dev/null", os.O_RDWR, 0) for fd in range(3)]
    actions.extend([(os.POSIX_SPAWN_DUP2, source, 3), (os.POSIX_SPAWN_DUP2, target, 4)])
    try:
        return os.posix_spawn(exe, [exe, str(os.getpid())],
                              {"HOME": os.getcwd(), "TMPDIR": os.getcwd()}, file_actions=actions)
    finally:
        os.close(source)
        os.close(target)


class Helper:
    def __init__(self, exe, engine):
        self.engine = engine
        source, self.commands = os.pipe()
        self.replies, target = os.pipe()
        try:
            self.pid = spawn(exe, source, target)
        finally:
            os.close(source)
            os.close(target)
        self.frames = 0

    def __enter__(self):
        return self

    def __exit__(self, kind, value, trace):
        signal.alarm(5)
        if self.commands is not None:
            os.close(self.commands)
        if self.replies is not None:
            os.close(self.replies)
        if self.pid:
            if kind:
                with contextlib.suppress(ProcessLookupError):
                    os.kill(self.pid, signal.SIGKILL)
            _, status, usage = os.wait4(self.pid, 0)
            if not kind:
                assert status == 0, f"engine {self.engine} exited with status {status}"
                if self.frames:
                    self.peak = usage.ru_maxrss / (1024 * 1024)  # bytes on macOS
                    print(f"Engine {self.engine}: {self.frames} frames, {self.peak:.1f} MiB peak RSS")
                    assert self.peak < 512, "excessive renderer memory"
        signal.alarm(0)

    def frame(self, sound=SILENCE, preset=b"", trigger=0, elapsed=33, size=SIZE, expect=OK,
              textures=b"", cinema=False):
        signal.alarm(12 if preset or not self.frames else 4)
        options = int(cinema) if self.engine == GOOM else len(textures)
        write(self.commands, header(self.engine, size, len(preset), trigger, elapsed, options) + sound + preset + textures)
        magic, status, count = struct.unpack("<3I", read(self.replies, 12))
        assert magic == MAGIC and status == expect, (hex(magic), status, expect)
        assert count == (size[0] * size[1] * 4 if status == OK else 0), count
        pixels = read(self.replies, count)
        self.frames += bool(count)
        signal.alarm(0)
        return pixels


def test_pipes(exe):
    for data in (b"TM", header(GOOM) + SILENCE[:-1], header(AVS, length=100) + SILENCE + b"bad",
                 header(GOOM, (801, 600)), header(AVS, (320, 239)), header(MILK, (2**32-1, 1)),
                 header(AVS, length=2097153), header(GOOM, trigger=9), header(42), bytes(32),
                 b"TMV1" + header(GOOM)[4:], header(GOOM, options=2), header(AVS, options=1),
                 header(MILK, (2561, 1440)), header(MILK, (2560, 1441)),
                 header(MILK, length=8, options=16*1024*1024 + 1),
                 header(MILK, length=1, options=4) + SILENCE + b"bad",
                 header(GOOM, elapsed=1001), header(GOOM) + SILENCE[:-4] + struct.pack("<f", math.nan)):
        with Helper(exe, GOOM) as h:
            signal.alarm(5)
            write(h.commands, data)
            # EOF mid-command, invalid length or version must never produce a frame.
            os.close(h.commands)
            h.commands = None
            assert os.read(h.replies, 1) == b""

    with Helper(exe, GOOM) as h:
        signal.alarm(5)
        os.close(h.replies)
        h.replies = None
        write(h.commands, header(GOOM) + SILENCE)  # EPIPE without SIGPIPE

    with Helper(exe, GOOM) as h:
        signal.alarm(5)
        write(h.commands, header(GOOM) + SILENCE)
        read(h.replies, 12)
        os.kill(h.pid, signal.SIGKILL)  # mid-response
        assert os.waitpid(h.pid, 0)[1] == signal.SIGKILL
        h.pid = None
        try:
            os.write(h.commands, b"x")
        except BrokenPipeError:
            pass
        else:
            raise AssertionError("request pipe still has a reader")

    with Helper(exe, GOOM) as h:
        signal.alarm(5)
        os.kill(h.pid, signal.SIGSTOP)
        write(h.commands, header(GOOM))
        assert not select.select([h.replies], [], [], 0.2)[0]
        os.kill(h.pid, signal.SIGKILL)
        assert os.read(h.replies, 1) == b""
        assert os.waitpid(h.pid, 0)[1] == signal.SIGKILL
        h.pid = None


def test_parent_exit(exe, rendering):
    # Keep both pipes open in the grandparent: EOF cannot rescue a failed
    # parent monitor. In the second case the main thread blocks in write().
    source, commands = os.pipe()
    replies, target = os.pipe()
    pause, release = os.pipe()
    signal.alarm(8)
    parent = os.fork()
    if not parent:
        try:
            os.close(release)
            spawn(exe, source, target)
            if rendering:
                os.read(pause, 1)
            os._exit(0)
        except BaseException:
            os._exit(1)
    os.close(source)
    os.close(target)
    os.close(pause)
    try:
        if rendering:
            write(commands, header(GOOM, (800, 600)) + SILENCE)
            assert struct.unpack("<3I", read(replies, 12)) == (MAGIC, OK, 800 * 600 * 4)
            write(release, b"x")
        assert os.waitpid(parent, 0)[1] == 0
        poll = select.poll()
        poll.register(commands, select.POLLERR | select.POLLHUP)
        assert poll.poll(3000), "orphan still has its command pipe open"
    finally:
        for fd in commands, replies, release:
            os.close(fd)
    signal.alarm(0)


def test_goom(exe):
    with Helper(exe, GOOM) as h:
        blank = h.frame()
        left, right, pulse = h.frame(LEFT), h.frame(RIGHT), h.frame(PULSE)
        assert len({blank, left, right, pulse}) == 4 and len(set(pulse[::4])) > 2
        for trigger in range(1, 9):
            for command in trigger, 0, trigger, 0:
                h.frame(LEFT, trigger=command)
        for size in (800, 600), (336, 600), (800, 450), (240, 160), SIZE:
            for sound in (SILENCE, LEFT, RIGHT, PULSE) * 4:
                h.frame(sound, size=size)
            for enabled in (True, False):
                h.frame(PULSE, size=size, cinema=enabled)
        write(h.commands, header(AVS))
        signal.alarm(5)
        assert os.read(h.replies, 1) == b""  # cannot change engines in-place


def effect(kind, data):
    return struct.pack("<i", kind) + struct.pack("<I", len(data)) + data


def avs(*effects, clear=True, version=2):
    return f"Nullsoft AVS Preset 0.{version}\x1a".encode() + bytes([clear]) + b"".join(effects)


def avs_access(exe):
    lib = Path(exe).parents[1] / "Frameworks/libavs.dylib"
    imports = subprocess.check_output(["nm", "-u", lib], text=True).split()
    for symbol in ("_dlopen", "_dlsym", "_fopen", "_open", "_mkdir", "_glob"):
        assert symbol not in imports, symbol
    # Valid one-pixel red BMP, a dummy SVP name and AVS Global Variables
    # code asking to write a file. The temporary directory must not change.
    image = struct.pack("<2sIII", b"BM", 58, 0, 54)
    image += struct.pack("<IIIHHIIIIII", 40, 1, 1, 1, 24, 0, 4, 0, 0, 0, 0) + b"\0\0\xff\0"
    Path("red.bmp").write_bytes(image)
    picture = effect(34, struct.pack("<5I", 1, 0, 0, 0, 0) + b"red.bmp\0" + bytes(8))
    module = effect(10, b"disabled.svp".ljust(260, b"\0"))
    variables = bytes(28) + b"\0save=1;\0\0probe.gvm\0\0\0"
    global_vars = struct.pack("<i32sI", 0x4000, b"Jheriko: Global", len(variables)) + variables
    before = set(Path.cwd().iterdir())
    with Helper(exe, AVS) as h:
        assert not any(h.frame(LEFT, avs(module, picture, global_vars)))
        assert not any(h.frame(RIGHT))
    assert set(Path.cwd().iterdir()) == before and Path("red.bmp").read_bytes() == image


def test_avs(exe, folder):
    avs_access(exe)
    # Simple top waveform and bottom spectrum, different colors and channels.
    wave = effect(0, struct.pack("<III", 2, 1, 0xff0000))
    spectrum = effect(0, struct.pack("<III", 16 + 4, 1, 0x0000ff))
    stereo = avs(wave, spectrum, version=1)
    with Helper(exe, AVS) as h:
        blank = h.frame(preset=stereo)
        left, right = h.frame(LEFT), h.frame(RIGHT)
        half = len(blank) // 2
        assert left[:half] != blank[:half] == right[:half] and max(left[2:half:4]) > 200
        assert left[half:] == blank[half:] != right[half:] and max(right[half::4]) > 200
        bad = (b"bad", stereo[:-1], avs(effect(-2, b"\x80")), avs(wave, version=3))
        for preset in bad:
            h.frame(preset=preset, expect=REJECTED)
            assert h.frame(LEFT) == left

    def paint(color):
        return avs(effect(5, struct.pack("<III", color, 0, 1)), clear=False)

    with Helper(exe, AVS) as h:
        blue, red, green = paint(0x0000ff), paint(0xff0000), paint(0x00ff00)
        assert not any(h.frame(preset=blue))
        assert h.frame(LEFT)[:3] == b"\xff\0\0"
        assert h.frame(RIGHT, red)[:3] == b"\xff\0\0"
        assert h.frame(elapsed=1000)[:3] == b"\x7f\0\x7f"
        assert h.frame(elapsed=0)[:3] == b"\x7f\0\x7f"
        assert h.frame(PULSE, green)[:3] == b"\0\0\xff"  # drop oldest mid-fade
        assert h.frame(elapsed=1000)[:3] == b"\0\x7f\x7f"
        assert h.frame(elapsed=1000)[:3] == b"\0\xff\0"
        assert h.frame()[:3] == b"\0\xff\0"  # unmodified feedback

        files = sorted(folder.glob("*.avs"))
        assert len(files) == 35
        for path in files:
            first = h.frame(LEFT, path.read_bytes(), elapsed=0, size=(640, 480))
            for sound in (PULSE, SILENCE, RIGHT, LEFT) * 25:
                last = h.frame(sound, size=(640, 480))
                if last != first and any(last[::4] + last[1::4] + last[2::4]):
                    break
            else:
                raise AssertionError(f"no AVS animation in {path.name}")
        print("AVS: all 35 supplied presets rendered changing pictures")

    # This preset owns a separate Effect List framebuffer. Losing it on
    # destruction costs more than 100 MiB over these 90 switches.
    nested = (folder / "new taste.avs").read_bytes()
    with Helper(exe, AVS) as h:
        for _ in range(90):
            h.frame(LEFT, nested, elapsed=0, size=(640, 480))
    assert h.peak < 100, "AVS leaked buffers on preset changes"


def test_milk(exe, folder, expect_no_gl):
    files = sorted(folder.glob("*.milk"))
    assert len(files) == 3
    with Helper(exe, MILK) as h:
        if expect_no_gl:
            h.frame(preset=files[0].read_bytes(), expect=NO_GL)
            print("MilkDrop: accelerated GL unavailable as expected")
            return
        # A local preset with a red wave on the upper half (MilkDrop y > 0.5).
        custom = b"""[preset00]
fDecay=0
fWaveAlpha=0
fGammaAdj=1
warp=0
wavecode_0_enabled=1
wavecode_0_samples=400
wave_0_per_point1=x=sample; y=0.67+0.25*value1; r=1; g=0; b=0; a=1;
"""
        h.frame(preset=custom)
        blank = h.frame()
        left, right = h.frame(LEFT), h.frame(RIGHT)
        half = len(left) // 2
        assert max(left[2:half:4]) > 200 and not any(left[half+2::4]) and not any(left[::4])
        assert sum(left[2::4]) > 1.2 * max(sum(blank[2::4]), sum(right[2::4]))
        for bad in b"broken", b"[preset00]\n", custom + b"\0", b"[preset00]\nper_frame_1=zoom=(;\n":
            h.frame(preset=bad, expect=REJECTED)
            assert max(h.frame(LEFT)[2::4]) > 200
        h.frame(preset=custom.ljust(2 * 1024 * 1024, b"\n"), elapsed=0)

        # A hard switch for the requested still, then a soft cut driven by
        # playing time. Each half of the two-second fade takes one request.
        solid = b"""[preset00]
fDecay=0
fWaveAlpha=0
fGammaAdj=1
warp=0
shapecode_0_enabled=1
shapecode_0_sides=36
shapecode_0_rad=3
shapecode_0_a=1
shapecode_0_a2=1
shape_0_per_frame1=r=1; g=0; b=0; r2=r; g2=g; b2=b;
"""
        # red.bmp exists in the working directory (avs_access). projectM uses
        # the black internal placeholder and does not search that directory.
        textured = solid + b"shapecode_0_textured=1\nshapecode_0_image=red\n"
        assert not any(h.frame(preset=textured, elapsed=0)[2::4])
        white = textured.replace(b"r=1; g=0; b=0", b"r=1; g=1; b=1")
        key = struct.pack("<3I", 3, 1, 1) + b"red"
        red_pack = key + bytes([255, 0, 0, 255])
        blue_pack = key + bytes([0, 0, 255, 255])
        first = h.frame(preset=white, elapsed=0, textures=red_pack)
        assert max(first[2::4]) > 200 and not any(first[::4])
        for bad in (key, red_pack * 2, red_pack.replace(b"red", b"../"), bytes(12),
                    struct.pack("<3I", 3, 0xffffffff, 1) + b"red" + bytes(4)):
            h.frame(preset=white, textures=bad, expect=REJECTED)
            assert max(h.frame()[2::4]) > 200
        h.frame(preset=white, textures=blue_pack)
        h.frame(elapsed=1000)
        last = h.frame(elapsed=1000)
        assert max(last[::4]) > 200 and not any(last[2::4])
        assert not any(h.frame(preset=white, elapsed=0)[::4])
        for _ in range(6):
            sharp = h.frame(RIGHT, size=(2560, 1440))
            assert len(sharp) == 2560 * 1440 * 4
        del sharp
        red = h.frame(preset=solid, elapsed=0)
        blue = solid.replace(b"r=1; g=0; b=0", b"r=0; g=0; b=1")
        start = h.frame(preset=blue)
        mid, end = h.frame(elapsed=1000), h.frame(elapsed=1000)
        assert sum(red[2::4]) and sum(start[2::4]) > sum(start[::4])
        assert sum(mid[2::4]) and sum(mid[::4])
        assert not any(end[2::4]) and sum(end[::4])

        for path in files:
            start = h.frame(LEFT, path.read_bytes(), size=(1280, 720))
            mid = h.frame(PULSE, elapsed=1000, size=(1280, 720))
            end = h.frame(RIGHT, elapsed=1000, size=(1280, 720))
            assert len({start, mid, end}) == 3 and len(set(end[::4])) > 2, path
            for sound in (SILENCE, LEFT, RIGHT, PULSE) * 8:
                h.frame(sound, size=(404, 720))
        print("MilkDrop: user preset, rejection, three supplied presets and smooth transitions")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, nargs="?", default=Path("build/TuneMender.app"))
    parser.add_argument("--expect-no-gl", action="store_true")
    args = parser.parse_args()
    package = args.package.resolve()
    if package.suffix == ".app":
        package /= "Contents"
    exe = str(package / "Helpers/TuneMenderVisual")
    assert os.access(exe, os.X_OK), exe
    milk = package / "Resources/MilkDrop"
    if package.name == "visual-engines":
        milk = Path(__file__).resolve().parents[1] / "Visualizations/MilkDrop"
    start = time.monotonic()
    with tempfile.TemporaryDirectory() as work, contextlib.ExitStack() as cleanup:
        cleanup.callback(os.chdir, Path.cwd())
        os.chdir(work)
        test_parent_exit(exe, False)
        test_parent_exit(exe, True)
        test_pipes(exe)
        test_goom(exe)
        test_avs(exe, package / "Resources/AVS")
        test_milk(exe, milk, args.expect_no_gl)
    print(f"Visual engine integration tests passed in {time.monotonic()-start:.1f}s")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O to enable assertions")
    main()
