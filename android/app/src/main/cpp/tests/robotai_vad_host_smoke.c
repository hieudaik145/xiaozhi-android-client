#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "webrtc/common_audio/vad/include/webrtc_vad.h"

void* robotai_vad_create(void);
void robotai_vad_free(void* handle);
int16_t* robotai_vad_frame(void* handle);
int robotai_vad_reset(void* handle);
int robotai_vad_process(void* handle, const int16_t* pcm, int samples);

enum { kSamples = 320, kRate = 16000, kFrames = 75 };
enum { kSettle = 20, kWindow = 9, kMinAcRms = 24 };

#define CHECK(condition)                                            \
  do {                                                              \
    if (!(condition)) {                                             \
      fprintf(stderr, "line %d: %s\n", __LINE__, #condition);       \
      exit(EXIT_FAILURE);                                           \
    }                                                               \
  } while (0)

static int has_signal(const int16_t* pcm) {
  int64_t sum = 0;
  int64_t squared = 0;
  for (int i = 0; i < kSamples; ++i) {
    int64_t sample = pcm[i];
    sum += sample;
    squared += sample * sample;
  }
  return squared * kSamples - sum * sum >=
         kSamples * kSamples * kMinAcRms * kMinAcRms;
}

static void replay(void* wrapper, int start, int burst, int room,
                   int expected_b26, int* results, const int* fresh) {
  VadInst* reference = WebRtcVad_Create();
  CHECK(reference != NULL);
  CHECK(WebRtcVad_Init(reference) == 0);
  CHECK(WebRtcVad_set_mode(reference, 2) == 0);
  int seen[3] = {0};
  int window[kWindow] = {0};
  int legacy_wake = -1;
  int guarded_wake = -1;
  uint32_t seed = 75;
  for (int i = 0; i < kFrames; ++i) {
    int16_t pcm[kSamples];
    const int amp = i >= start && i < start + burst ? 10000 : room;
    for (int j = 0; j < kSamples; ++j) {
      seed = 1664525u * seed + 1013904223u;
      pcm[j] = (int)(((seed >> 16) * (2u * amp + 1u)) >> 16) - amp;
    }
    if (i < kSettle) continue;

    const int actual = robotai_vad_process(wrapper, pcm, kSamples);
    const int public_vote = WebRtcVad_Process(reference, kRate, pcm, kSamples);
    CHECK(actual >= 0 && actual <= 2);
    CHECK(public_vote == (actual > 0));
    if (fresh) CHECK(actual == fresh[i]);
    results[i] = actual;
    ++seen[actual];

    // Current Dart behavior is covered separately by the Flutter loopback
    // test. This small replay shows why collapsing hangover matters.
    const int vote = has_signal(pcm) ? actual : 0;
    window[i % kWindow] = vote;
    int active = 0;
    int direct = 0;
    for (int j = 0; j < kWindow; ++j) {
      active += window[j] != 0;
      direct += window[j] == 1;
    }
    if (vote && active >= 6) {
      if (legacy_wake < 0) legacy_wake = i;
      if (direct >= 4 && guarded_wake < 0) guarded_wake = i;
    }
  }
  CHECK(seen[0] && seen[1] && seen[2]);
  CHECK(legacy_wake == expected_b26);
  CHECK(guarded_wake == -1);
  WebRtcVad_Free(reference);
}

int main(void) {
  void* wrapper = robotai_vad_create();
  CHECK(wrapper != NULL);
  int fresh[kFrames];
  int reset[kFrames];

  replay(wrapper, 23, 1, 80, 25, fresh, NULL); // 20 ms just after startup.
  int16_t* scratch = robotai_vad_frame(wrapper);
  CHECK(scratch != NULL);
  scratch[0] = 123;
  CHECK(robotai_vad_reset(wrapper) == 0);
  CHECK(robotai_vad_frame(wrapper)[0] == 0);
  replay(wrapper, 23, 1, 80, 25, reset, fresh);

  CHECK(robotai_vad_reset(wrapper) == 0);
  replay(wrapper, 45, 2, 80, 50, fresh, NULL); // 40 ms later in standby.
  CHECK(robotai_vad_reset(wrapper) == 0);
  replay(wrapper, 45, 2, 16, -1, fresh, NULL); // Tail below signal floor.
  robotai_vad_free(wrapper);
  puts("VAD smoke passed: public parity, reset parity, and transient guard.");
  return EXIT_SUCCESS;
}
