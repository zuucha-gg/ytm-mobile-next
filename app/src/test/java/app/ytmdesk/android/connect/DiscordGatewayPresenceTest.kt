package app.ytmdesk.android.connect

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DiscordGatewayPresenceTest {
    private val sampleTrack = DiscordTrackSnapshot(
        mediaId = "vid123",
        title = "Night Dancer",
        artist = "imase",
        album = "Bonsai",
        artworkUrl = "https://lh3.googleusercontent.com/cover.jpg",
        playing = true,
        positionMs = 30_000L,
        durationMs = 210_000L,
        playbackSpeed = 1f,
    )

    @Test
    fun `presence payload formats templates cover and timestamps`() {
        val now = 1_700_000_000_000L
        val opts = DiscordFormatOptions(
            line1 = "{title} - {artist}",
            line2 = "by {artist}",
            line3 = "Album: {album}",
            showCover = true,
            showProgress = true,
            hideDetails = false,
        )
        val payload = DiscordGatewayPresence.buildPresenceUpdatePayload(
            track = sampleTrack,
            options = opts,
            resolvedLargeImage = "external/abc123/https/lh3.googleusercontent.com/cover.jpg",
            nowEpochMs = now,
        )

        assertEquals(3, payload["op"]!!.jsonPrimitive.int)
        val d = payload["d"]!!.jsonObject
        assertEquals("online", d["status"]!!.jsonPrimitive.content)
        val activities = d["activities"]!!.jsonArray
        assertEquals(1, activities.size)

        val act = activities[0].jsonObject
        assertEquals(2, act["type"]!!.jsonPrimitive.int)
        assertEquals("YouTube Music", act["name"]!!.jsonPrimitive.content)
        assertEquals(DiscordGatewayPresence.APPLICATION_ID, act["application_id"]!!.jsonPrimitive.content)
        assertEquals("Night Dancer - imase", act["details"]!!.jsonPrimitive.content)
        assertEquals("by imase", act["state"]!!.jsonPrimitive.content)

        val assets = act["assets"]!!.jsonObject
        assertEquals(
            "mp:external/abc123/https/lh3.googleusercontent.com/cover.jpg",
            assets["large_image"]!!.jsonPrimitive.content,
        )
        assertEquals("Album: Bonsai", assets["large_text"]!!.jsonPrimitive.content)

        val timestamps = act["timestamps"]!!.jsonObject
        assertEquals(now - 30_000L, timestamps["start"]!!.jsonPrimitive.long)
        assertEquals(now + 180_000L, timestamps["end"]!!.jsonPrimitive.long)
    }

    @Test
    fun `timestamps scale with playback speed`() {
        val now = 1_700_000_100_000L
        val fastTrack = sampleTrack.copy(positionMs = 60_000L, durationMs = 180_000L, playbackSpeed = 2f)
        val act = DiscordGatewayPresence.buildActivityObject(
            track = fastTrack,
            options = DiscordFormatOptions(),
            resolvedLargeImage = null,
            nowEpochMs = now,
        )
        val timestamps = act["timestamps"]!!.jsonObject
        assertEquals(now - 30_000L, timestamps["start"]!!.jsonPrimitive.long)
        assertEquals(now + 60_000L, timestamps["end"]!!.jsonPrimitive.long)
    }

    @Test
    fun `hideDetails masks track metadata and omits cover and progress`() {
        val act = DiscordGatewayPresence.buildActivityObject(
            track = sampleTrack,
            options = DiscordFormatOptions(hideDetails = true, showCover = true, showProgress = true),
            resolvedLargeImage = "mp:external/xyz",
            nowEpochMs = 1_700_000_000_000L,
        )
        assertEquals("正在听歌", act["details"]!!.jsonPrimitive.content)
        assertEquals("YTM Desk Next", act["state"]!!.jsonPrimitive.content)
        assertFalse(act.containsKey("assets"))
        assertFalse(act.containsKey("timestamps"))
    }

    @Test
    fun `showCover and showProgress flags omit assets image and timestamps`() {
        val act = DiscordGatewayPresence.buildActivityObject(
            track = sampleTrack,
            options = DiscordFormatOptions(showCover = false, showProgress = false, line3 = ""),
            resolvedLargeImage = "mp:external/xyz",
            nowEpochMs = 1_700_000_000_000L,
        )
        assertFalse(act.containsKey("assets"))
        assertFalse(act.containsKey("timestamps"))
    }

    @Test
    fun `paused or null track clears activities`() {
        val pausedPayload = DiscordGatewayPresence.buildPresenceUpdatePayload(
            track = sampleTrack.copy(playing = false),
            options = DiscordFormatOptions(),
            resolvedLargeImage = "mp:external/xyz",
            nowEpochMs = 1_700_000_000_000L,
        )
        assertTrue(pausedPayload["d"]!!.jsonObject["activities"]!!.jsonArray.isEmpty())

        val nullPayload = DiscordGatewayPresence.buildPresenceUpdatePayload(
            track = null,
            options = DiscordFormatOptions(),
            resolvedLargeImage = null,
            nowEpochMs = 1_700_000_000_000L,
        )
        assertTrue(nullPayload["d"]!!.jsonObject["activities"]!!.jsonArray.isEmpty())
    }

    @Test
    fun `external asset path formatting and json parsing`() {
        assertEquals(
            "mp:external/hash/https/img.example.com/a.jpg",
            DiscordGatewayPresence.formatExternalAssetPath("external/hash/https/img.example.com/a.jpg"),
        )
        assertEquals(
            "mp:external/hash/https/img.example.com/a.jpg",
            DiscordGatewayPresence.formatExternalAssetPath("mp:external/hash/https/img.example.com/a.jpg"),
        )
        assertNull(DiscordGatewayPresence.formatExternalAssetPath("   "))
        assertNull(DiscordGatewayPresence.formatExternalAssetPath(null))

        val jsonResp = """[{"url":"https://a.com/1.jpg","external_asset_path":"external/999/https/a.com/1.jpg"}]"""
        assertEquals(
            "mp:external/999/https/a.com/1.jpg",
            DiscordGatewayPresence.parseExternalAssetPath(jsonResp),
        )
        assertNull(DiscordGatewayPresence.parseExternalAssetPath("[]"))
        assertNull(DiscordGatewayPresence.parseExternalAssetPath("invalid"))
    }

    @Test
    fun `token sanitization and gateway control payloads`() {
        assertEquals(
            "mfa.abcdefghijklmnopqrstuvwxyz123456",
            DiscordGatewayPresence.sanitizeToken("  \"mfa.abcdefghijklmnopqrstuvwxyz123456\"  "),
        )
        assertNull(DiscordGatewayPresence.sanitizeToken("short"))
        assertNull(DiscordGatewayPresence.sanitizeToken("token with spaces 12345678901234567890"))

        val hbNull = DiscordGatewayPresence.buildHeartbeatPayload(null)
        assertEquals(1, hbNull["op"]!!.jsonPrimitive.int)
        assertEquals(JsonNull, hbNull["d"])

        val hbSeq = DiscordGatewayPresence.buildHeartbeatPayload(42L)
        assertEquals(42L, hbSeq["d"]!!.jsonPrimitive.long)

        val identify = DiscordGatewayPresence.buildIdentifyPayload("tok_test_12345678901234567890")
        assertEquals(2, identify["op"]!!.jsonPrimitive.int)
        assertEquals("tok_test_12345678901234567890", identify["d"]!!.jsonObject["token"]!!.jsonPrimitive.contentOrNull)
    }
}
