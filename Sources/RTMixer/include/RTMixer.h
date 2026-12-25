#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdint.h>
typedef struct RTMixer RTMixer;
RTMixer *RTMixerCreate(AudioDeviceID device, float gain, OSStatus *status);
OSStatus RTMixerStart(RTMixer *mixer);
void RTMixerDestroy(RTMixer *mixer);
void RTMixerSetGain(RTMixer *mixer, float gain);
float RTMixerTakePeak(RTMixer *mixer);
uint32_t RTMixerCallbacks(RTMixer *mixer);
