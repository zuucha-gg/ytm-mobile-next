package app.ytmdesk.android.playback

import kotlin.math.abs
import kotlin.math.pow

/**
 * One-tap audio vibe presets (speed, pitch in semitones, and reverb room preset).
 */
enum class VibePreset(
    val id: String,
    val label: String,
    val speed: Float,
    val pitchSemitones: Float,
    val reverbPreset: String,
) {
    NORMAL(
        id = "normal",
        label = "原声",
        speed = 1.0f,
        pitchSemitones = 0f,
        reverbPreset = "off",
    ),
    SLOWED_REVERB(
        id = "slowed_reverb",
        label = "Slowed + Reverb",
        speed = 0.85f,
        pitchSemitones = -2f,
        reverbPreset = "hall",
    ),
    NIGHTCORE(
        id = "nightcore",
        label = "Nightcore",
        speed = 1.22f,
        pitchSemitones = 3f,
        reverbPreset = "off",
    );

    fun pitchFactor(): Float = 2.0.pow(pitchSemitones.toDouble() / 12.0).toFloat()

    fun matches(speed: Float, pitchSemitones: Float, reverbPreset: String): Boolean =
        abs(speed - this.speed) < 0.02f &&
            abs(pitchSemitones - this.pitchSemitones) < 0.5f &&
            reverbPreset == this.reverbPreset

    companion object {
        fun matching(speed: Float, pitchSemitones: Float, reverbPreset: String): VibePreset? =
            entries.firstOrNull { it.matches(speed, pitchSemitones, reverbPreset) }
    }
}
