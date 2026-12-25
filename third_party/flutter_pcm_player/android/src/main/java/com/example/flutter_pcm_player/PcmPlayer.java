package com.example.flutter_pcm_player;

 import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioAttributes;
import android.os.SystemClock;
import android.media.AudioTrack;
import android.os.Handler;
import android.os.HandlerThread;
 import android.util.Log;

enum PlayState {
    stopped,
    playing,
    paused,
}

enum PCMType {
    pcm8,
    pcm16,
    pcm32,
}

public class PcmPlayer {
    private static final String TAG = "PcmPlayer";

    private AudioTrack mAudioTrack;
    private int mBufferSize = 0;
    private int mBytesPerFrame = 0;
    private final Handler mHandler;
    private volatile Playback mPlayback;
    private final Handler mDuckHandler = new Handler(android.os.Looper.getMainLooper());
    private int duckRevision = 0;
    private boolean ducked = false;


    // A queued runnable from an aborted player cannot write to the next track.
    private static final class Playback {
        final AudioTrack track;
        final int bufferSize;
        final int bytesPerFrame;
        long queuedBytes; // main/platform thread only
        volatile long writtenBytes;
        volatile boolean failed;
        int lastRouteType = -2;
        final long began = SystemClock.elapsedRealtime();

        Playback(AudioTrack track, int bufferSize, int bytesPerFrame) {
            this.track = track;
            this.bufferSize = bufferSize;
            this.bytesPerFrame = bytesPerFrame;
        }
    }

    PcmPlayer() {
        HandlerThread thread = new HandlerThread("pcmplayer");
        thread.start();
        mHandler = new Handler(thread.getLooper());
    }

    void init(final int nChannels, final int sampleRate, final int pcmType, final boolean communicationProbe) {
        PCMType type = PCMType.values()[(int)pcmType];
        int format = type == PCMType.pcm8 ? AudioFormat.ENCODING_PCM_8BIT :
                type == PCMType.pcm16 ? AudioFormat.ENCODING_PCM_16BIT : AudioFormat.ENCODING_PCM_FLOAT;
        int channelConfig = nChannels == 1 ? AudioFormat.CHANNEL_OUT_MONO : AudioFormat.CHANNEL_OUT_STEREO;
        mBufferSize = AudioTrack.getMinBufferSize(sampleRate, channelConfig, format);
        mBytesPerFrame = nChannels * (type == PCMType.pcm8 ? 1 : type == PCMType.pcm16 ? 2 : 4);

        if (communicationProbe) {
            mAudioTrack = new AudioTrack.Builder()
                    .setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                    .setAudioFormat(new AudioFormat.Builder().setSampleRate(sampleRate)
                            .setChannelMask(channelConfig).setEncoding(format).build())
                    .setBufferSizeInBytes(mBufferSize)
                    .setTransferMode(AudioTrack.MODE_STREAM).build();
        } else {
            mAudioTrack = new AudioTrack(AudioManager.STREAM_MUSIC, sampleRate,
                    channelConfig, format, mBufferSize, AudioTrack.MODE_STREAM);
        }
        Log.d(TAG, "init() channel:" + nChannels + ", sampleRate:" + sampleRate + ", type:" + type);

    }

    private void cancelWrites() {
        setBargeDuck(false);
        mPlayback = null;
        mHandler.removeCallbacksAndMessages(null);
    }

    void release() {
        cancelWrites();
        if (mAudioTrack != null) {
            mAudioTrack.release();
            mAudioTrack = null;
        }
    }

    void play() {
        if (mAudioTrack != null) {
            mAudioTrack.play();
            if (mPlayback == null) {
                mPlayback = new Playback(mAudioTrack, mBufferSize, mBytesPerFrame);
            }
        }
    }

    void stop() {
        cancelWrites();
        if (mAudioTrack != null && mAudioTrack.getPlayState() != AudioTrack.PLAYSTATE_STOPPED) {
            // AudioTrack.stop alone may drain pending audio in MODE_STREAM.
            mAudioTrack.pause();
            mAudioTrack.flush();
            mAudioTrack.stop();
        }
    }

    void pause() {
        if (mAudioTrack != null) mAudioTrack.pause();
    }

