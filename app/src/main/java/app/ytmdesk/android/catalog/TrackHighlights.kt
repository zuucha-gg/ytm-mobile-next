package app.ytmdesk.android.catalog

import app.ytmdesk.android.core.awaitResponse
import app.ytmdesk.android.core.readLimited
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

data class TrackHighlight(
    val seconds: Double,
    val isHeatmapPeak: Boolean,
)

/**
 * Extracts the peak "Best Part" (most-replayed / chorus) timestamp from YouTube
 * `heatMarkerRenderer` (and `macroMarkersListEntity` heatMarkers) data, with
 * an in-memory cache and a ~32% duration chorus fallback when heatmap data is absent.
 */
object TrackHighlights {
    private const val MAX_CACHE_ENTRIES = 200
    internal const val FALLBACK_RATIO = 0.32

    private val cache = object : LinkedHashMap<String, Double>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Double>?): Boolean =
            size > MAX_CACHE_ENTRIES
    }

    fun getCached(videoId: String): Double? = synchronized(cache) { cache[videoId] }

    internal fun putCached(videoId: String, seconds: Double) {
        synchronized(cache) { cache[videoId] = seconds }
    }

    internal fun clearCache() {
        synchronized(cache) { cache.clear() }
    }

    fun fallbackChorusSeconds(durationMs: Long): Double {
        if (durationMs <= 0L) return 0.0
        return (durationMs.toDouble() * FALLBACK_RATIO) / 1000.0
    }

    /**
     * Parses YouTube watch/next JSON for `heatMarkerRenderer` entries
     * (`timeRangeStartMillis` + `heatMarkerIntensityScoreNormalized`) or
     * `macroMarkersListEntity` markers (`startMillis` + `intensityScoreNormalized`)
     * and returns the peak start timestamp in seconds, or null if none found.
     */
    fun parseBestPartSeconds(jsonText: String): Double? {
        if (jsonText.isBlank()) return null
        val root = runCatching { Json.parseToJsonElement(jsonText) }.getOrNull() ?: return null
        var bestScore = Double.NEGATIVE_INFINITY
        var bestStartMillis = -1L

        fun consider(startMillis: Long?, score: Double?) {
            if (startMillis == null || startMillis < 0L || score == null || score.isNaN()) return
            if (score > bestScore) {
                bestScore = score
                bestStartMillis = startMillis
            }
        }

        fun JsonObject.longField(name: String): Long? =
            this[name]?.jsonPrimitive?.contentOrNull?.toDoubleOrNull()?.toLong()

        fun JsonObject.doubleField(name: String): Double? =
            this[name]?.jsonPrimitive?.contentOrNull?.toDoubleOrNull()

        fun walk(element: JsonElement) {
            when (element) {
                is JsonObject -> {
                    element["heatMarkerRenderer"]?.let { marker ->
                        if (marker is JsonObject) {
                            val startMs = marker.longField("timeRangeStartMillis")
                                ?: marker.longField("startMillis")
                            val score = marker.doubleField("heatMarkerIntensityScoreNormalized")
                                ?: marker.doubleField("intensityScoreNormalized")
                            consider(startMs, score)
                        }
                    }
                    // Newer entityBatchUpdate heatmap format:
                    // markersList.markerType == "MARKER_TYPE_HEATMAP" -> markers[]
                    val markerType = element["markerType"]?.jsonPrimitive?.contentOrNull
                    if (markerType == "MARKER_TYPE_HEATMAP") {
                        element["markers"]?.let { arr ->
                            if (arr is JsonArray) {
                                arr.forEach { item ->
                                    if (item is JsonObject) {
                                        val startMs = item.longField("startMillis")
                                            ?: item.longField("timeRangeStartMillis")
                                        val score = item.doubleField("intensityScoreNormalized")
                                            ?: item.doubleField("heatMarkerIntensityScoreNormalized")
                                        consider(startMs, score)
                                    }
                                }
                            }
                        }
                    }
                    element.values.forEach(::walk)
                }
                is JsonArray -> element.forEach(::walk)
                else -> Unit
            }
        }

        walk(root)
        return if (bestStartMillis >= 0L && bestScore > Double.NEGATIVE_INFINITY) {
            bestStartMillis / 1000.0
        } else {
            null
        }
    }

    suspend fun fetchBestPartSeconds(
        videoId: String,
        durationMs: Long = 0L,
        httpClient: OkHttpClient,
        hl: String = "en",
        gl: String = "US",
    ): Double? = fetchHighlight(videoId, durationMs, httpClient, hl, gl)?.seconds

    suspend fun fetchHighlight(
        videoId: String,
        durationMs: Long = 0L,
        httpClient: OkHttpClient,
        hl: String = "en",
        gl: String = "US",
    ): TrackHighlight? {
        getCached(videoId)?.let { return TrackHighlight(it, isHeatmapPeak = true) }

        if (videoId.matches(Regex("[A-Za-z0-9_-]{11}"))) {
            val peak = withContext(Dispatchers.IO) {
                runCatching {
                    val payload = buildJsonObject {
                        put("videoId", videoId)
                        putJsonObject("context") {
                            putJsonObject("client") {
                                put("clientName", "WEB")
                                put("clientVersion", "2.20250101.00.00")
                                put("hl", hl)
                                put("gl", gl)
                            }
                        }
                    }.toString()
                    val req = Request.Builder()
                        .url("https://www.youtube.com/youtubei/v1/next")
                        .post(payload.toRequestBody("application/json".toMediaType()))
                        .build()
                    httpClient.newCall(req).awaitResponse().use { res ->
                        if (!res.isSuccessful) return@use null
                        val body = res.body?.byteStream()?.readLimited(6_000_000)?.toString(Charsets.UTF_8)
                            ?: return@use null
                        parseBestPartSeconds(body)
                    }
                }.getOrNull()
            }
            if (peak != null) {
                putCached(videoId, peak)
                return TrackHighlight(peak, isHeatmapPeak = true)
            }
        }

        if (durationMs > 0L) {
            return TrackHighlight(fallbackChorusSeconds(durationMs), isHeatmapPeak = false)
        }
        return null
    }
}
