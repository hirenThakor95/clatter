#include "ClatterMixer.h"

#include <mach/mach_time.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// Fast typing keeps about six sounds going at once, so this leaves plenty of room.
enum { kVoiceCount = 32, kQueueSize = 64 };

// Speech that's interrupted takes this many frames to fade out, about 40 ms.
enum { kHushFrames = 1764 };
static const uint32_t kNever = UINT32_MAX;

typedef struct {
    CLHit hit;
    double position; // in the hit's frames
    uint32_t hushIn; // output frames until something else is said and this has to fade out
    uint32_t hushed; // how many frames of the fade have gone by
    bool active;
} Voice;

typedef struct {
    CLHit hit;
    bool cancels; // not a hit: forget everything that hasn't started, and stop talking
} Entry;

struct CLMixer {
    // Audio thread only.
    Voice voices[kVoiceCount];
    float volume;

    // Shared. The pusher advances `written`, the audio thread advances `read`.
    Entry queue[kQueueSize];
    _Atomic uint32_t written;
    _Atomic uint32_t read;
    _Atomic float targetVolume;
    _Atomic uint64_t quietFrames;
    _Atomic uint32_t startedCount;
};

CLMixer *cl_mixer_create(void) {
    CLMixer *mixer = calloc(1, sizeof(CLMixer));
    if (!mixer) return NULL;
    atomic_init(&mixer->written, 0);
    atomic_init(&mixer->read, 0);
    atomic_init(&mixer->targetVolume, 1);
    atomic_init(&mixer->quietFrames, 0);
    atomic_init(&mixer->startedCount, 0);
    return mixer;
}

void cl_mixer_destroy(CLMixer *mixer) {
    free(mixer);
}

static bool push(CLMixer *mixer, Entry entry) {
    uint32_t written = atomic_load_explicit(&mixer->written, memory_order_relaxed);
    uint32_t read = atomic_load_explicit(&mixer->read, memory_order_acquire);
    if (written - read >= kQueueSize) return false;
    mixer->queue[written % kQueueSize] = entry;
    atomic_store_explicit(&mixer->written, written + 1, memory_order_release);
    return true;
}

bool cl_mixer_push(CLMixer *mixer, CLHit hit) {
    return push(mixer, (Entry){.hit = hit});
}

bool cl_mixer_push_cancel(CLMixer *mixer) {
    return push(mixer, (Entry){.cancels = true});
}

void cl_mixer_set_volume(CLMixer *mixer, float volume) {
    atomic_store_explicit(&mixer->targetVolume, volume, memory_order_relaxed);
}

uint64_t cl_mixer_quiet_frames(CLMixer *mixer) {
    // `quietFrames` last: the audio thread zeroes it before it takes a hit off the queue, so once a
    // hit has left the queue the zero is there to see.
    uint32_t read = atomic_load_explicit(&mixer->read, memory_order_acquire);
    uint32_t written = atomic_load_explicit(&mixer->written, memory_order_acquire);
    uint64_t quiet = atomic_load_explicit(&mixer->quietFrames, memory_order_acquire);
    return written == read ? quiet : 0;
}

uint32_t cl_mixer_started_count(CLMixer *mixer) {
    return atomic_load_explicit(&mixer->startedCount, memory_order_relaxed);
}

/// A free voice, or the one closest to finishing if all are busy.
static Voice *next_voice(CLMixer *mixer) {
    Voice *best = &mixer->voices[0];
    double bestLeft = INFINITY;
    for (int i = 0; i < kVoiceCount; i++) {
        Voice *voice = &mixer->voices[i];
        if (!voice->active) return voice;
        double left = voice->hit.delay + voice->hit.frameCount - voice->position;
        if (left < bestLeft) {
            bestLeft = left;
            best = voice;
        }
    }
    return best;
}

/// Whichever of two pieces of speech starts first makes way for the other.
static void take_turns(CLMixer *mixer, Voice *newest) {
    for (int i = 0; i < kVoiceCount; i++) {
        Voice *other = &mixer->voices[i];
        if (other == newest || !other->active || !other->hit.isSpeech) continue;
        bool isLater = other->hit.delay > newest->hit.delay;
        Voice *first = isLater ? newest : other;
        uint32_t starts = isLater ? other->hit.delay : newest->hit.delay;
        if (starts < first->hushIn) first->hushIn = starts;
    }
}

