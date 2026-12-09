package com.novaplayer.nova_player

import android.content.Context
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin

/**
 * A song's spectrogram: how loud each frequency is over time, the way tools
 * like Spek show it. Lossy files lose their highest frequencies, so a FLAC made
 * from an MP3 shows the MP3's cut-off.
 */
object Spectrum {
    private const val FFT_SIZE = 2048
    private const val ROWS = 256
    private const val RANGE_DB = 120.0
    private val cores = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
    private val segmentPool = Executors.newFixedThreadPool(cores)

    /** The library scan's own threads: two songs × three slices at once. */
    private val scanPool = Executors.newFixedThreadPool(
        Runtime.getRuntime().availableProcessors().coerceIn(2, 6),
    )

    /** cos and sin of 2πk/[FFT_SIZE], worked out once rather than per butterfly. */
    private val cosTable = DoubleArray(FFT_SIZE / 2) { cos(2 * PI * it / FFT_SIZE) }
    private val sinTable = DoubleArray(FFT_SIZE / 2) { sin(2 * PI * it / FFT_SIZE) }

    /**
     * sampleRate, columns (time), rows (frequency, row 0 = 0 Hz up to half the
     * sample rate) and data: columns × rows levels, 0 = 120 dB below the loudest.
     */
    fun analyse(context: Context, uri: Uri, key: String, columns: Int): Map<String, Any>? {
        val cache = File(File(context.filesDir, "spectra").apply { mkdirs() }, "$key-$columns")
        if (cache.length() == 4L + columns * ROWS) {
            val bytes = cache.readBytes()
            return result(ByteBuffer.wrap(bytes).int, columns, bytes.copyOfRange(4, bytes.size))
        }
        val durationUs = PcmDecoder.durationUs(context, uri) ?: return null
        val step = durationUs / cores
        val parts = segmentPool.invokeAll((0 until cores).map { i ->
            Callable {
                val end = if (i == cores - 1) Long.MAX_VALUE else step * (i + 1)
                segment(context, uri, step * i, end, columns) { time ->
                    (time * columns / durationUs).toInt()
                }
            }
        }).map { it.get() ?: return null }
        val (sampleRate, data) = combine(parts, columns) ?: return null
        cache.writeBytes(ByteBuffer.allocate(4).putInt(sampleRate).array() + data)
        return result(sampleRate, columns, data)
    }

    /**
     * A quick spectrum from [windows] slices of [seconds] each, spread through
     * the song, for scanning a whole library: a lossy cut-off runs through the
     * whole song, so slices find it. Same shape as [analyse], not cached.
     */
    fun sampled(context: Context, uri: Uri, windows: Int = 3, seconds: Int = 4): Map<String, Any>? {
        val durationUs = PcmDecoder.durationUs(context, uri) ?: return null
        val perWindow = 8
        val lengthUs = minOf(seconds * 1_000_000L, durationUs / windows).coerceAtLeast(1)
        val parts = scanPool.invokeAll((0 until windows).map { i ->
            Callable {
                // Slices centred at 1/4, 2/4, 3/4 of the song (for 3 windows).
                val start = (durationUs * (i + 1) / (windows + 1) - lengthUs / 2).coerceAtLeast(0)
                segment(context, uri, start, start + lengthUs, windows * perWindow) { time ->
                    i * perWindow + ((time - start) * perWindow / lengthUs).toInt()
                        .coerceIn(0, perWindow - 1)
                }
            }
        }).map { it.get() ?: return null }
        val (sampleRate, data) = combine(parts, windows * perWindow) ?: return null
        return result(sampleRate, windows * perWindow, data)
    }

