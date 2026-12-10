package com.echomusic.android;

import android.content.Context;
import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMuxer;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.HashMap;
import java.util.Map;

/**
 * Echo Online live rooms: the host's song goes online for listeners who do not have it.
 * MP3 and AAC go as they are; lossless and other formats become AAC 256 kbps (.m4a) first,
 * so a room never streams more than it needs and every Echo can play it.
 */
final class OnlineAudio {
    private OnlineAudio() {}

    static final class Prepared {
        final File file; final String ext; final String mime; final boolean temporary;
        Prepared(File file, String ext, String mime, boolean temporary) { this.file = file; this.ext = ext; this.mime = mime; this.temporary = temporary; }
    }

    private static final Map<String, String> MIME = new HashMap<>();
    static {
        MIME.put("mp3", "audio/mpeg"); MIME.put("m4a", "audio/mp4"); MIME.put("mp4", "audio/mp4"); MIME.put("aac", "audio/aac");
        MIME.put("flac", "audio/flac"); MIME.put("wav", "audio/wav"); MIME.put("ogg", "audio/ogg"); MIME.put("opus", "audio/ogg");
        MIME.put("webm", "audio/webm"); MIME.put("aif", "audio/aiff"); MIME.put("aiff", "audio/aiff"); MIME.put("3gp", "audio/3gpp");
    }

    private static final String AAC = "audio/mp4a-latm";
    private static final long TIMEOUT_US = 10_000;

    static Prepared prepare(Context context, File source) {
        String ext = Dirs.extension(source.getName()).replace(".", "");
        Prepared original = new Prepared(source, ext, MIME.containsKey(ext) ? MIME.get(ext) : "application/octet-stream", false);
        if ("mp3".equals(ext)) return original;
        if (("m4a".equals(ext) || "mp4".equals(ext) || "aac".equals(ext)) && AAC.equals(audioMime(source))) return original;
        File out = new File(Dirs.tmp(context), "room-" + System.nanoTime() + ".m4a");
        try {
            transcode(source, out);
            if (out.length() > 0) return new Prepared(out, "m4a", "audio/mp4", true);
        } catch (Throwable e) {
            EchoPlugin.log(context, "room audio conversion failed " + source.getName() + ": " + e);
        }
        //noinspection ResultOfMethodCallIgnored
        out.delete();
        return original;
    }

    /** Removes a converted copy once it is online. */
    static void discard(Context context, File file) {
        try {
            File parent = file.getCanonicalFile().getParentFile();
            if (parent != null && parent.equals(Dirs.tmp(context).getCanonicalFile()) && file.getName().startsWith("room-")) {
                //noinspection ResultOfMethodCallIgnored
                file.delete();
            }
        } catch (Exception ignored) { }
    }

