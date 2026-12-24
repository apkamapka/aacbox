package pl.akapp.aacbox_native;

import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;

import java.io.BufferedOutputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Fragment pliku dźwiękowego → surowy PCM 16 kHz, mono, 16 bitów (dekodery telefonu). */
final class AudioImporter implements Resampler.Output {
    static final int TARGET_RATE = 16000;

    static final class CancelledException extends IOException {
        CancelledException() {
            super("cancelled");
        }
    }

    interface Listener {
        void onProgress(double progress);

        boolean isCancelled();
    }

    private static final long STALL_LIMIT_NS = 15_000_000_000L;

    private final long startUs;
    private final long endUs;
    private final Listener listener;

    private OutputStream out;
    private final byte[] outBuffer = new byte[1 << 14];
    private int outFilled;
    private long samplesWritten;

    private Resampler resampler;
    private int rate;
    private int channels;
    private int encoding;
    private int frameBytes;
    private float[] mono = new float[4096];
    private long framesToSkip = -1; // -1 = jeszcze nie znamy czasu pierwszego fragmentu
    private long framesLeft = Long.MAX_VALUE;

    private AudioImporter(long startMs, long endMs, Listener listener) {
        this.startUs = startMs * 1000;
        this.endUs = endMs * 1000;
        this.listener = listener;
    }

    static long durationMs(String source) throws IOException {
        MediaExtractor extractor = new MediaExtractor();
        try {
            extractor.setDataSource(source);
            MediaFormat format = extractor.getTrackFormat(audioTrack(extractor));
            return format.containsKey(MediaFormat.KEY_DURATION) ? format.getLong(MediaFormat.KEY_DURATION) / 1000 : 0;
        } finally {
            extractor.release();
        }
    }

    /** Zwraca liczbę zapisanych próbek. */
    static long decode(String source, String target, long startMs, long endMs, Listener listener) throws IOException {
        AudioImporter importer = new AudioImporter(startMs, endMs, listener);
        try (OutputStream file = new BufferedOutputStream(new FileOutputStream(target), 1 << 16)) {
            importer.out = file;
            importer.run(source);
        }
        return importer.samplesWritten;
    }