    void write(byte[] data) {
        Playback playback = mPlayback;
        if (playback == null) return;
        playback.queuedBytes += data.length;
        if (!mHandler.post(() -> {
            try {
                int pos = 0;
                while (pos < data.length && mPlayback == playback) {
                    int len = Math.min(data.length - pos, playback.bufferSize);
                    int wrote = playback.track.write(data, pos, len);
                    if (wrote <= 0) {
                        playback.failed = true;
                        return;
                    }
                    pos += wrote;
                    playback.writtenBytes += wrote;
                    if (playback.track.getAudioAttributes().getUsage() == AudioAttributes.USAGE_VOICE_COMMUNICATION) {
                        android.media.AudioDeviceInfo route = playback.track.getRoutedDevice();
                        int routeType = route == null ? -1 : route.getType();
                        if (routeType != playback.lastRouteType) {
                            playback.lastRouteType = routeType;
                            Log.d("RobotAIWake", "wake_diag scope=comm_probe_player event=render_route elapsed_ms="
                                    + (SystemClock.elapsedRealtime() - playback.began)
                                    + " route_type=" + routeType + " usage=2");
                        }
                    }
                }
            } catch (IllegalStateException e) {
                // Release/abort can invalidate the old track mid-write.
                playback.failed = true;
            }
        })) playback.failed = true;
    }

    long pendingPcmFrames() {
        Playback playback = mPlayback;
        if (playback == null) return 0;
        if (playback.failed) return -1;
        long played = playback.track.getPlaybackHeadPosition() & 0xffffffffL;
        long written = playback.writtenBytes / playback.bytesPerFrame;
        // Include both Java handler backlog and bytes accepted by AudioTrack.
        long queued = (playback.queuedBytes + playback.bytesPerFrame - 1) / playback.bytesPerFrame;
        return Math.max(0L, queued - Math.min(written, played));
    }

    int getBufferSize() {
        return mBufferSize;
    }
    int getFormat() {
        if(mAudioTrack != null)
            return mAudioTrack.getAudioFormat();
        else
            return 0;
    }

    int getPlayState() {
        if(mAudioTrack == null)
            return PlayState.stopped.ordinal();
        int state = mAudioTrack.getPlayState();
        switch(state) {
            case AudioTrack.PLAYSTATE_PAUSED:
                return PlayState.paused.ordinal();
            case AudioTrack.PLAYSTATE_PLAYING:
                return PlayState.playing.ordinal();
            default:
            case AudioTrack.PLAYSTATE_STOPPED:
                return PlayState.stopped.ordinal();
        }
    }

    boolean setBargeDuck(boolean enabled) {
        final AudioTrack track = mAudioTrack;
        final int rev = ++duckRevision;
        mDuckHandler.removeCallbacksAndMessages(null);
        if (track == null) { ducked = false; return !enabled; }
        if (!enabled) return !ducked || restoreBargeGain(track, rev, 0);
        if (mPlayback == null ||
                track.getAudioAttributes().getUsage() != AudioAttributes.USAGE_VOICE_COMMUNICATION)
            return false;
        try {
            if (track.setVolume(0.30f) != AudioTrack.SUCCESS) return false;
            ducked = true;
            mDuckHandler.postDelayed(() -> {
                if (duckRevision == rev && mAudioTrack == track) setBargeDuck(false);
            }, 1900);
            return true;
        } catch (IllegalStateException e) { return false; }
    }

    // A late retry is scoped to the exact AudioTrack and gain revision.
    // A replaced player always starts at its own default gain.
    private boolean restoreBargeGain(AudioTrack track, int rev, int attempt) {
        if (mAudioTrack != track || duckRevision != rev) return true;
        try {
            if (track.setVolume(1f) == AudioTrack.SUCCESS) {
                ducked = false;
                return true;
            }
        } catch (IllegalStateException ignored) {}
        if (attempt < 3) mDuckHandler.postDelayed(
                () -> restoreBargeGain(track, rev, attempt + 1), 50);
        else Log.w("RobotAIWake", "wake_diag scope=comm_probe_player event=duck_restore_failed elapsed_ms=0");
        return false;
    }

    void setVolume(double gain) {
        /*Message msg = Message.obtain();
        msg.what = CMD_SET_VOLUME;
        msg.obj = gain;
        mHandler.sendMessage(msg);*/
    }

}
