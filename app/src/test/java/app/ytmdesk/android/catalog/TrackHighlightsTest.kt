package app.ytmdesk.android.catalog

import app.ytmdesk.android.connect.ListenTogetherProtocol
import app.ytmdesk.android.connect.LtQuickReaction
import app.ytmdesk.android.playback.AudioQuality
import app.ytmdesk.android.playback.VibePreset
import app.ytmdesk.android.playback.formatAudioGlassBadge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class TrackHighlightsTest {

    @Before
    fun setUp() {
        TrackHighlights.clearCache()
    }

    @Test
    fun `parseBestPartSeconds extracts peak heatMarkerRenderer timestamp`() {
        val sampleJson = """
            {
              "frameworkUpdates": {
                "entityBatchUpdate": {
                  "mutations": [
                    {
                      "payload": {
                        "markers": [
                          {
                            "heatMarkerRenderer": {
                              "timeRangeStartMillis": "15000",
                              "markerDurationMillis": "5000",
                              "heatMarkerIntensityScoreNormalized": 0.24
                            }
                          },
                          {
                            "heatMarkerRenderer": {
                              "timeRangeStartMillis": "68500",
                              "markerDurationMillis": "5000",
                              "heatMarkerIntensityScoreNormalized": 0.98
                            }
                          },
                          {
                            "heatMarkerRenderer": {
                              "timeRangeStartMillis": "142000",
                              "markerDurationMillis": "5000",
                              "heatMarkerIntensityScoreNormalized": 0.61
                            }
                          }
                        ]
                      }
                    }
                  ]
                }
              }
            }
        """.trimIndent()

        val peak = TrackHighlights.parseBestPartSeconds(sampleJson)
        assertEquals(68.5, peak!!, 0.001)
    }

    @Test
    fun `parseBestPartSeconds supports MARKER_TYPE_HEATMAP markers list`() {
        val sampleJson = """
            {
              "markersList": {
                "markerType": "MARKER_TYPE_HEATMAP",
                "markers": [
                  { "startMillis": "10000", "intensityScoreNormalized": 0.35 },
                  { "startMillis": "84000", "intensityScoreNormalized": 1.0 },
                  { "startMillis": "120000", "intensityScoreNormalized": 0.50 }
                ]
              }
            }
        """.trimIndent()

        val peak = TrackHighlights.parseBestPartSeconds(sampleJson)
        assertEquals(84.0, peak!!, 0.001)
    }

    @Test
    fun `parseBestPartSeconds returns null when heatmap absent and fallback is 32 percent`() {
        assertNull(TrackHighlights.parseBestPartSeconds("""{"contents": {}}"""))
        assertNull(TrackHighlights.parseBestPartSeconds(""))
        assertEquals(64.0, TrackHighlights.fallbackChorusSeconds(200_000L), 0.001)
        assertEquals(0.0, TrackHighlights.fallbackChorusSeconds(0L), 0.001)
    }

    @Test
    fun `in memory cache stores and returns cached peak seconds`() {
        assertNull(TrackHighlights.getCached("dQw4w9WgXcQ"))
        TrackHighlights.putCached("dQw4w9WgXcQ", 43.2)
        assertEquals(43.2, TrackHighlights.getCached("dQw4w9WgXcQ")!!, 0.001)
    }

    @Test
    fun `vibe presets match expected speed pitch and reverb values`() {
        assertEquals(0.85f, VibePreset.SLOWED_REVERB.speed, 0.001f)
        assertEquals(-2f, VibePreset.SLOWED_REVERB.pitchSemitones, 0.001f)
        assertEquals(0.89f, VibePreset.SLOWED_REVERB.pitchFactor(), 0.01f)
        assertEquals("hall", VibePreset.SLOWED_REVERB.reverbPreset)

        assertEquals(1.22f, VibePreset.NIGHTCORE.speed, 0.001f)
        assertEquals(3f, VibePreset.NIGHTCORE.pitchSemitones, 0.001f)
        assertEquals(1.19f, VibePreset.NIGHTCORE.pitchFactor(), 0.01f)
        assertEquals("off", VibePreset.NIGHTCORE.reverbPreset)

        assertEquals(1.0f, VibePreset.NORMAL.speed, 0.001f)
        assertEquals(0f, VibePreset.NORMAL.pitchSemitones, 0.001f)
        assertEquals(1.0f, VibePreset.NORMAL.pitchFactor(), 0.001f)
        assertEquals("off", VibePreset.NORMAL.reverbPreset)

        assertEquals(VibePreset.SLOWED_REVERB, VibePreset.matching(0.85f, -2f, "hall"))
        assertEquals(VibePreset.NIGHTCORE, VibePreset.matching(1.22f, 3f, "off"))
        assertEquals(VibePreset.NORMAL, VibePreset.matching(1.0f, 0f, "off"))
        assertNull(VibePreset.matching(1.5f, 0f, "room"))
    }

    @Test
    fun `audio format glass badge formats codecs bitrates local and offline`() {
        val opus = AudioQuality("abc12345678", "opus", 160_000, 48000, 2)
        val aac = AudioQuality("abc12345678", "mp4a.40.2", 256_000, 44100, 2)

        assertEquals("OPUS · 160k", formatAudioGlassBadge(opus, "abc12345678", isOfflineCached = false))
        assertEquals("AAC · 256k", formatAudioGlassBadge(aac, "abc12345678", isOfflineCached = false))
        assertEquals("OPUS · 160k · OFFLINE", formatAudioGlassBadge(opus, "abc12345678", isOfflineCached = true))
        assertEquals("LOCAL", formatAudioGlassBadge(null, "local:42", isOfflineCached = false))
        assertEquals("OFFLINE", formatAudioGlassBadge(null, "abc12345678", isOfflineCached = true))
    }

    @Test
    fun `listen together chat and reaction proto3 roundtrip`() {
        val chatBytes = ListenTogetherProtocol.encodeChat("m1", "u1", "Alice", "This chorus hits!", 1700000000000L)
        val chat = ListenTogetherProtocol.decodeChat(chatBytes)
        assertEquals("m1", chat.id)
        assertEquals("u1", chat.userId)
        assertEquals("Alice", chat.username)
        assertEquals("This chorus hits!", chat.text)
        assertEquals(1700000000000L, chat.timestampMs)

        val reactBytes = ListenTogetherProtocol.encodeReaction("r1", "u2", "Bob", LtQuickReaction.FIRE.key, 1700000001000L)
        val react = ListenTogetherProtocol.decodeReaction(reactBytes)
        assertEquals("r1", react.id)
        assertEquals("u2", react.userId)
        assertEquals("Bob", react.username)
        assertEquals("fire", react.reactionKey)
        assertTrue(LtQuickReaction.fromKey(react.reactionKey) == LtQuickReaction.FIRE)
    }
}