    private static int audioTrack(MediaExtractor extractor) throws IOException {
        for (int i = 0; i < extractor.getTrackCount(); i++) {
            String mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME);
            if (mime != null && mime.startsWith("audio/")) return i;
        }
        throw new IOException("W pliku nie ma dźwięku");
    }

    private void run(String source) throws IOException {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec codec = null;
        try {
            extractor.setDataSource(source);
            int track = audioTrack(extractor);
            extractor.selectTrack(track);
            MediaFormat format = extractor.getTrackFormat(track);
            // Trochę wcześniej: ramki MP3 korzystają z danych poprzednich ramek.
            if (startUs > 0) extractor.seekTo(Math.max(0, startUs - 200_000), MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
            codec.configure(format, null, null, 0);
            codec.start();
            pump(extractor, codec);
            if (resampler == null) throw new IOException("Dekoder nie oddał dźwięku");
            resampler.finish(this);
            flush();
        } finally {
            if (codec != null) codec.release();
            extractor.release();
        }
    }

    private void pump(MediaExtractor extractor, MediaCodec codec) throws IOException {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        boolean inputDone = false;
        long lastOutput = System.nanoTime();
        while (true) {
            if (listener.isCancelled()) throw new CancelledException();
            // Wszystkie wolne bufory wejścia naraz: dekoder nie czeka na każdą ramkę osobno.
            boolean fed = false;
            while (!inputDone) {
                int index = codec.dequeueInputBuffer(0);
                if (index < 0) break;
                ByteBuffer buffer = codec.getInputBuffer(index);
                int size = buffer == null ? -1 : extractor.readSampleData(buffer, 0);
                long time = extractor.getSampleTime();
                if (size < 0 || (endUs > 0 && time > endUs + 200_000)) {
                    codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                    inputDone = true;
                } else {
                    codec.queueInputBuffer(index, 0, size, Math.max(0, time), 0);
                    extractor.advance();
                    fed = true;
                }
            }
            int index = codec.dequeueOutputBuffer(info, fed ? 0 : 10_000);
            while (index != MediaCodec.INFO_TRY_AGAIN_LATER) {
                lastOutput = System.nanoTime();
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    outputFormat(codec.getOutputFormat());
                } else if (index >= 0) {
                    ByteBuffer data = codec.getOutputBuffer(index);
                    if (data != null && info.size > 0) {
                        if (resampler == null) outputFormat(codec.getOutputFormat());
                        data.position(info.offset);
                        data.limit(info.offset + info.size);
                        consume(data.slice().order(ByteOrder.nativeOrder()), info.presentationTimeUs);
                    }
                    codec.releaseOutputBuffer(index, false);
                    boolean ended = (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
                    if (ended || framesLeft == 0) return;
                }
                index = codec.dequeueOutputBuffer(info, 0);
            }
            if (System.nanoTime() - lastOutput > STALL_LIMIT_NS) throw new IOException("Dekoder stanął");
        }
    }

    private void outputFormat(MediaFormat format) throws IOException {
        int newRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE);
        int newChannels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
        int newEncoding = format.containsKey(MediaFormat.KEY_PCM_ENCODING)
                ? format.getInteger(MediaFormat.KEY_PCM_ENCODING)
                : AudioFormat.ENCODING_PCM_16BIT;
        if (resampler != null) {
            if (newRate != rate) throw new IOException("Dźwięk zmienia częstotliwość w środku pliku");
        } else {
            rate = newRate;
            resampler = new Resampler(rate, TARGET_RATE);
            framesLeft = endUs > startUs ? (endUs - startUs) * rate / 1_000_000 : Long.MAX_VALUE;
        }
        channels = Math.max(1, newChannels);
        encoding = newEncoding;
        frameBytes = channels * sampleBytes(encoding);
    }

    private static int sampleBytes(int encoding) throws IOException {
        switch (encoding) {
            case AudioFormat.ENCODING_PCM_8BIT:
                return 1;
            case AudioFormat.ENCODING_PCM_16BIT:
                return 2;
            case AudioFormat.ENCODING_PCM_24BIT_PACKED:
                return 3;
            case AudioFormat.ENCODING_PCM_32BIT:
            case AudioFormat.ENCODING_PCM_FLOAT:
                return 4;
            default:
                throw new IOException("Nieznany format próbek: " + encoding);
        }
    }

    private void consume(ByteBuffer data, long timeUs) throws IOException {
        int frames = data.remaining() / frameBytes;
        if (framesToSkip < 0) framesToSkip = Math.max(0, ((startUs - timeUs) * rate + 500_000) / 1_000_000);
        int skip = (int) Math.min(frames, framesToSkip);
        framesToSkip -= skip;
        int count = (int) Math.min(frames - skip, framesLeft);
        if (count <= 0) return;
        if (mono.length < count) mono = new float[count];
        data.position(skip * frameBytes);
        for (int f = 0; f < count; f++) {
            float sum = 0;
            for (int c = 0; c < channels; c++) sum += sample(data);
            mono[f] = sum / channels;
        }
        framesLeft -= count;
        resampler.push(mono, count, this);
        if (endUs > startUs) {
            listener.onProgress(Math.min(1.0, samplesWritten * 1e6 / TARGET_RATE / (endUs - startUs)));
        }
    }

    private float sample(ByteBuffer data) {
        switch (encoding) {
            case AudioFormat.ENCODING_PCM_8BIT:
                return ((data.get() & 0xFF) - 128) / 128f;
            case AudioFormat.ENCODING_PCM_24BIT_PACKED: {
                int low = data.get() & 0xFF;
                int middle = data.get() & 0xFF;
                return (data.get() << 16 | middle << 8 | low) / 8388608f;
            }
            case AudioFormat.ENCODING_PCM_32BIT:
                return data.getInt() / 2147483648f;
            case AudioFormat.ENCODING_PCM_FLOAT:
                return data.getFloat();
            default:
                return data.getShort() / 32768f;
        }
    }

    @Override
    public void write(float sample) throws IOException {
        int value = Math.round(sample * 32767f);
        if (value > 32767) value = 32767;
        if (value < -32768) value = -32768;
        if (outFilled == outBuffer.length) flush();
        outBuffer[outFilled++] = (byte) value;
        outBuffer[outFilled++] = (byte) (value >> 8);
        samplesWritten++;
    }

    private void flush() throws IOException {
        out.write(outBuffer, 0, outFilled);
        outFilled = 0;
    }
}
