#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "webrtc/common_audio/vad/include/webrtc_vad.h"
#include "webrtc/common_audio/vad/vad_core.h"

#define ROBOTAI_API __attribute__((visibility("default")))
enum { kSamples = 320, kDetectionMode = 2 };

typedef struct {
  VadInst* impl;
  int16_t frame[kSamples];
} RobotAiVad;

ROBOTAI_API void robotai_vad_free(void* handle) {
  RobotAiVad* vad = handle;
  if (vad == NULL) return;
  WebRtcVad_Free(vad->impl);
  free(vad);
}

ROBOTAI_API int robotai_vad_reset(void* handle) {
  RobotAiVad* vad = handle;
  if (vad == NULL) return -1;
  memset(vad->frame, 0, sizeof(vad->frame));
  if (WebRtcVad_Init(vad->impl) != 0) return -1;
  return WebRtcVad_set_mode(vad->impl, kDetectionMode);
}

ROBOTAI_API void* robotai_vad_create(void) {
  RobotAiVad* vad = calloc(1, sizeof(*vad));
  if (vad == NULL) return NULL;
  vad->impl = WebRtcVad_Create();
  if (vad->impl == NULL || robotai_vad_reset(vad) != 0) {
    robotai_vad_free(vad);
    return NULL;
  }
  return vad;
}

ROBOTAI_API int16_t* robotai_vad_frame(void* handle) {
  RobotAiVad* vad = handle;
  return vad == NULL ? NULL : vad->frame;
}

ROBOTAI_API int robotai_vad_process(void* handle, const int16_t* pcm,
                                   int samples) {
  RobotAiVad* vad = handle;
  if (vad == NULL || pcm == NULL || samples != kSamples) return -1;
  // The public WebRTC API collapses direct speech and hangover to 1.
  // This pinned core processes the same validated 16 kHz / 20 ms frame
  // exactly once. Keep direct speech distinct without changing vendored code.
  const int result =
      WebRtcVad_CalcVad16khz((VadInstT*)vad->impl, pcm, kSamples);
  return result > 1 ? 2 : result; // 0 quiet, 1 direct speech, 2 hangover.
}
