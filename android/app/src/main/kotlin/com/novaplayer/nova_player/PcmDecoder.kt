package com.novaplayer.nova_player

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.nio.ByteOrder

/** Decodes a song to PCM samples, for the waveform and the spectrum. */
object PcmDecoder {
    /** Gets one frame: its time, the sample rate, and one sample per channel in -1..1. */
    fun interface FrameSink {
        fun frame(timeUs: Long, sampleRate: Int, samples: DoubleArray)
    }

    /** The first audio track and its format, or null. */
    fun audioTrack(context: Context, uri: Uri): Pair<Int, MediaFormat>? {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(context, uri, null)
            audioTrack(extractor)
        } catch (_: Exception) {
            null
        } finally {
            extractor.release()
        }
    }

    private fun audioTrack(extractor: MediaExtractor) = (0 until extractor.trackCount)
        .map { it to extractor.getTrackFormat(it) }
        .firstOrNull { it.second.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }

    fun durationUs(context: Context, uri: Uri): Long? = audioTrack(context, uri)?.second
        ?.takeIf { it.containsKey(MediaFormat.KEY_DURATION) }
        ?.getLong(MediaFormat.KEY_DURATION)
        ?.takeIf { it > 0 }

    /** Sends every frame in [startUs, endUs) to [sink]; false when the file can't be decoded. */
    fun decode(context: Context, uri: Uri, startUs: Long, endUs: Long, sink: FrameSink): Boolean {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(context, uri, null)
            val (track, format) = audioTrack(extractor) ?: return false
            extractor.selectTrack(track)
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()

            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var encoding = AudioFormat.ENCODING_PCM_16BIT
            var frameSamples = DoubleArray(channels)
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            while (true) {
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                        val time = extractor.sampleTime
                        if (size < 0 || time >= endUs) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(index, 0, size, time, 0)
                            extractor.advance()
                        }
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 10_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val out = codec.outputFormat
                    channels = out.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    sampleRate = out.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    if (out.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                        encoding = out.getInteger(MediaFormat.KEY_PCM_ENCODING)
                    }
                    frameSamples = DoubleArray(channels)
                } else if (index >= 0) {
                    val buffer = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder())
                    buffer.position(info.offset).limit(info.offset + info.size)
                    val samples: (Int) -> Double = when (encoding) {
                        AudioFormat.ENCODING_PCM_FLOAT -> {
                            val floats = buffer.asFloatBuffer(); { floats[it].toDouble() }
                        }
                        AudioFormat.ENCODING_PCM_16BIT -> {
                            val shorts = buffer.asShortBuffer(); { shorts[it] / 32768.0 }
                        }
                        else -> return false
                    }
                    val bytesPerSample = if (encoding == AudioFormat.ENCODING_PCM_FLOAT) 4 else 2
                    val frames = info.size / bytesPerSample / channels
                    for (frame in 0 until frames) {
                        val time = info.presentationTimeUs + frame * 1_000_000L / sampleRate
                        // Decoding starts at the sync frame before startUs; skip that lead-in.
                        if (time < startUs || time >= endUs) continue
                        for (channel in 0 until channels) {
                            frameSamples[channel] = samples(frame * channels + channel)
                        }
                        sink.frame(time, sampleRate, frameSamples)
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            return true
        } catch (_: Exception) {
            return false
        } finally {
            codec?.let { runCatching { it.stop() }; it.release() }
            extractor.release()
        }
    }
}
