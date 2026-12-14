// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jean-Baptiste DEMONTE
// Audio analysis and dissolve adapted from MacAmp's AVSView.swift (MIT).
#include "renderer.h"
#include <Accelerate/Accelerate.h>
#include <avs.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { FFTSize = 1024, Half = FFTSize / 2, Length = 576, FadeMs = 2000 };
static FFTSetup fft;
static float window[FFTSize];
static uint8_t sound[2][2][Length];
static int peak, secondary, previous;

// AVS 2.81d standard beat detection. MacAmp's beat counter always increments
// before the test, so the first frame over the threshold can trigger a beat.
static bool analyze(const float *pcm)
{
    int level = 0;
    for (int c = 0; c < 2; ++c) {
        int sum = 0;
        for (int i = 0; i < Length; ++i) {
            int sample = (int)(pcm[(Frames - Length + i) * 2 + c] * 127);
            sound[1][c][i] = (uint8_t)sample;
            sum += abs(sample);
        }
        if (sum > level) level = sum;

        float real[Half], imag[Half], power[Half];
        DSPSplitComplex split = {real, imag};
        const float *channel = pcm + (Frames - FFTSize) * 2 + c;
        for (int i = 0; i < Half; ++i) {
            real[i] = channel[4 * i] * window[2 * i];
            imag[i] = channel[4 * i + 2] * window[2 * i + 1];
        }
        vDSP_fft_zrip(fft, &split, 1, 10, FFT_FORWARD);
        vDSP_zvmags(&split, 1, power, 1, Half);
        const float scale = 6.0f / (FFTSize * FFTSize) / 4; // Hann and doubled zrip amplitudes
        for (int i = 0; i < Length; ++i) {
            float value = sqrtf(power[i * Half / Length] * scale);
            float db = 20 * log10f(fmaxf(value, 1e-6f));
            sound[0][c][i] = (uint8_t)fminf(255, fmaxf(0, (db + 60) / 60 * 255));
        }
    }
    peak = (peak * 125 + secondary * 3) / 128;
    if (level >= peak * 34 / 32 && level > Length * 16) {
        peak = (level + previous) / 2;
        previous = level;
        return true;
    }
    secondary = level > secondary ? level : secondary * 14 / 16;
    return false;
}

// libavs treats a truncated effect list as a successful partial load.
// Check the boundaries, including nested lists, before handing it the bytes.
static bool validList(const uint8_t *data, size_t size, int depth)
{
    if (!size || depth > 32) return false;
    size_t pos = 1; // clear flag (root) or mode byte (nested list)
    if (depth && (data[0] & 0x80)) {
        if (size < 5 || data[4] > 36 || data[4] % 4) return false;
        // See E_EffectList::load_legacy. The extension includes a trailing
        // DWORD counted in its length but omitted from the serialized fields.
        unsigned extra = data[4];
        pos = 5 + (extra > 24 ? extra - 4 : extra);
        if (pos > size) return false;
    }
    if (!depth && pos == size) return false;
    while (pos < size) {
        if (size - pos < 8) return false;
        int32_t effect;
        memcpy(&effect, data + pos, 4);
        pos += 4;
        if (effect >= 0x4000) {
            if (size - pos < 36) return false;
            pos += 32; // embedded APE name
        }
        uint32_t length;
        memcpy(&length, data + pos, 4);
        pos += 4;
        if (length > size - pos) return false;
        if (effect == -2 && !validList(data + pos, length, depth + 1)) return false;
        pos += length;
    }
    return true;
}

typedef struct {
    AVS_Handle handle;
    uint32_t *pixels;
    uint32_t width, height;
    bool clear;
} Preset;
static Preset current, outgoing;
static int64_t fadeStart;

static void release(Preset *preset)
{
    if (preset->handle) avs_free(preset->handle);
    free(preset->pixels);
    *preset = (Preset){0};
}

void closeAvs(void)
{
    release(&outgoing);
    release(&current);
    if (fft) vDSP_destroy_fftsetup(fft);
}

static Status load(const Frame *frame)
{
    static const char magic[] = "Nullsoft AVS Preset 0.";
    const uint8_t *p = frame->preset;
    size_t n = frame->request.presetBytes;
    if (n <= 24 || memcmp(p, magic, sizeof(magic) - 1) ||
        (p[22] != '1' && p[22] != '2') || p[23] != 0x1a ||
        !validList(p + 24, n - 24, 0)) return Rejected;

    release(&outgoing); // Never have three live libavs instances.
    AVS_Handle next = avs_init(".", AVS_AUDIO_EXTERNAL, AVS_BEAT_EXTERNAL);
    if (!next) return Fatal;
    if (!avs_preset_set_legacy(next, p, n)) {
        avs_free(next);
        return Rejected;
    }
    if (!frame->request.elapsedMs) release(&current); // explicit still while paused
    outgoing = current;
    current = (Preset){.handle = next, .clear = p[24] != 0};
    fadeStart = frame->playingMs;
    return Ok;
}

static bool draw(Preset *preset, const Frame *frame, bool beat)
{
    Request r = frame->request;
    if (r.width != preset->width || r.height != preset->height) {
        free(preset->pixels);
        preset->pixels = calloc(r.width * r.height, sizeof(uint32_t));
        if (!preset->pixels) return false;
        preset->width = r.width;
        preset->height = r.height;
    } else if (preset->clear) {
        // libavs swaps the root's children on load but leaves the clear flag
        // on the secondary root. Honor that flag without losing other feedback.
        memset(preset->pixels, 0, r.width * r.height * sizeof(uint32_t));
    }
    return avs_audio_set_legacy(preset->handle, (const char *)sound) &&
           avs_render_frame(preset->handle, preset->pixels, r.width, r.height,
                            frame->playingMs, beat, AVS_PIXEL_RGB0_8);
}

Status renderAvs(const Frame *frame)
{
    if (frame->preset) {
        Status status = load(frame);
        if (status != Ok) return status;
    }
    if (!current.handle) return Rejected;
    if (!fft) {
        fft = vDSP_create_fftsetup(10, kFFTRadix2);
        if (!fft) return Fatal;
        vDSP_hann_window(window, FFTSize, vDSP_HANN_NORM);
    }
    bool beat = analyze(frame->pcm);
    if (!draw(&current, frame, beat)) return Fatal;
    int64_t elapsed = frame->playingMs - fadeStart;
    if (outgoing.handle && elapsed >= FadeMs) release(&outgoing);
    size_t count = frame->request.width * frame->request.height;
    if (!outgoing.handle) {
        memcpy(frame->pixels, current.pixels, count * sizeof(uint32_t));
        return Ok;
    }
    if (!draw(&outgoing, frame, beat)) return Fatal;
    // Neither feedback buffer may be overwritten by the displayed blend.
    uint32_t mix = (uint32_t)(elapsed * 256 / FadeMs);
    for (size_t i = 0; i < count; ++i) {
        uint32_t a = outgoing.pixels[i], b = current.pixels[i];
        uint32_t rb = (a & 0xff00ff) * (256 - mix) + (b & 0xff00ff) * mix;
        uint32_t g = (a & 0x00ff00) * (256 - mix) + (b & 0x00ff00) * mix;
        frame->pixels[i] = ((rb >> 8) & 0xff00ff) | ((g >> 8) & 0x00ff00);
    }
    return Ok;
}
