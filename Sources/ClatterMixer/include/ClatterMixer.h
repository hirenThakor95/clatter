#ifndef CLATTER_MIXER_H
#define CLATTER_MIXER_H

#include <AudioToolbox/AudioToolbox.h>
#include <stdbool.h>
#include <stdint.h>

/// Mixes short key sounds into one stereo stream.
///
/// One thread at a time pushes hits and the audio thread renders them. Rendering never locks,
/// allocates or waits, so nothing else the app is doing can hold up a key sound.
typedef struct CLMixer CLMixer;

/// One sound to play.
typedef struct {
    /// Interleaved stereo, or a single channel. The first frame and the last two must be silent (the
    /// resampler reads around the current frame), and the memory must stay valid while the mixer is
    /// in use.
    const float *_Nonnull frames;
    uint32_t frameCount;
    /// Output frames to wait before the sound starts.
    uint32_t delay;
    /// Host time after which the hit is dropped instead of being played late. 0 means never.
    uint64_t expires;
    float left;
    float right;
    /// Playback speed. 1 is as rendered, 1.05 is 5% faster and higher.
    float rate;
    bool isMono;
    /// A mouth says one thing at a time: speech that starts fades out the speech before it.
    bool isSpeech;
} CLHit;

CLMixer *_Nullable cl_mixer_create(void);

/// The mixer must no longer be rendering.
void cl_mixer_destroy(CLMixer *_Nonnull mixer);

/// Queues a hit. Returns false if the queue is full, in which case the hit is not played.
/// Callers on different threads must take turns.
bool cl_mixer_push(CLMixer *_Nonnull mixer, CLHit hit);

/// Queues a request to forget sounds that are still waiting out their delay, and to fade out speech.
/// Key sounds already heard ring out as normal, and hits pushed after this are not affected. Same rules
/// as `cl_mixer_push`.
bool cl_mixer_push_cancel(CLMixer *_Nonnull mixer);

/// 0 to 1. The change glides over a few milliseconds so it doesn't click. Any thread.
void cl_mixer_set_volume(CLMixer *_Nonnull mixer, float volume);

/// Output frames rendered since the last sound ended, or 0 if one is playing or queued.
uint64_t cl_mixer_quiet_frames(CLMixer *_Nonnull mixer);

/// How many hits have been started since the mixer was made. For measuring.
uint32_t cl_mixer_started_count(CLMixer *_Nonnull mixer);

/// Overwrites `out` with the next `frames` frames of interleaved stereo. Audio thread only.
void cl_mixer_render(CLMixer *_Nonnull mixer, float *_Nonnull out, uint32_t frames);

/// `cl_mixer_render` as an AURenderCallback. `context` is the mixer, and the audio unit's input
/// format must be interleaved stereo Float32.
OSStatus cl_mixer_render_callback(void *_Nonnull context,
                                  AudioUnitRenderActionFlags *_Nonnull flags,
                                  const AudioTimeStamp *_Nonnull time,
                                  UInt32 bus,
                                  UInt32 frames,
                                  AudioBufferList *_Nullable data);

#endif
