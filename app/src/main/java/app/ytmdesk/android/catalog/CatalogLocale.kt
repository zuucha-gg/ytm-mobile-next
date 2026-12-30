package app.ytmdesk.android.catalog

import app.ytmdesk.android.core.Diagnostics
import app.ytmdesk.android.core.YouTubeHttpDiagnostics
import com.metrolist.innertubex.models.YouTubeLocale
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Interceptor
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.Buffer
import java.util.Locale

private const val defaultCatalogLanguage = "en-US"
private const val defaultCatalogRegion = "US"
private val catalogCountries = Locale.getISOCountries().toSet()
// YouTube Music InnerTube browse rejects these regions with HTTP 400 INVALID_ARGUMENT.
private val unsupportedCatalogRegions = setOf("CN", "KP", "IR", "SY", "CU", "RU")

internal fun catalogLocale(deviceLocale: YouTubeLocale): YouTubeLocale {
    val deviceLanguage = Locale.forLanguageTag(deviceLocale.hl.replace('_', '-'))
    val rawRegion = deviceLocale.gl.uppercase(Locale.ROOT).takeIf { it in catalogCountries }
        ?: deviceLanguage.country.takeIf { it in catalogCountries } ?: defaultCatalogRegion
    val region = if (rawRegion in unsupportedCatalogRegions) defaultCatalogRegion else rawRegion
    val language = when (deviceLanguage.language) {
        "zh" -> when (deviceLanguage.script) {
            "Hant" -> "zh-TW"
            "Hans" -> "zh-CN"
            else -> if (rawRegion in setOf("TW", "HK", "MO")) "zh-TW" else "zh-CN"
        }
        "ja", "ko", "ms" -> deviceLanguage.language
        else -> defaultCatalogLanguage
    }
    return YouTubeLocale(gl = region, hl = language)
}

internal object CatalogLocaleFallback : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val response = chain.proceed(request)
        if (response.code != 400 || request.method != "POST" ||
            !request.url.isHttps || request.url.host != "music.youtube.com" ||
            request.url.encodedPath !in readPaths || response.request.url != request.url
        ) return response

        val error = YouTubeHttpDiagnostics.summarize(response)
        if (error.status != "INVALID_ARGUMENT" ||
            error.reason !in setOf(null, "badRequest", "invalidArgument", "invalidParameter")
        ) return response

        val retry = englishRequest(request) ?: return response
        response.close()
        val operation = request.url.pathSegments.last()
        Diagnostics.record("catalog.client.locale_retry", operation = operation)
        return chain.proceed(retry).also {
            if (it.isSuccessful) Diagnostics.record("catalog.client.locale_retry_ok", operation = operation)
        }
    }

    private fun englishRequest(request: Request): Request? {
        val body = request.body ?: return null
        val type = body.contentType() ?: return null
        if (type.subtype != "json" || body.isOneShot() || body.isDuplex()) return null
        val payload = runCatching {
            if (body.contentLength() !in 1L..64_000L) return null
            val buffer = Buffer()
            body.writeTo(buffer)
            Json.parseToJsonElement(buffer.readUtf8()) as? JsonObject
        }.getOrNull() ?: return null
        val context = payload["context"] as? JsonObject ?: return null
        val client = context["client"] as? JsonObject ?: return null
        val language = (client["hl"] as? JsonPrimitive)?.content ?: return null
        val region = (client["gl"] as? JsonPrimitive)?.content?.uppercase(Locale.ROOT)
        val needsRegionFallback = region != null && region in unsupportedCatalogRegions
        val needsLanguageFallback = language != defaultCatalogLanguage
        if (!needsLanguageFallback && !needsRegionFallback) return null
        val updatedClient = buildMap {
            putAll(client)
            if (needsLanguageFallback) put("hl", JsonPrimitive(defaultCatalogLanguage))
            if (needsRegionFallback) put("gl", JsonPrimitive(defaultCatalogRegion))
        }
        val englishContext = JsonObject(context + ("client" to JsonObject(updatedClient)))
        val englishPayload = JsonObject(payload + ("context" to englishContext))
        val builder = request.newBuilder()
        if (needsLanguageFallback) {
            builder.header("Accept-Language", defaultCatalogLanguage)
        }
        return builder
            .post(englishPayload.toString().toRequestBody(type))
            .build()
    }

    private val readPaths = setOf("/youtubei/v1/browse", "/youtubei/v1/search", "/youtubei/v1/next",
        "/youtubei/v1/music/get_search_suggestions")
}
