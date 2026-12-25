package com.lhht.ai_assistant.lockwake;

import android.content.res.AssetManager;
import io.flutter.plugin.common.MethodChannel;
import java.util.Arrays;

/** Default public/profile implementation: fail closed, never load ASR. */
public final class RobotBargeVerifier {
    public RobotBargeVerifier(AssetManager assets) {}
    public void prepare(MethodChannel.Result result) { result.success(false); }
    public void verify(Object argument, MethodChannel.Result result) {
        if (argument instanceof byte[]) Arrays.fill((byte[]) argument, (byte) 0);
        result.success(false);
    }
    public void close() {}
}