    private static String audioMime(File file) {
        MediaExtractor extractor = new MediaExtractor();
        try {
            extractor.setDataSource(file.getAbsolutePath());
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                String mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) return mime;
            }
        } catch (Exception ignored) {
        } finally {
            extractor.release();
        }
        return "";
    }

    /** Interleaved 16-bit samples waiting for the encoder. */
    private static final class Samples {
        short[] data = new short[1 << 16];
        int length;

        void add(short value) {
            if (length == data.length) {
                short[] bigger = new short[data.length * 2];
                System.arraycopy(data, 0, bigger, 0, length);
                data = bigger;
            }
            data[length++] = value;
        }

        void drop(int count) {
            System.arraycopy(data, count, data, 0, length - count);
            length -= count;
        }
    }

    private static void transcode(File source, File out) throws Exception {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec decoder = null;
        MediaCodec encoder = null;
        MediaMuxer muxer = null;
        boolean muxing = false;
        try {
            extractor.setDataSource(source.getAbsolutePath());
            MediaFormat input = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat format = extractor.getTrackFormat(i);
                String mime = format.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) { extractor.selectTrack(i); input = format; break; }
            }
            if (input == null) throw new IllegalStateException("no audio track");
            int rate = input.getInteger(MediaFormat.KEY_SAMPLE_RATE);
            int channels = input.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
            // AAC goes up to 48 kHz: 88.2, 96, 176.4 and 192 kHz are halved or quartered.
            int factor = 1;
            if (rate > 48000) {
                if (rate % 48000 == 0) factor = rate / 48000;
                else if (rate % 44100 == 0) factor = rate / 44100;
                else throw new IllegalStateException("sample rate " + rate);
            }
            int outRate = rate / factor;
            int outChannels = Math.min(Math.max(channels, 1), 2);

            input.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT);
            decoder = MediaCodec.createDecoderByType(input.getString(MediaFormat.KEY_MIME));
            decoder.configure(input, null, null, 0);
            decoder.start();

            MediaFormat output = MediaFormat.createAudioFormat(AAC, outRate, outChannels);
            output.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC);
            output.setInteger(MediaFormat.KEY_BIT_RATE, 256_000);
            output.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 1 << 16);
            encoder = MediaCodec.createEncoderByType(AAC);
            encoder.configure(output, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
            encoder.start();

            muxer = new MediaMuxer(out.getAbsolutePath(), MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
            int muxTrack = -1;

            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            Samples pending = new Samples();
            int encoding = AudioFormat.ENCODING_PCM_16BIT;
            int decodedChannels = channels;
            long[] sum = new long[outChannels];
            int summed = 0;
            long framesQueued = 0;
            boolean inputDone = false, decodeDone = false, encodeInputDone = false, encodeDone = false;
            int idle = 0;

            while (!encodeDone) {
                boolean progress = false;

                if (!inputDone) {
                    int index = decoder.dequeueInputBuffer(TIMEOUT_US);
                    if (index >= 0) {
                        ByteBuffer buffer = decoder.getInputBuffer(index);
                        int size = buffer == null ? -1 : extractor.readSampleData(buffer, 0);
                        if (size < 0) {
                            decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputDone = true;
                        } else {
                            decoder.queueInputBuffer(index, 0, size, extractor.getSampleTime(), 0);
                            extractor.advance();
                        }
                        progress = true;
                    }
                }

                if (!decodeDone) {
                    int index = decoder.dequeueOutputBuffer(info, TIMEOUT_US);
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        MediaFormat format = decoder.getOutputFormat();
                        if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING);
                        if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) decodedChannels = Math.max(1, format.getInteger(MediaFormat.KEY_CHANNEL_COUNT));
                        if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE) && format.getInteger(MediaFormat.KEY_SAMPLE_RATE) != rate) {
                            throw new IllegalStateException("decoder changed the sample rate");
                        }
                        progress = true;
                    } else if (index >= 0) {
                        ByteBuffer buffer = decoder.getOutputBuffer(index);
                        if (buffer != null && info.size > 0) {
                            buffer.position(info.offset);
                            buffer.limit(info.offset + info.size);
                            ByteBuffer pcm = buffer.slice().order(ByteOrder.LITTLE_ENDIAN);
                            int width = bytesPerSample(encoding);
                            int frames = info.size / (width * decodedChannels);
                            for (int f = 0; f < frames; f++) {
                                int base = f * decodedChannels * width;
                                for (int c = 0; c < outChannels; c++) {
                                    int channel = Math.min(c, decodedChannels - 1);
                                    sum[c] += sample(pcm, base + channel * width, encoding);
                                }
                                if (++summed == factor) {
                                    for (int c = 0; c < outChannels; c++) { pending.add((short) (sum[c] / factor)); sum[c] = 0; }
                                    summed = 0;
                                }
                            }
                        }
                        decoder.releaseOutputBuffer(index, false);
                        if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) decodeDone = true;
                        progress = true;
                    }
                }

                if (!encodeInputDone && (pending.length >= 2048 * outChannels || decodeDone)) {
                    int index = encoder.dequeueInputBuffer(TIMEOUT_US);
                    if (index >= 0) {
                        ByteBuffer buffer = encoder.getInputBuffer(index);
                        if (buffer == null) throw new IllegalStateException("no encoder buffer");
                        buffer.clear();
                        buffer.order(ByteOrder.LITTLE_ENDIAN);
                        int room = buffer.remaining() / 2;
                        int take = Math.min(pending.length, room);
                        take -= take % outChannels;
                        for (int i = 0; i < take; i++) buffer.putShort(pending.data[i]);
                        long time = framesQueued * 1_000_000L / outRate;
                        framesQueued += take / outChannels;
                        pending.drop(take);
                        boolean last = decodeDone && pending.length < outChannels;
                        encoder.queueInputBuffer(index, 0, take * 2, time, last ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
                        if (last) encodeInputDone = true;
                        progress = true;
                    }
                }

                int index = encoder.dequeueOutputBuffer(info, TIMEOUT_US);
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    muxTrack = muxer.addTrack(encoder.getOutputFormat());
                    muxer.start();
                    muxing = true;
                    progress = true;
                } else if (index >= 0) {
                    ByteBuffer buffer = encoder.getOutputBuffer(index);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) info.size = 0;
                    if (buffer != null && info.size > 0 && muxing) {
                        buffer.position(info.offset);
                        buffer.limit(info.offset + info.size);
                        muxer.writeSampleData(muxTrack, buffer, info);
                    }
                    encoder.releaseOutputBuffer(index, false);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) encodeDone = true;
                    progress = true;
                }

                idle = progress ? 0 : idle + 1;
                if (idle > 3000) throw new IllegalStateException("conversion stalled");
            }
            if (!muxing) throw new IllegalStateException("nothing encoded");
        } finally {
            try { if (decoder != null) { decoder.stop(); decoder.release(); } } catch (Exception ignored) { }
            try { if (encoder != null) { encoder.stop(); encoder.release(); } } catch (Exception ignored) { }
            try { if (muxer != null) { if (muxing) muxer.stop(); muxer.release(); } } catch (Exception ignored) { }
            extractor.release();
        }
    }

    private static int bytesPerSample(int encoding) {
        switch (encoding) {
            case AudioFormat.ENCODING_PCM_8BIT: return 1;
            case AudioFormat.ENCODING_PCM_FLOAT: return 4;
            case 21: return 3; // ENCODING_PCM_24BIT_PACKED
            case 22: return 4; // ENCODING_PCM_32BIT
            default: return 2;
        }
    }

    /** One sample as a 16-bit value. */
    private static int sample(ByteBuffer pcm, int at, int encoding) {
        switch (encoding) {
            case AudioFormat.ENCODING_PCM_8BIT:
                return ((pcm.get(at) & 0xff) - 128) << 8;
            case AudioFormat.ENCODING_PCM_FLOAT: {
                float value = pcm.getFloat(at);
                return (int) Math.max(-32768, Math.min(32767, value * 32767f));
            }
            case 21: {
                int value = (pcm.get(at) & 0xff) | ((pcm.get(at + 1) & 0xff) << 8) | (pcm.get(at + 2) << 16);
                return value >> 8;
            }
            case 22:
                return pcm.getInt(at) >> 16;
            default:
                return pcm.getShort(at);
        }
    }
}
