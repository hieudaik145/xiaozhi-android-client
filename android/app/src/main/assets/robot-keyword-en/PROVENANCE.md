# RobotAI English keyword detector (experimental)

This directory contains **the English 3.3M keyword-spotting model**, not a
speech-to-text model or an external API credential. The app does not download
models or keywords at runtime. Only `HEY_ROBOT` is an accepted wake event;
competing labels remain local and cannot start a session.

Model: [GigaSpeech Zipformer 3.3M (2024-01-01), pkufool](https://www.modelscope.cn/models/pkufool/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/summary).
The verbatim distributed MODEL-CARD.md labels it Apache License 2.0, also
[confirmed by upstream](https://github.com/k2-fsa/sherpa-onnx/issues/3802)
in issue #3802. It identifies GigaSpeech XL as training data; attribution is not
a claim that the training corpus itself has the model's license.

The three INT8 files and tokens are verbatim from the [official release archive](https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2).
Archive SHA-256: `f170013b4716e41b62b9bfd809687c207cef798ef9bc6534d524e17af9b6561a`.

| Asset | SHA-256 |
| --- | --- |
| encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx | 1e721676515bcd42a186979733981213c66c80db680e1cc582dfedf3be76e678 |
| decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx | e40ff43297abe815e8898494c17e71bba2152d9d40fa3eb803f75d0f7533329a |
| joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx | eae9da0c7e1e6c6a3f4cc42d167899c388f6c6701b94cb96320e4f55df79624c |
| tokens.txt | fd2ded4050a55d2b1578870ba8697d02371980217806b7558bd0a5cc60f3ba53 |
| keywords.txt (RobotAI custom graph) | ee9444320c40b6fbf23e8e134af92ab94a195f3945681d334d4d7aea77347fdc |

The keyword graph contains the `HEY ROBOT` token sequence and competing
`HEY ROBERT`, `HEY RABBIT`, `HEY ROWBOAT`, and `HELLO ROBOT` sequences.
Extra rows cover likely BPE tokenizations of “rowboat”. Only the exact accepted
label counts. A wake word is not authentication: replay or similar speech may
still activate a lock-screen experiment.

Host proof: Sherpa-ONNX Windows Python native 2.0.2, exact INT8 model and
keyword graph, 16 kHz mono PCM in 20 ms frames, two stock English SAPI synthetic
voices, default rates plus held-out rates -2/+2. 12/12 positive recordings and
0/49 false accepts (including competing phrases, ordinary speech, clean
silence, generated noise, and synthetic speech/noise mix). No microphone,
external speech recognition, or actual television audio was involved. This is
not Android runtime or user/accent/room coverage. The API does not return a
per-result calibrated confidence; score thresholds are decoder settings.

Engine source: [sherpa-onnx v2.0.2, exact commit](https://github.com/k2-fsa/sherpa-onnx/tree/5d2bd37de78b223a2e8e00e25483d12c5b164299).
`android/prepare_lock_wake_kws.py` pins the official four English APK assets and
matching official AAR input. It takes only the JVM API and minimal metadata from
the AAR; the only native libraries come from the [KWS-only Android pipeline](https://github.com/k2-fsa/sherpa-onnx/blob/5d2bd37de78b223a2e8e00e25483d12c5b164299/scripts/apk/build-apk-kws.sh)
with TTS disabled. No native libraries are taken from the all-feature AAR.
Input SHA-256 values and four validated ABI names are in the prep script;
the resulting build-local composite is
`733a861f807b9ba02e1debfbd37e986fb2baa77c2d11b3d2daac635852e406e5`.
No AAR, upstream APK, compiled RobotAI APK, or test recordings are committed.

The selected ONNX Runtime libraries match the binaries in the
[official pinned ORT 1.28.2 Android archive](https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-android-1.28.2.zip)
with archive SHA-256 `01518867f78241138b6aa25925802e843a4fa9085af8d303d49e35bbb52aff4d`.
Source-pinned engine and dependency notices are under `runtime-notices/`.
The four KWS ABIs are 16 KiB ELF aligned; this is not a claim about the
full RobotAI APK. This branch intentionally supports debug builds only;
do not distribute this experiment as a release without final binary,
notice, and device validation.
