package app.ytmdesk.android.lyrics

import java.util.Locale

internal data class TimingLine(
    val timeMs: Long?,
    val voice: String = "",
    val text: String,
)

internal object LyricTimingLogic {
    const val MIN_OFFSET_MS = -5_000
    const val MAX_OFFSET_MS = 5_000

    private val lrcLineRegex = Regex("^\\[(\\d{1,3}):(\\d{2})(?:[.:](\\d{1,3}))?](.*)$")
    private val metadataTagRegex = Regex("^\\[(ti|ar|al|offset|by|re|ve):.*]$", RegexOption.IGNORE_CASE)

    fun clampOffset(ms: Int): Int = ms.coerceIn(MIN_OFFSET_MS, MAX_OFFSET_MS)

    fun adjustOffset(currentMs: Int, deltaMs: Int): Int = clampOffset(currentMs + deltaMs)

    fun effectivePositionMs(positionMs: Long, offsetMs: Int): Long = (positionMs + offsetMs).coerceAtLeast(0L)

    fun formatOffsetMs(ms: Int): String = when {
        ms > 0 -> "+$ms ms"
        ms < 0 -> "$ms ms"
        else -> "0 ms"
    }

    fun parseTimingLines(raw: String): List<TimingLine> =
        raw.lines()
            .filter { it.isNotBlank() && !metadataTagRegex.matches(it.trim()) }
            .map { ln ->
                val m = lrcLineRegex.matchEntire(ln.trim())
                if (m != null) {
                    val ms = m.groupValues[1].toLong() * 60_000L +
                        m.groupValues[2].toLong() * 1_000L +
                        m.groupValues[3].padEnd(3, '0').take(3).toLong()
                    var body = m.groupValues[4].trim()
                    var voice = ""
                    when {
                        body.startsWith("v2:", ignoreCase = true) -> {
                            voice = "v2"
                            body = body.substring(3).trim()
                        }
                        body.startsWith("bg:", ignoreCase = true) -> {
                            voice = "bg"
                            body = body.substring(3).trim()
                        }
                    }
                    TimingLine(ms, voice, body)
                } else {
                    TimingLine(null, "", ln.trim())
                }
            }

    fun shiftLine(lines: List<TimingLine>, index: Int, deltaMs: Long, fallbackMs: Long = 0L): List<TimingLine> {
        if (index !in lines.indices) return lines
        return lines.toMutableList().also { list ->
            val item = list[index]
            val nextTime = ((item.timeMs ?: fallbackMs) + deltaMs).coerceAtLeast(0L)
            list[index] = item.copy(timeMs = nextTime)
        }
    }

    fun stampLine(lines: List<TimingLine>, index: Int, positionMs: Long): List<TimingLine> {
        if (index !in lines.indices) return lines
        return lines.toMutableList().also { list ->
            list[index] = list[index].copy(timeMs = positionMs.coerceAtLeast(0L))
        }
    }

    fun formatTimingLines(lines: List<TimingLine>): String = lines.joinToString("\n") { item ->
        val ms = (item.timeMs ?: 0L).coerceAtLeast(0L)
        val stamp = String.format(Locale.US, "[%02d:%02d.%02d]", ms / 60_000, (ms % 60_000) / 1000, (ms % 1000) / 10)
        val prefix = if (item.voice.isNotBlank()) "${item.voice}:" else ""
        "$stamp$prefix${item.text}"
    }

    fun shouldAutoVerifyBetterLyrics(
        enabled: Boolean,
        lastVerifiedDate: String,
        todayDate: String,
        isOnline: Boolean,
    ): Boolean {
        if (!enabled || !isOnline || todayDate.isBlank()) return false
        return lastVerifiedDate.trim() != todayDate.trim()
    }
}