    /** Adds [parts] up and scales them to 0..255 levels; null when nothing decoded. */
    private fun combine(parts: List<Part>, columns: Int): Pair<Int, ByteArray>? {
        val bins = FFT_SIZE / 2
        val power = Array(columns) { DoubleArray(bins) }
        val counts = IntArray(columns)
        var sampleRate = 0
        for (part in parts) {
            sampleRate = maxOf(sampleRate, part.sampleRate)
            for (c in 0 until columns) {
                counts[c] += part.counts[c]
                for (b in 0 until bins) power[c][b] += part.power[c][b]
            }
        }
        if (sampleRate == 0) return null
        val db = Array(columns) { c ->
            DoubleArray(ROWS) { row ->
                // Each row is the mean of the FFT bins it covers.
                val per = bins / ROWS
                var sum = 0.0
                for (b in row * per until (row + 1) * per) sum += power[c][b]
                if (counts[c] == 0) Double.NEGATIVE_INFINITY
                else 10 * log10(sum / per / counts[c] + 1e-20)
            }
        }
        val loudest = db.maxOf { column -> column.max() }
        val data = ByteArray(columns * ROWS)
        for (c in 0 until columns) for (row in 0 until ROWS) {
            val level = ((db[c][row] - (loudest - RANGE_DB)) / RANGE_DB).coerceIn(0.0, 1.0)
            data[c * ROWS + row] = (level * 255).toInt().toByte()
        }
        return sampleRate to data
    }

    private fun result(sampleRate: Int, columns: Int, data: ByteArray) =
        mapOf("sampleRate" to sampleRate, "columns" to columns, "rows" to ROWS, "data" to data)

    private class Part(val power: Array<DoubleArray>, val counts: IntArray, var sampleRate: Int)

    /** Summed power spectra per column for [startUs, endUs); [columnOf] maps a time to one. */
    private fun segment(
        context: Context, uri: Uri, startUs: Long, endUs: Long, columns: Int,
        columnOf: (Long) -> Int,
    ): Part? {
        val part = Part(Array(columns) { DoubleArray(FFT_SIZE / 2) }, IntArray(columns), 0)
        val window = DoubleArray(FFT_SIZE) { 0.5 - 0.5 * cos(2 * PI * it / (FFT_SIZE - 1)) }
        val re = DoubleArray(FFT_SIZE)
        val im = DoubleArray(FFT_SIZE)
        var filled = 0
        var column = -1
        val decoded = PcmDecoder.decode(context, uri, startUs, endUs) { time, rate, samples ->
            part.sampleRate = rate
            val at = columnOf(time).coerceIn(0, columns - 1)
            // A window never spans two columns.
            if (at != column) {
                column = at
                filled = 0
            }
            re[filled++] = samples.average()
            if (filled == FFT_SIZE) {
                for (i in 0 until FFT_SIZE) {
                    re[i] *= window[i]
                    im[i] = 0.0
                }
                fft(re, im)
                val sums = part.power[column]
                for (b in sums.indices) sums[b] += re[b] * re[b] + im[b] * im[b]
                part.counts[column]++
                filled = 0
            }
        }
        return if (decoded) part else null
    }

    /** In-place radix-2 FFT; [re].size must be a power of two. */
    internal fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j or bit
            if (i < j) {
                re[i] = re[j].also { re[j] = re[i] }
                im[i] = im[j].also { im[j] = im[i] }
            }
        }
        // Twiddles from the tables when [re] is FFT_SIZE long; worked out otherwise.
        val tabled = n == FFT_SIZE
        var len = 2
        while (len <= n) {
            val angle = -2 * PI / len
            val stride = n / len
            for (start in 0 until n step len) {
                for (k in 0 until len / 2) {
                    val wr = if (tabled) cosTable[k * stride] else cos(angle * k)
                    val wi = if (tabled) -sinTable[k * stride] else sin(angle * k)
                    val a = start + k
                    val b = a + len / 2
                    val tr = re[b] * wr - im[b] * wi
                    val ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr
                    im[b] = im[a] - ti
                    re[a] += tr
                    im[a] += ti
                }
            }
            len = len shl 1
        }
    }
}
