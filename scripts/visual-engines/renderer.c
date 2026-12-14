// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jean-Baptiste DEMONTE
// Process boundary for the three external visualizers. No paths in the protocol.
#include "renderer.h"
#include <MacAmpGoom.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <unistd.h>

enum { Commands = 3, Responses = 4 };
_Static_assert(__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__ && sizeof(float) == 4 &&
               sizeof(Request) == 32, "TMV1 requires little endian Float32 and UInt32");

// The main thread can block inside a driver, an effect or a full pipe.
static void *watchParent(void *context)
{
    int queue = (int)(intptr_t)context;
    struct kevent event;
    while (kevent(queue, NULL, 0, &event, 1, NULL) < 0 && errno == EINTR) {}
    _exit(1); // Parent exited or monitoring failed.
}

static bool monitorParent(const char *text)
{
    char *end;
    long parent = strtol(text, &end, 10);
    if (*end || parent <= 1 || parent > INT_MAX || getppid() != parent) return false;
    int queue = kqueue();
    if (queue < 0) return false;
    struct kevent change;
    EV_SET(&change, parent, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
    if (kevent(queue, &change, 1, NULL, 0, NULL) != 0 || getppid() != parent) return false;
    pthread_t watcher;
    return pthread_create(&watcher, NULL, watchParent, (void *)(intptr_t)queue) == 0;
}

static bool receive(void *buffer, size_t count)
{
    uint8_t *cursor = buffer;
    while (count) {
        ssize_t n = read(Commands, cursor, count);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        cursor += n;
        count -= n;
    }
    return true;
}

static bool sendBytes(const void *buffer, size_t count)
{
    const uint8_t *cursor = buffer;
    while (count) {
        ssize_t n = write(Responses, cursor, count);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        cursor += n;
        count -= n;
    }
    return true;
}

static bool valid(Request r)
{
    if (r.magic != Magic || r.reserved != 0 || r.presetBytes > MaxPreset ||
        r.elapsedMs > 1000 || (r.engine != Goom && r.trigger != 0)) return false;
    switch (r.engine) {
    case MilkDrop:
        return r.width && r.width <= 1280 && r.height && r.height <= 720;
    case Goom:
        return r.width >= 240 && r.width <= 800 && r.height >= 160 && r.height <= 600 &&
               r.trigger <= 8 && !r.presetBytes;
    case Avs:
        return r.width && r.width <= 640 && r.width % 4 == 0 &&
               r.height && r.height <= 480 && r.height % 2 == 0;
    default:
        return false;
    }
}

static bool validSound(const float *pcm)
{
    for (size_t i = 0; i < 2 * Frames; ++i) {
        float s = pcm[i];
        if (!isfinite(s) || s < -1 || s > 1) return false;
    }
    return true;
}

static Status renderGoom(const Frame *frame)
{
    static uint32_t width, height;
    Request r = frame->request;
    if (width != r.width || height != r.height) {
        bool ok = width ? macamp_goom_resize(r.width, r.height, false)
                        : macamp_goom_start(r.width, r.height, false);
        if (!ok) return Fatal;
        width = r.width;
        height = r.height;
    }
    const uint32_t *pixels = macamp_goom_render(frame->pcm + 2 * (Frames - 512), 512,
                                               r.trigger, -1, NULL, NULL);
    if (!pixels) return Fatal;
    memcpy(frame->pixels, pixels, width * height * sizeof(*pixels));
    return Ok;
}

int main(int argc, char **argv)
{
    if (argc != 2 || fcntl(Responses, F_SETNOSIGPIPE, 1) < 0 || !monitorParent(argv[1])) _exit(1);
    Frame frame = {0};
    uint32_t engine = 0;
    size_t capacity = 0;
    Request *r = &frame.request;
    while (receive(r, sizeof(*r))) {
        if (!valid(*r) || (engine && engine != r->engine)) break;
        engine = r->engine;
        if (!receive(frame.pcm, sizeof(frame.pcm)) || !validSound(frame.pcm)) break;
        uint8_t *preset = NULL;
        if (r->presetBytes) {
            preset = malloc(r->presetBytes + 1);
            if (!preset || !receive(preset, r->presetBytes)) {
                free(preset);
                break;
            }
            preset[r->presetBytes] = 0;
        }
        uint32_t bytes = r->width * r->height * sizeof(uint32_t);
        if (bytes > capacity) {
            free(frame.pixels);
            frame.pixels = malloc(bytes);
            if (!frame.pixels) {
                free(preset);
                break;
            }
            capacity = bytes;
        }
        frame.playingMs += r->elapsedMs;
        frame.preset = preset;
        Status status = engine == MilkDrop ? renderMilkDrop(&frame) :
                        engine == Avs ? renderAvs(&frame) : renderGoom(&frame);
        free(preset);
        uint32_t response[] = {Magic, status, status == Ok ? bytes : 0};
        if (!sendBytes(response, sizeof(response)) ||
            !sendBytes(frame.pixels, response[2]) || status >= NoGL) break;
    }
    if (engine == Goom) macamp_goom_stop();
    if (engine == Avs) closeAvs();
    if (engine == MilkDrop) closeMilkDrop();
    free(frame.pixels);
    return 0;
}
