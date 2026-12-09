package com.novaplayer.nova_player

import android.content.Context
import android.net.Uri
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import kotlin.math.sqrt

/** Real loudness bars for a song, decoded in parallel segments and cached. */
object Waveform {
    private val cores = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
    private val segmentPool = Executors.newFixedThreadPool(cores)

    /** [bins] bar heights in 0..1, or null when the file can't be decoded. */
    fun bars(context: Context, uri: Uri, key: String, bins: Int): List<Double>? {
        val cache = File(File(context.filesDir, "waveforms").apply { mkdirs() }, "$key-$bins")
        if (cache.length() == bins.toLong()) {
            return cache.readBytes().map { (it.toInt() and 0xff) / 255.0 }
        }
        val durationUs = PcmDecoder.durationUs(context, uri) ?: return null

        // Each segment sums squares into its own arrays; stitching just adds them.
        val step = durationUs / cores
        val parts = segmentPool.invokeAll((0 until cores).map { i ->
            Callable {
                val end = if (i == cores - 1) Long.MAX_VALUE else step * (i + 1)
                decodeSegment(context, uri, step * i, end, durationUs, bins)
            }
        }).map { it.get() ?: return null }
        val sums = DoubleArray(bins)
        val counts = LongArray(bins)
        for ((partSums, partCounts) in parts) {
            for (b in 0 until bins) {
                sums[b] += partSums[b]
                counts[b] += partCounts[b]
            }
        }
        val rms = DoubleArray(bins) { if (counts[it] == 0L) 0.0 else sqrt(sums[it] / counts[it]) }
        val loudest = rms.maxOrNull()?.takeIf { it > 0 } ?: return null
        // A floor keeps silent stretches visible as thin bars.
        val bars = rms.map { 0.08 + 0.92 * (it / loudest) }
        cache.writeBytes(ByteArray(bins) { (bars[it] * 255).toInt().toByte() })
        return bars
    }

    /** Sum of squared samples and sample count per bin, for [startUs, endUs). */
    private fun decodeSegment(
        context: Context, uri: Uri, startUs: Long, endUs: Long, durationUs: Long, bins: Int,
    ): Pair<DoubleArray, LongArray>? {
        val sums = DoubleArray(bins)
        val counts = LongArray(bins)
        val decoded = PcmDecoder.decode(context, uri, startUs, endUs) { time, _, samples ->
            val bin = (time * bins / durationUs).toInt().coerceIn(0, bins - 1)
            for (sample in samples) sums[bin] += sample * sample
            counts[bin] += samples.size.toLong()
        }
        return if (decoded) sums to counts else null
    }
}
