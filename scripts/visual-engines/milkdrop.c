// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Jean-Baptiste DEMONTE
#include "renderer.h"
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <projectM-4/projectM.h>
#include <ctype.h>
#include <string.h>

// Optional extension in our build. Other compatible projectM builds use wall time.
extern void projectm_set_playback_time(double seconds) __attribute__((weak_import));
extern void projectm_set_memory_texture(const char *, int, int, const uint8_t *) __attribute__((weak_import));

static bool stageTextures(const uint8_t *p, size_t remaining)
{
    char names[MaxTextures][129];
    unsigned count = 0;
    while (remaining) {
        uint32_t fields[3];
        if (count >= MaxTextures || remaining < sizeof(fields)) return false;
        memcpy(fields, p, sizeof(fields));
        p += sizeof(fields);
        remaining -= sizeof(fields);
        uint32_t length = fields[0], w = fields[1], h = fields[2];
        if (!length || length > 128 || !w || w > 2048 || !h || h > 2048 ||
            length + w * h * 4 > remaining) return false;
        for (unsigned i = 0; i < length; ++i)
            if (!(islower(p[i]) || isdigit(p[i]) || p[i] == '-' || p[i] == '_' || p[i] == ' ')) return false;
        memcpy(names[count], p, length);
        names[count][length] = 0;
        for (unsigned i = 0; i < count; ++i)
            if (!strcmp(names[i], names[count])) return false;
        if (projectm_set_memory_texture) projectm_set_memory_texture(names[count], w, h, p + length);
        ++count;
        p += length + w * h * 4;
        remaining -= length + w * h * 4;
    }
    return true;
}

static CGLContextObj context;
static GLuint framebuffer, color;
static projectm_handle project;
static bool loaded, rejected;

static void failed(const char *file, const char *reason, void *user)
{
    (void)file;
    (void)reason;
    (void)user;
    rejected = true;
}

// projectM's parser will accept almost any text containing a space. Require
// the section and at least one assignment. Version lines may precede it.
static bool validMilk(const char *text, size_t count)
{
    if (memchr(text, 0, count)) return false;
    if (count >= 3 && !memcmp(text, "\xef\xbb\xbf", 3)) text += 3;
    bool section = false;
    while (*text) {
        const char *end = text + strcspn(text, "\r\n");
        while (text < end && isspace((unsigned char)*text)) ++text;
        if (!strncasecmp(text, "[preset00]", 10)) {
            section = true;
        } else if (section && isalpha((unsigned char)*text)) {
            const char *p = text;
            while (isalnum((unsigned char)*p) || *p == '_') ++p;
            while (p < end && isspace((unsigned char)*p)) ++p;
            if (*p == '=') {
                ++p;
                while (p < end && isspace((unsigned char)*p)) ++p;
                if (p < end) return true;
            }
        }
        text = *end ? end + 1 : end;
    }
    return false;
}

static bool openGL(void)
{
    CGLPixelFormatAttribute attributes[] = {
        kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core,
        kCGLPFAAccelerated, kCGLPFAAllowOfflineRenderers, 0
    };
    CGLPixelFormatObj format;
    GLint count;
    if (CGLChoosePixelFormat(attributes, &format, &count) != kCGLNoError || !format) return false;
    CGLError error = CGLCreateContext(format, NULL, &context);
    CGLReleasePixelFormat(format);
    if (error != kCGLNoError || CGLSetCurrentContext(context) != kCGLNoError) return false;
    glGenFramebuffers(1, &framebuffer);
    glGenRenderbuffers(1, &color);
    return framebuffer && color;
}

void closeMilkDrop(void)
{
    if (project) projectm_destroy(project);
    if (color) glDeleteRenderbuffers(1, &color);
    if (framebuffer) glDeleteFramebuffers(1, &framebuffer);
    if (context) {
        CGLSetCurrentContext(NULL);
        CGLReleaseContext(context);
    }
}

static bool setSize(uint32_t w, uint32_t h)
{
    static uint32_t width, height;
    if (width == w && height == h) return true;
    glBindRenderbuffer(GL_RENDERBUFFER, color);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, w, h);
    glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, color);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE ||
        glGetError() != GL_NO_ERROR) return false;
    width = w;
    height = h;
    projectm_set_window_size(project, w, h);
    return true;
}

Status renderMilkDrop(const Frame *frame)
{
    Request r = frame->request;
    const char *preset = (const char *)frame->preset;
    if (preset ? !validMilk(preset, r.presetBytes) : !loaded) return Rejected;
    if (projectm_set_playback_time) projectm_set_playback_time(frame->playingMs / 1000.0);
    if (!project) {
        if (!openGL()) return NoGL;
        project = projectm_create();
        if (!project) return NoGL;
        projectm_set_preset_locked(project, true);
        projectm_set_soft_cut_duration(project, 2.0);
        projectm_set_fps(project, 60);
        projectm_set_preset_switch_failed_event_callback(project, failed, NULL);
        // The default texture search path list is empty.
    }
    bool sharp = r.width > 1280 || r.height > 720;
    if (!setSize(r.width, r.height)) return sharp ? Pressure : (loaded ? Fatal : NoGL);
    if (preset) {
        rejected = false;
        if (stageTextures(frame->textures, r.options))
            projectm_load_preset_data(project, preset, loaded && r.elapsedMs != 0);
        else rejected = true;
        if (projectm_set_memory_texture) projectm_set_memory_texture(NULL, 0, 0, NULL);
        if (rejected) return Rejected;
        loaded = true;
    }
    unsigned n = projectm_pcm_get_max_samples();
    if (n > Frames) n = Frames;
    projectm_pcm_add_float(project, frame->pcm + 2 * (Frames - n), n, PROJECTM_STEREO);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
    projectm_opengl_render_frame(project);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, framebuffer);
    glReadBuffer(GL_COLOR_ATTACHMENT0);
    glReadPixels(0, 0, r.width, r.height, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, frame->pixels);
    GLenum error = glGetError();
    if (error == GL_OUT_OF_MEMORY && sharp) return Pressure;
    if (error != GL_NO_ERROR) return Fatal;

    // GL scanlines start at the bottom. The other engines and Core Graphics
    // consume top-down little-endian BGRX.
    uint32_t line[MaxWidth];
    size_t bytes = r.width * sizeof(uint32_t);
    for (uint32_t y = 0; y < r.height / 2; ++y) {
        uint32_t *top = frame->pixels + y * r.width;
        uint32_t *bottom = frame->pixels + (r.height - 1 - y) * r.width;
        memcpy(line, top, bytes);
        memcpy(top, bottom, bytes);
        memcpy(bottom, line, bytes);
    }
    return Ok;
}
