package app.ytmdesk.android.catalog

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ExternalPlaylistToolsTest {

    @Test
    fun extractIdsAcrossPlatforms() {
        assertEquals(
            "37i9dQZF1DXcBWIGoYBM5M",
            ExternalPlaylistTools.extractSpotifyPlaylistId("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc"),
        )
        assertEquals(
            "19723756",
            ExternalPlaylistTools.extractDigitsAfter("https://music.163.com/#/playlist?id=19723756", listOf("id=", "/playlist/")),
        )
        assertEquals(
            "7890123456",
            ExternalPlaylistTools.extractDigitsAfter("https://y.qq.com/n/ryqq/playlist/7890123456", listOf("/playlist/", "id=", "disstid=")),
        )
        assertEquals(
            "PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI",
            ExternalPlaylistTools.extractYouTubePlaylistId("https://music.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI"),
        )
        assertEquals(
            "BQD1234567890abcdef1234567890",
            ExternalPlaylistTools.extractSpotifyEmbedToken("""{"accessToken":"BQD1234567890abcdef1234567890","isAnonymous":true}"""),
        )
        assertNull(ExternalPlaylistTools.extractSpotifyPlaylistId("https://open.spotify.com/track/123"))
    }

    @Test
    fun parsePlainTextTracklistHandlesSeparatorsAndNumbers() {
        val raw = """
            1. Blinding Lights - The Weeknd
            2) 夜曲 — 周杰伦
            3、Lemon – 米津玄師
            Solo Title Only
        """.trimIndent()
        val parsed = ExternalPlaylistTools.parsePlainTextTracklist(raw)
        assertEquals("文本导入", parsed.source)
        assertEquals(4, parsed.tracks.size)
        assertEquals(ExternalTrackItem("Blinding Lights", "The Weeknd"), parsed.tracks[0])
        assertEquals(ExternalTrackItem("夜曲", "周杰伦"), parsed.tracks[1])
        assertEquals(ExternalTrackItem("Lemon", "米津玄師"), parsed.tracks[2])
        assertEquals(ExternalTrackItem("Solo Title Only", ""), parsed.tracks[3])
    }

    @Test
    fun matchAndDiagnoseDetectsDuplicatesUnmatchedAndRegionHints() = runBlocking {
        val items = listOf(
            ExternalTrackItem("Blinding Lights", "The Weeknd"),
            ExternalTrackItem("Blinding Lights", "The Weeknd"), // duplicate
            ExternalTrackItem("Unknown Ghost Song", "Nobody"), // unmatched
            ExternalTrackItem("[Deleted video]", ""), // region/unavailable hint
            ExternalTrackItem("Direct YT Track", "Artist", videoId = "dQw4w9WgXcQ"),
        )
        val progressSteps = mutableListOf<Pair<Int, Int>>()
        val matched = ExternalPlaylistTools.matchTracks(
            items = items,
            search = { query ->
                if (query.contains("Blinding Lights")) {
                    listOf(
                        Track("abcdefghijk", "Blinding Lights (Cover)", "Other"),
                        Track("4NRXx6U8ABQ", "Blinding Lights", "The Weeknd"),
                    )
                } else emptyList()
            },
            onProgress = { done, total -> progressSteps += done to total },
        )
        assertEquals(5, matched.size)
        assertEquals("4NRXx6U8ABQ", matched[0].matched?.id)
        assertEquals(MatchStatus.UNMATCHED, matched[2].status)
        assertEquals(MatchStatus.REGION_HINT, matched[3].status)
        assertEquals("dQw4w9WgXcQ", matched[4].matched?.id)
        assertEquals(0 to 5, progressSteps.first())
        assertEquals(5 to 5, progressSteps.last())

        val report = ExternalPlaylistTools.diagnose(matched)
        assertEquals(5, report.totalCount)
        assertEquals(listOf(1), report.duplicateIndices)
        assertEquals(listOf(2), report.unmatchedIndices)
        assertEquals(listOf(3), report.regionHintIndices)
        assertEquals(2, report.cleanCount)

        val deduped = ExternalPlaylistTools.cleanTracks(matched, report, excludeDuplicates = true)
        assertEquals(listOf("4NRXx6U8ABQ", "dQw4w9WgXcQ"), deduped.map { it.id })

        val withDups = ExternalPlaylistTools.cleanTracks(matched, report, excludeDuplicates = false)
        assertEquals(3, withDups.size)
    }

    @Test
    fun localPlaylistStoreRoundTrip() = runBlocking {
        val tempFile = File.createTempFile("local_playlists_test", ".json")
        tempFile.delete()
        try {
            val store = LocalPlaylistStore(tempFile)
            assertTrue(store.list().isEmpty())
            val saved = store.save(
                name = "Road Trip",
                source = "Spotify",
                tracks = listOf(
                    Track("4NRXx6U8ABQ", "Blinding Lights", "The Weeknd"),
                    Track("dQw4w9WgXcQ", "Never Gonna Give You Up", "Rick Astley"),
                ),
            )
            assertTrue(saved.id.startsWith("localpl:"))
            assertNotNull(store.list().firstOrNull { it.id == saved.id })
            assertEquals(2, store.tracks(saved.id).size)

            val reloaded = LocalPlaylistStore(tempFile)
            assertEquals(1, reloaded.list().size)
            assertEquals("Road Trip", reloaded.list().first().name)
            assertEquals(2, reloaded.tracks(saved.id).size)

            assertTrue(reloaded.delete(saved.id))
            assertFalse(reloaded.delete(saved.id))
            assertTrue(reloaded.list().isEmpty())
        } finally {
            tempFile.delete()
        }
    }
}
