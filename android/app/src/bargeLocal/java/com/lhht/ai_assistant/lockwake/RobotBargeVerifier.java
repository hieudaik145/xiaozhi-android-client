package com.lhht.ai_assistant.lockwake;

import android.content.res.AssetManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import com.k2fsa.sherpa.onnx.FeatureConfig;
import com.k2fsa.sherpa.onnx.OfflineModelConfig;
import com.k2fsa.sherpa.onnx.OfflineRecognizer;
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig;
import com.k2fsa.sherpa.onnx.OfflineStream;
import com.k2fsa.sherpa.onnx.OfflineTransducerModelConfig;
import io.flutter.plugin.common.MethodChannel;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

// Private offline inference; never opens a recorder or calls a recognition service.
// All public entrypoints run on the platform thread. One job, no audio backlog.
public final class RobotBargeVerifier {
    private final AssetManager assets;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private boolean busy, ready, closed;
    private OfflineRecognizer model; // worker-thread only
    private static final String ROOT = "robot-barge-asr/";


    public RobotBargeVerifier(AssetManager assets) { this.assets = assets; }

    public void prepare(MethodChannel.Result result) {
        if (closed || busy) { result.success(false); return; }
        if (ready) { result.success(true); return; }
        busy = true;
        worker.execute(() -> {
            long now = SystemClock.elapsedRealtime();
            boolean ok = false;
            try {
                OfflineTransducerModelConfig transducer = new OfflineTransducerModelConfig();
                transducer.setEncoder(ROOT + "encoder.int8.onnx");
                transducer.setDecoder(ROOT + "decoder.int8.onnx");
                transducer.setJoiner(ROOT + "joiner.int8.onnx");
                OfflineModelConfig models = new OfflineModelConfig();
                models.setTransducer(transducer);
                models.setTokens(ROOT + "tokens.txt");
                models.setModelType("");
                models.setNumThreads(2);
                models.setProvider("cpu");
                models.setDebug(false);
                FeatureConfig feat = new FeatureConfig();
                feat.setSampleRate(16000);
                feat.setFeatureDim(80);
                feat.setDither(0);
                OfflineRecognizerConfig cfg = new OfflineRecognizerConfig();
                cfg.setFeatConfig(feat);
                cfg.setModelConfig(models);
                cfg.setDecodingMethod("greedy_search");
                model = new OfflineRecognizer(assets, cfg);
                // Decode an internal silent vector to verify native model compatibility
                // before accepting any microphone candidate.
                ok = !decode(new byte[25600]);
            } catch (Throwable ignored) { ok = false; }
            if (!ok && model != null) {
                try { model.release(); } catch (Throwable ignored) {}
                model = null;
            }
            final boolean success = ok;
            trace(success ? "asr_ready" : "asr_unavailable", now);
            main.post(() -> {
                busy = false;
                ready = success && !closed;
                result.success(ready);
            });
        });
    }

    public void verify(Object argument, MethodChannel.Result result) {
        if (!(argument instanceof byte[])) { result.success(false); return; }
        byte[] pcm = (byte[]) argument;
        if (closed || busy || !ready) {
            Arrays.fill(pcm, (byte) 0);
            result.success(false);
            return;
        }
        if (pcm.length < 25600 || pcm.length > 44800 || pcm.length % 640 != 0) {
            Arrays.fill(pcm, (byte) 0);
            result.success(false);
            return;
        }
        busy = true;
        worker.execute(() -> {
            long now = SystemClock.elapsedRealtime();
            boolean ok = false;
            try { ok = decode(pcm); }
            catch (Throwable ignored) { }
            finally { Arrays.fill(pcm, (byte) 0); }
            trace(ok ? "lexical_accept" : "lexical_reject", now);
            final boolean confirmed = ok;
            main.post(() -> {
                busy = false;
                result.success(!closed && confirmed);
            });
        });
    }

    private boolean decode(byte[] pcm) {
        // Padding only helps the nonstreaming model see the short endpoint.
        float[] samples = new float[1600 + pcm.length / 2 + 3200];
        for (int i = 0; i < pcm.length / 2; i++) {
            short v = (short)((pcm[i * 2] & 255) | (pcm[i * 2 + 1] << 8));
            samples[1600 + i] = v / 32768f;
        }
        OfflineStream stream = model.createStream();
        try {
            stream.acceptWaveform(samples, 16000);
            model.decode(stream);
            return RobotBargeLexical.lexicalDecision(model.getResult(stream).getText());
        } finally {
            Arrays.fill(samples, 0f);
            stream.release();
        }
    }



    private static void trace(String event, long start) {
        Log.d("RobotAIWake", "wake_diag scope=barge_asr event=" + event +
            " elapsed_ms=" + (SystemClock.elapsedRealtime() - start));
    }

    public void close() {
        if (closed) return;
        closed = true;
        ready = false;
        worker.execute(() -> {
            try { if (model != null) model.release(); } catch (Throwable ignored) {}
            model = null;
        });
        worker.shutdown();
    }
}