static void start_queued_hits(CLMixer *mixer) {
    uint32_t read = atomic_load_explicit(&mixer->read, memory_order_relaxed);
    uint32_t written = atomic_load_explicit(&mixer->written, memory_order_acquire);
    if (read == written) return;

    atomic_store_explicit(&mixer->quietFrames, 0, memory_order_release);
    uint64_t now = mach_absolute_time();
    for (; read != written; read++) {
        Entry entry = mixer->queue[read % kQueueSize];
        if (entry.cancels) {
            for (int i = 0; i < kVoiceCount; i++) {
                Voice *voice = &mixer->voices[i];
                if (voice->hit.delay > 0) voice->active = false;
                if (voice->hit.isSpeech) voice->hushIn = 0;
            }
            continue;
        }
        CLHit hit = entry.hit;
        if (hit.frameCount < 4 || (hit.expires != 0 && now > hit.expires)) continue;
        Voice *voice = next_voice(mixer);
        voice->hit = hit;
        voice->position = 1; // frame 0 is the silent lead-in
        voice->hushIn = kNever;
        voice->hushed = 0;
        voice->active = true;
        if (hit.isSpeech) take_turns(mixer, voice);
        atomic_fetch_add_explicit(&mixer->startedCount, 1, memory_order_relaxed);
    }
    atomic_store_explicit(&mixer->read, read, memory_order_release);
}

/// Smooth curve through b and c, `t` of the way from b to c. Straight lines between frames would
/// audibly dull the clicks.
static inline float interpolate(float a, float b, float c, float d, float t) {
    float slopeB = 0.5f * (c - a);
    float slopeC = 0.5f * (d - b);
    float gap = b - c;
    float w = slopeB + gap;
    float cubic = w + gap + slopeC;
    return ((cubic * t - (w + cubic)) * t + slopeB) * t + b;
}

static void mix_voice(Voice *voice, float *out, uint32_t frames) {
    uint32_t start = voice->hit.delay < frames ? voice->hit.delay : frames;
    voice->hit.delay -= start;

    const uint32_t hush = voice->hushIn; // from here on it fades out
    if (hush != kNever) voice->hushIn = hush > frames ? hush - frames : 0;

    const int channels = voice->hit.isMono ? 1 : 2;
    const double end = (double)voice->hit.frameCount - 2;
    for (uint32_t i = start; i < frames; i++) {
        float level = 1;
        if (i >= hush) level = 1 - (float)++voice->hushed / kHushFrames;
        if (voice->position >= end || level <= 0) {
            voice->active = false;
            return;
        }
        uint32_t index = (uint32_t)voice->position;
        float t = (float)(voice->position - index);
        const float *l = voice->hit.frames + (size_t)channels * (index - 1);
        const float *r = l + channels - 1;
        out[2 * i] += level * voice->hit.left * interpolate(l[0], l[channels], l[2 * channels], l[3 * channels], t);
        out[2 * i + 1] += level * voice->hit.right * interpolate(r[0], r[channels], r[2 * channels], r[3 * channels], t);
        voice->position += voice->hit.rate;
    }
}

/// Leaves normal levels alone and rounds off anything that would go past full scale.
static inline float soften(float x) {
    const float knee = 0.75f;
    float size = fabsf(x);
    if (size <= knee) return x;
    float over = size - knee;
    float room = 1 - knee;
    return copysignf(knee + room * over / (over + room), x);
}

static bool is_playing(const CLMixer *mixer) {
    for (int i = 0; i < kVoiceCount; i++) {
        if (mixer->voices[i].active) return true;
    }
    return false;
}

void cl_mixer_render(CLMixer *mixer, float *out, uint32_t frames) {
    memset(out, 0, frames * 2 * sizeof(float));

    // Volume changes glide, but only while there's something to hear. The first sound after a silence
    // has to start at the right volume, or it would be heard at the old one.
    float target = atomic_load_explicit(&mixer->targetVolume, memory_order_relaxed);
    if (!is_playing(mixer)) mixer->volume = target;
    start_queued_hits(mixer);

    bool playing = false;
    for (int i = 0; i < kVoiceCount; i++) {
        Voice *voice = &mixer->voices[i];
        if (!voice->active) continue;
        mix_voice(voice, out, frames);
        playing = true;
    }

    if (!playing) {
        atomic_fetch_add_explicit(&mixer->quietFrames, frames, memory_order_relaxed);
        return;
    }
    for (uint32_t i = 0; i < frames; i++) {
        mixer->volume += (target - mixer->volume) * 0.005f;
        out[2 * i] = soften(out[2 * i] * mixer->volume);
        out[2 * i + 1] = soften(out[2 * i + 1] * mixer->volume);
    }
}

OSStatus cl_mixer_render_callback(void *context,
                                  AudioUnitRenderActionFlags *flags,
                                  const AudioTimeStamp *time,
                                  UInt32 bus,
                                  UInt32 frames,
                                  AudioBufferList *data) {
    (void)flags;
    (void)time;
    (void)bus;
    if (!data || data->mNumberBuffers < 1 || !data->mBuffers[0].mData) return noErr;
    cl_mixer_render(context, data->mBuffers[0].mData, frames);
    return noErr;
}
