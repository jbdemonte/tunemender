// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jean-Baptiste DEMONTE
#pragma once

#include <stdbool.h>
#include <stdint.h>

// TMV1, little endian. Followed by 2,048 stereo float pairs at 44.1 kHz
// and, on a preset change, the raw bytes of the new preset.
enum { Magic = 0x31564D54, Frames = 2048, MaxPreset = 2 * 1024 * 1024 };
enum Engine { MilkDrop = 1, Goom = 2, Avs = 3 };
typedef struct {
    uint32_t magic, engine, width, height, presetBytes, trigger, elapsedMs, reserved;
} Request;

// Response header: magic, status, pixel bytes, then top-down BGRX.
typedef enum { Ok, Rejected, NoGL, Fatal } Status;
typedef struct {
    Request request;
    float pcm[2 * Frames];
    const uint8_t *preset;
    uint32_t *pixels;
    int64_t playingMs;
} Frame;

Status renderMilkDrop(const Frame *frame);
void closeMilkDrop(void);
Status renderAvs(const Frame *frame);
void closeAvs(void);
