// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jean-Baptiste DEMONTE
#pragma once

#include <stdbool.h>
#include <stdint.h>

// TMV2 little endian. Header, 2,048 stereo float pairs at 44.1 kHz, preset,
// then MilkDrop textures. Each record contains three uint32 values (name
// bytes, width, height), an ASCII key and width*height*4 RGBA bytes.
enum { Magic = 0x32564D54, Frames = 2048, MaxPreset = 2 * 1024 * 1024,
       MaxTextures = 8, MaxTextureBytes = 16 * 1024 * 1024, MaxWidth = 2560 };
enum Engine { MilkDrop = 1, Goom = 2, Avs = 3 };
typedef struct {
    uint32_t magic, engine, width, height, presetBytes, trigger, elapsedMs;
    uint32_t options; // GOOM CinemaScope flag or MilkDrop total texture bytes
} Request;

// Response header: magic, status, pixel bytes, then top-down BGRX.
typedef enum { Ok, Rejected, NoGL, Fatal, Pressure } Status;
typedef struct {
    Request request;
    float pcm[2 * Frames];
    const uint8_t *preset;
    const uint8_t *textures;
    uint32_t *pixels;
    int64_t playingMs;
} Frame;

Status renderMilkDrop(const Frame *frame);
void closeMilkDrop(void);
Status renderAvs(const Frame *frame);
void closeAvs(void);
