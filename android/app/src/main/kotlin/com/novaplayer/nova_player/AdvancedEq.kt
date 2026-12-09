package com.novaplayer.nova_player

import android.media.audiofx.DynamicsProcessing
import android.os.Build
import androidx.annotation.RequiresApi

/**
 * A graphic equalizer with any number of bands, on Android's
 * DynamicsProcessing effect (Android 9+), attached to the player's session.
 * A limiter after it keeps boosts from clipping.
 */
@RequiresApi(Build.VERSION_CODES.P)
class AdvancedEq {
    private var effect: DynamicsProcessing? = null
    private var session = 0
    private var bandCount = 0

    /**
     * Applies [gains] (dB) to bands ending at [cutoffs] (Hz), after [preamp] dB.
     * Rebuilt when the session or band count changes. Off releases it.
     */
    fun apply(
        enabled: Boolean,
        sessionId: Int,
        cutoffs: List<Double>,
        gains: List<Double>,
        preamp: Double,
    ) {
        if (!enabled || sessionId == 0 || cutoffs.isEmpty()) {
            release()
            return
        }
        if (effect == null || sessionId != session || cutoffs.size != bandCount) {
            release()
            val config = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                2, // channels
                true, cutoffs.size, // pre-EQ: the graphic equalizer
                false, 0, // no multiband compressor
                false, 0, // no post-EQ
                true, // limiter
            ).build()
            effect = DynamicsProcessing(0, sessionId, config)
            session = sessionId
            bandCount = cutoffs.size
        }
        val dp = effect ?: return
        val eq = DynamicsProcessing.Eq(true, true, cutoffs.size)
        for (i in cutoffs.indices) {
            eq.setBand(
                i,
                DynamicsProcessing.EqBand(true, cutoffs[i].toFloat(), gains[i].toFloat()),
            )
        }
        dp.setPreEqAllChannelsTo(eq)
        dp.setInputGainAllChannelsTo(preamp.toFloat())
        // Catches peaks the preamp leaves: fast attack, gentle release, just under 0 dBFS.
        dp.setLimiterAllChannelsTo(
            DynamicsProcessing.Limiter(true, true, 0, 1f, 60f, 10f, -0.5f, 0f),
        )
        dp.enabled = true
    }

    fun release() {
        effect?.let { runCatching { it.enabled = false; it.release() } }
        effect = null
        session = 0
        bandCount = 0
    }
}
