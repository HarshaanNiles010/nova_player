package com.novaplayer.nova_player

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi

/**
 * Bit-perfect output to a USB DAC (Android 14+): asks Android to hand the
 * DAC the song's own sample rate and bit depth, past its mixer and volume.
 * Re-applied whenever a USB device comes or goes.
 */
class BitPerfect(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val media = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()

    private var enabled = false
    private var sampleRate = 0
    private var bits = 0
    private var status: Map<String, Any?> = mapOf("active" to false)
    private var watching = false

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = apply()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = apply()
    }

    val supported get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE

    /** Turns it on for a song of [rate] Hz and [bitDepth] bits, or off; returns [status]. */
    fun set(on: Boolean, rate: Int, bitDepth: Int): Map<String, Any?> {
        enabled = on
        sampleRate = rate
        bits = bitDepth
        if (supported && on != watching) {
            if (on) audio.registerAudioDeviceCallback(devices, Handler(Looper.getMainLooper()))
            else audio.unregisterAudioDeviceCallback(devices)
            watching = on
        }
        apply()
        return status
    }

    private fun usbOutputs() = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter {
        it.type == AudioDeviceInfo.TYPE_USB_HEADSET || it.type == AudioDeviceInfo.TYPE_USB_DEVICE
    }

    private fun apply() {
        if (!supported) {
            status = mapOf("active" to false, "reason" to "Needs Android 14 or newer")
            return
        }
        status = applyOn34()
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private fun applyOn34(): Map<String, Any?> {
        val usb = usbOutputs()
        if (!enabled) {
            for (device in usb) runCatching { audio.clearPreferredMixerAttributes(media, device) }
            return mapOf("active" to false)
        }
        val device = usb.firstOrNull()
            ?: return mapOf("active" to false, "reason" to "No USB DAC connected")
        val name = device.productName?.toString() ?: "USB DAC"
        val choices = audio.getSupportedMixerAttributes(device)
            .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
        if (choices.isEmpty()) {
            runCatching { audio.clearPreferredMixerAttributes(media, device) }
            // Usually the phone: its maker has to enable bit-perfect USB output.
            return mapOf(
                "active" to false,
                "device" to name,
                "reason" to "This phone offers no bit-perfect mode for $name; " +
                    "it plays through Android's mixer as usual",
            )
        }
        // The song's own rate, at the closest depth that holds all its bits.
        val wanted = encodingsFor(bits)
        val pick = choices
            .filter { it.format.sampleRate == sampleRate }
            .minByOrNull { wanted.indexOf(it.format.encoding).let { i -> if (i < 0) 99 else i } }
            ?.takeIf { it.format.encoding in wanted }
        if (pick == null) {
            runCatching { audio.clearPreferredMixerAttributes(media, device) }
            return mapOf(
                "active" to false,
                "device" to name,
                "reason" to "$name can't play ${sampleRate / 1000.0} kHz / $bits-bit as is",
                "rates" to choices.map { it.format.sampleRate }.distinct().sorted(),
            )
        }
        val ok = audio.setPreferredMixerAttributes(media, device, pick)
        return mapOf(
            "active" to ok,
            "device" to name,
            "sampleRate" to pick.format.sampleRate,
            "encoding" to encodingName(pick.format.encoding),
            "reason" to if (ok) null else "Android refused bit-perfect for $name",
        )
    }

    /** Encodings that carry [bits] without loss, best fit first. */
    private fun encodingsFor(bits: Int) = when {
        bits in 1..16 -> listOf(
            AudioFormat.ENCODING_PCM_16BIT,
            AudioFormat.ENCODING_PCM_24BIT_PACKED,
            AudioFormat.ENCODING_PCM_32BIT,
            AudioFormat.ENCODING_PCM_FLOAT,
        )
        bits in 17..24 -> listOf(
            AudioFormat.ENCODING_PCM_24BIT_PACKED,
            AudioFormat.ENCODING_PCM_32BIT,
            AudioFormat.ENCODING_PCM_FLOAT,
        )
        else -> listOf(AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT)
    }

    private fun encodingName(encoding: Int) = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> "16-bit"
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> "24-bit"
        AudioFormat.ENCODING_PCM_32BIT -> "32-bit"
        AudioFormat.ENCODING_PCM_FLOAT -> "32-bit float"
        else -> "PCM"
    }
}
