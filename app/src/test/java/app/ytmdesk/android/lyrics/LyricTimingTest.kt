package app.ytmdesk.android.lyrics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LyricTimingTest {

    @Test
    fun offsetClampsWithinFiveSecondsRange() {
        assertEquals(5_000, LyricTimingLogic.clampOffset(9_999))
        assertEquals(-5_000, LyricTimingLogic.clampOffset(-12_345))
        assertEquals(250, LyricTimingLogic.clampOffset(250))
        assertEquals(-500, LyricTimingLogic.adjustOffset(0, -500))
        assertEquals(5_000, LyricTimingLogic.adjustOffset(4_800, 500))
        assertEquals(-5_000, LyricTimingLogic.adjustOffset(-4_900, -500))
    }

    @Test
    fun effectivePositionAndFormatting() {
        assertEquals(12_500L, LyricTimingLogic.effectivePositionMs(12_000L, 500))
        assertEquals(0L, LyricTimingLogic.effectivePositionMs(200L, -500))
        assertEquals("+100 ms", LyricTimingLogic.formatOffsetMs(100))
        assertEquals("-500 ms", LyricTimingLogic.formatOffsetMs(-500))
        assertEquals("0 ms", LyricTimingLogic.formatOffsetMs(0))
    }

    @Test
    fun parseShiftStampAndFormatTimingLines() {
        val raw = """
            [ti:Sample]
            [00:10.50]First line
            [00:15.00]v2:Duet line
            Unstamped line
        """.trimIndent()
        val parsed = LyricTimingLogic.parseTimingLines(raw)
        assertEquals(3, parsed.size)
        assertEquals(10_500L, parsed[0].timeMs)
        assertEquals("", parsed[0].voice)
        assertEquals("First line", parsed[0].text)
        assertEquals(15_000L, parsed[1].timeMs)
        assertEquals("v2", parsed[1].voice)
        assertEquals("Duet line", parsed[1].text)
        assertNull(parsed[2].timeMs)

        val shifted = LyricTimingLogic.shiftLine(parsed, 0, -500L)
        assertEquals(10_000L, shifted[0].timeMs)

        val stamped = LyricTimingLogic.stampLine(shifted, 2, 21_340L)
        assertEquals(21_340L, stamped[2].timeMs)

        val formatted = LyricTimingLogic.formatTimingLines(stamped)
        assertEquals(
            "[00:10.00]First line\n[00:15.00]v2:Duet line\n[00:21.34]Unstamped line",
            formatted,
        )
    }

    @Test
    fun dailyBetterLyricsVerificationRules() {
        assertTrue(
            LyricTimingLogic.shouldAutoVerifyBetterLyrics(
                enabled = true,
                lastVerifiedDate = "",
                todayDate = "2026-12-27",
                isOnline = true,
            ),
        )
        assertTrue(
            LyricTimingLogic.shouldAutoVerifyBetterLyrics(
                enabled = true,
                lastVerifiedDate = "2026-12-26",
                todayDate = "2026-12-27",
                isOnline = true,
            ),
        )
        assertFalse(
            LyricTimingLogic.shouldAutoVerifyBetterLyrics(
                enabled = true,
                lastVerifiedDate = "2026-12-27",
                todayDate = "2026-12-27",
                isOnline = true,
            ),
        )
        assertFalse(
            LyricTimingLogic.shouldAutoVerifyBetterLyrics(
                enabled = false,
                lastVerifiedDate = "2026-12-20",
                todayDate = "2026-12-27",
                isOnline = true,
            ),
        )
        assertFalse(
            LyricTimingLogic.shouldAutoVerifyBetterLyrics(
                enabled = true,
                lastVerifiedDate = "2026-12-20",
                todayDate = "2026-12-27",
                isOnline = false,
            ),
        )
    }
}
