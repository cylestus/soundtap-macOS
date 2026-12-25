#include "RTMixer.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
struct RTMixer { AudioDeviceID device; AudioDeviceIOProcID proc; _Atomic(uint32_t) gain, peak, callbacks; int started; };
static uint32_t bits(float f) { uint32_t u; memcpy(&u, &f, sizeof u); return u; }
static float value(uint32_t u) { float f; memcpy(&f, &u, sizeof f); return f; }
static OSStatus render(AudioObjectID dev, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it, AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    (void)dev; (void)now; (void)it; (void)ot;
    RTMixer *m = ctx; float gain = value(atomic_load_explicit(&m->gain, memory_order_relaxed)), peak = 0;
    atomic_fetch_add_explicit(&m->callbacks, 1, memory_order_relaxed);
    if (!out) return noErr;
    unsigned outChannel = 0;
    for (UInt32 b = 0; b < out->mNumberBuffers; ++b) {
        AudioBuffer *dst = &out->mBuffers[b]; if (!dst->mData || !dst->mNumberChannels) continue;
        memset(dst->mData, 0, dst->mDataByteSize);
        unsigned frames = dst->mDataByteSize / (sizeof(float) * dst->mNumberChannels);
        for (unsigned c = 0; c < dst->mNumberChannels; ++c, ++outChannel) {
            if (!in || outChannel >= 2) continue;
            unsigned base = 0;
            for (UInt32 s = 0; s < in->mNumberBuffers; ++s) {
                const AudioBuffer *src = &in->mBuffers[s]; unsigned channels = src->mNumberChannels;
                if (outChannel >= base && outChannel < base + channels && src->mData && channels) {
                    unsigned n = src->mDataByteSize / (sizeof(float) * channels); if (n > frames) n = frames;
                    const float *x = src->mData; float *y = dst->mData; unsigned sc = outChannel - base;
                    for (unsigned f = 0; f < n; ++f) { float v = x[f * channels + sc]; if (!isfinite(v)) v = 0; float a = fabsf(v); if (a > peak) peak = a; y[f * dst->mNumberChannels + c] = fmaxf(-1, fminf(1, v * gain)); }
                    break;
                }
                base += channels;
            }
        }
    }
    uint32_t old = atomic_load_explicit(&m->peak, memory_order_relaxed), p = bits(peak);
    while (value(old) < peak && !atomic_compare_exchange_weak_explicit(&m->peak, &old, p, memory_order_relaxed, memory_order_relaxed)) {}
    return noErr;
}
RTMixer *RTMixerCreate(AudioDeviceID d, float gain, OSStatus *status) {
    RTMixer *m = calloc(1, sizeof *m); if (!m) { *status = -1; return NULL; }
    m->device = d; atomic_init(&m->gain, bits(gain)); atomic_init(&m->peak, bits(0)); atomic_init(&m->callbacks, 0);
    if (!atomic_is_lock_free(&m->gain) || !atomic_is_lock_free(&m->peak)) { free(m); *status = -1; return NULL; }
    *status = AudioDeviceCreateIOProcID(d, render, m, &m->proc); if (*status != noErr) { free(m); return NULL; } return m;
}
OSStatus RTMixerStart(RTMixer *m) { OSStatus s = AudioDeviceStart(m->device, m->proc); if (s == noErr) m->started = 1; return s; }
void RTMixerDestroy(RTMixer *m) { if (!m) return; if (m->started) AudioDeviceStop(m->device, m->proc); AudioDeviceDestroyIOProcID(m->device, m->proc); free(m); }
void RTMixerSetGain(RTMixer *m, float gain) { atomic_store_explicit(&m->gain, bits(gain), memory_order_relaxed); }
float RTMixerTakePeak(RTMixer *m) { return value(atomic_exchange_explicit(&m->peak, bits(0), memory_order_relaxed)); }
uint32_t RTMixerCallbacks(RTMixer *m) { return atomic_load_explicit(&m->callbacks, memory_order_relaxed); }
