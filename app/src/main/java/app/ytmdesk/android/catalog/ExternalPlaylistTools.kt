package app.ytmdesk.android.catalog

import app.ytmdesk.android.core.ProxyConfig
import app.ytmdesk.android.core.awaitResponse
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit

internal data class ExternalTrackItem(
    val title: String,
    val artist: String,
    val videoId: String? = null,
)

internal data class ExternalPlaylistResult(
    val source: String,
    val name: String,
    val tracks: List<ExternalTrackItem>,
)

internal enum class MatchStatus {
    MATCHED,
    UNMATCHED,
    REGION_HINT,
}

internal data class MatchedTrackResult(
    val source: ExternalTrackItem,
    val matched: Track?,
    val status: MatchStatus,
)

internal data class PlaylistDiagReport(
    val duplicateIndices: List<Int>,
    val unmatchedIndices: List<Int>,
    val regionHintIndices: List<Int>,
    val cleanCount: Int,
    val totalCount: Int,
)

internal data class LocalPlaylist(
    val id: String,
    val name: String,
    val source: String,
    val createdAtMs: Long,
    val tracks: List<Track>,
) {
    fun toCollection(): MusicCollection = MusicCollection(
        id = id,
        title = name,
        subtitle = "$source · ${tracks.size} 首",
        artwork = tracks.firstOrNull { it.artwork.isNotBlank() }?.artwork.orEmpty(),
        artist = source,
    )
}

internal class LocalPlaylistStore(private val file: File) {
    private val lock = Mutex()
    @Volatile
    private var cached: List<LocalPlaylist>? = null

    suspend fun list(): List<LocalPlaylist> = withContext(Dispatchers.IO) {
        cached?.let { return@withContext it }
        lock.withLock {
            cached ?: readFromFile().also { cached = it }
        }
    }

    suspend fun listAsCollections(): List<MusicCollection> = list().map { it.toCollection() }

    suspend fun tracks(playlistId: String): List<Track> =
        list().firstOrNull { it.id == playlistId }?.tracks.orEmpty()

    suspend fun save(name: String, source: String, tracks: List<Track>): LocalPlaylist = withContext(Dispatchers.IO) {
        val cleanName = name.trim().ifBlank { "导入歌单" }
        val entry = LocalPlaylist(
            id = "localpl:${UUID.randomUUID().toString().replace("-", "").take(12)}",
            name = cleanName,
            source = source.ifBlank { "本地歌单" },
            createdAtMs = System.currentTimeMillis(),
            tracks = tracks.distinctBy { it.id },
        )
        lock.withLock {
            val current = cached ?: readFromFile()
            val updated = listOf(entry) + current.take(99)
            writeAtomically(updated)
            cached = updated
        }
        entry
    }

    suspend fun delete(playlistId: String): Boolean = withContext(Dispatchers.IO) {
        lock.withLock {
            val current = cached ?: readFromFile()
            val updated = current.filterNot { it.id == playlistId }
            if (updated.size == current.size) return@withLock false
            writeAtomically(updated)
            cached = updated
            true
        }
    }

    private fun readFromFile(): List<LocalPlaylist> {
        if (!file.isFile || file.length() !in 1..8_000_000L) return emptyList()
        return runCatching {
            val root = Json.parseToJsonElement(file.readText(Charsets.UTF_8)).jsonObject
            root["playlists"]?.jsonArray.orEmpty().mapNotNull { el ->
                val obj = el as? JsonObject ?: return@mapNotNull null
                val id = obj["id"]?.jsonPrimitive?.contentOrNull?.takeIf { it.startsWith("localpl:") } ?: return@mapNotNull null
                val name = obj["name"]?.jsonPrimitive?.contentOrNull.orEmpty().ifBlank { "导入歌单" }
                val source = obj["source"]?.jsonPrimitive?.contentOrNull.orEmpty().ifBlank { "本地歌单" }
                val createdAtMs = obj["createdAtMs"]?.jsonPrimitive?.longOrNull ?: 0L
                val tracks = (obj["tracks"] as? JsonArray).orEmpty().mapNotNull { t ->
                    val tObj = t as? JsonObject ?: return@mapNotNull null
                    val tid = tObj["id"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
                    Track(
                        id = tid,
                        title = tObj["title"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                        artist = tObj["artist"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                        artwork = tObj["artwork"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                    )
                }
                LocalPlaylist(id, name, source, createdAtMs, tracks)
            }
        }.getOrDefault(emptyList())
    }

    private fun writeAtomically(playlists: List<LocalPlaylist>) {
        val parent = file.parentFile
        if (parent != null && !parent.exists()) parent.mkdirs()
        val encoded = buildJsonObject {
            put("version", 1)
            putJsonArray("playlists") {
                playlists.forEach { pl ->
                    addJsonObject {
                        put("id", pl.id)
                        put("name", pl.name)
                        put("source", pl.source)
                        put("createdAtMs", pl.createdAtMs)
                        putJsonArray("tracks") {
                            pl.tracks.forEach { tr ->
                                addJsonObject {
                                    put("id", tr.id)
                                    put("title", tr.title)
                                    put("artist", tr.artist)
                                    put("artwork", tr.artwork)
                                }
                            }
                        }
                    }
                }
            }
        }.toString().toByteArray(Charsets.UTF_8)
        val tmp = File(parent, "${file.name}.tmp")
        try {
            tmp.outputStream().use { out ->
                out.write(encoded)
                out.fd.sync()
            }
            if (file.exists() && !tmp.renameTo(file)) {
                file.writeBytes(encoded)
                tmp.delete()
            } else if (!file.exists() && !tmp.renameTo(file)) {
                throw IOException("Failed to write local playlists")
            }
        } catch (e: Exception) {
            tmp.delete()
            throw e
        }
    }
}

internal object ExternalPlaylistTools {
    const val MAX_IMPORT_TRACKS = 1000
    private val validVideoIdRegex = Regex("^[A-Za-z0-9_-]{11}$")
    private val numberedPrefixRegex = Regex("^\\s*\\d{1,4}(?:[.)]\\s+|、\\s*)")
    private val regionHintRegex = Regex(
        "\\[?(deleted|private)\\s+video]?|video\\s+unavailable|not\\s+available\\s+in\\s+your\\s+country|region[\\s_-]*(block|restrict)|版权|下架|仅限.*地区|unavailable",
        RegexOption.IGNORE_CASE,
    )
    private const val BROWSER_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64)"
    private val jsonMediaType = "application/json; charset=utf-8".toMediaType()

    private val httpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .proxySelector(ProxyConfig.selector)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .followRedirects(true)
            .build()
    }

    fun isValidVideoId(id: String): Boolean = validVideoIdRegex.matches(id)

    fun hasRegionOrUnavailableHint(title: String, artist: String = ""): Boolean {
        val combined = "$title $artist".trim()
        if (combined.isEmpty()) return true
        return regionHintRegex.containsMatchIn(combined)
    }

    fun extractDigitsAfter(input: String, keys: List<String>): String? {
        for (key in keys) {
            val pos = input.indexOf(key)
            if (pos >= 0) {
                val rest = input.substring(pos + key.length)
                val digits = rest.takeWhile { it in '0'..'9' }
                if (digits.length >= 4) return digits
            }
        }
        return null
    }

    fun extractSpotifyPlaylistId(url: String): String? {
        val pos = url.indexOf("/playlist/")
        if (pos < 0) return null
        val rest = url.substring(pos + "/playlist/".length)
        val id = rest.takeWhile { it.isLetterOrDigit() }
        return id.takeIf { it.length >= 10 }
    }

    fun extractYouTubePlaylistId(url: String): String? {
        val match = Regex("[?&]list=([A-Za-z0-9_-]{10,})").find(url) ?: return null
        return match.groupValues[1]
    }

    fun extractSpotifyEmbedToken(html: String): String? {
        val key = "\"accessToken\":\""
        val start = html.indexOf(key).takeIf { it >= 0 }?.plus(key.length) ?: return null
        val end = html.indexOf('"', start).takeIf { it > start } ?: return null
        val token = html.substring(start, end).trim()
        return token.takeIf { it.length >= 20 }
    }

    fun parsePlainTextTracklist(raw: String): ExternalPlaylistResult {
        val tracks = mutableListOf<ExternalTrackItem>()
        for (line in raw.lineSequence()) {
            val cleaned = line.trim().replace(numberedPrefixRegex, "").trim()
            if (cleaned.isEmpty()) continue
            val sep = listOf(" - ", " — ", " – ", "\t").firstOrNull { it in cleaned }
            if (sep != null) {
                val idx = cleaned.indexOf(sep)
                val title = cleaned.substring(0, idx).trim()
                val artist = cleaned.substring(idx + sep.length).trim()
                if (title.isNotEmpty()) {
                    tracks += ExternalTrackItem(title = title, artist = artist)
                }
            } else {
                tracks += ExternalTrackItem(title = cleaned, artist = "")
            }
            if (tracks.size >= MAX_IMPORT_TRACKS) break
        }
        if (tracks.isEmpty()) {
            throw IllegalArgumentException("请输入歌单链接或纯文本曲目列表")
        }
        return ExternalPlaylistResult(source = "文本导入", name = "导入歌单", tracks = tracks)
    }

    suspend fun parseExternalPlaylist(input: String, gateway: YouTubeGateway? = null): ExternalPlaylistResult {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) throw IllegalArgumentException("请输入歌单链接或纯文本曲目列表")
        val lower = trimmed.lowercase(Locale.ROOT)
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            return parsePlainTextTracklist(trimmed)
        }
        if (lower.contains("music.163.com") || lower.contains("163cn.tv")) {
            val id = extractDigitsAfter(trimmed, listOf("id=", "/playlist/"))
                ?: throw IllegalArgumentException("未能在链接中找到网易云歌单 ID")
            return fetchNetease(id)
        }
        if (lower.contains("y.qq.com") || lower.contains("qq.com")) {
            val id = extractDigitsAfter(trimmed, listOf("/playlist/", "id=", "disstid="))
                ?: throw IllegalArgumentException("未能在链接中找到 QQ 音乐歌单 ID")
            return fetchQQMusic(id)
        }
        if (lower.contains("spotify.com")) {
            val id = extractSpotifyPlaylistId(trimmed)
                ?: throw IllegalArgumentException("未能在链接中找到 Spotify 歌单 ID")
            return fetchSpotify(id)
        }
        if (lower.contains("music.apple.com")) {
            return fetchAppleMusic(trimmed)
        }
        if (lower.contains("youtube.com") || lower.contains("youtu.be")) {
            val listId = extractYouTubePlaylistId(trimmed)
                ?: throw IllegalArgumentException("未能在链接中找到 YouTube 歌单 ID")
            val gw = gateway ?: throw IllegalStateException("无法访问 YouTube 服务")
            return fetchYouTubePlaylist(gw, listId)
        }
        throw IllegalArgumentException("暂不支持该链接平台，支持 Spotify / 网易云 / QQ 音乐 / Apple Music / YouTube 或粘贴「歌名 - 歌手」文本")
    }

    private suspend fun fetchYouTubePlaylist(gateway: YouTubeGateway, listId: String): ExternalPlaylistResult =
        withContext(Dispatchers.IO) {
            val browseId = if (listId.startsWith("VL")) listId else "VL$listId"
            val col = MusicCollection(id = browseId, title = "YouTube 歌单", subtitle = "", artwork = "")
            val allTracks = mutableListOf<ExternalTrackItem>()
            var token: String? = null
            var pages = 0
            while (pages < 10 && allTracks.size < MAX_IMPORT_TRACKS) {
                currentCoroutineContext().ensureActive()
                val page = gateway.collection(col, token)
                page.tracks.forEach { t ->
                    if (allTracks.size < MAX_IMPORT_TRACKS) {
                        allTracks += ExternalTrackItem(title = t.title, artist = t.artist, videoId = t.id)
                    }
                }
                token = page.continuation?.takeUnless { it == token }
                pages++
                if (token == null) break
            }
            if (allTracks.isEmpty()) throw IllegalStateException("YouTube 歌单为空或不可公开访问")
            ExternalPlaylistResult(source = "YouTube Music", name = "YouTube 歌单", tracks = allTracks)
        }

    private suspend fun fetchNetease(id: String): ExternalPlaylistResult = withContext(Dispatchers.IO) {
        val urls = listOf(
            "https://music.163.com/api/v6/playlist/detail?id=$id&n=1000",
            "https://music.163.com/api/playlist/detail?id=$id",
        )
        for (url in urls) {
            currentCoroutineContext().ensureActive()
            val req = Request.Builder()
                .url(url)
                .header("User-Agent", BROWSER_UA)
                .header("Referer", "https://music.163.com/")
                .build()
            val parsed = runCatching {
                httpClient.newCall(req).awaitResponse().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val body = resp.body.string()
                    val root = Json.parseToJsonElement(body).jsonObject
                    val pl = (root["playlist"] as? JsonObject) ?: (root["result"] as? JsonObject) ?: return@use null
                    val name = pl["name"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: "网易云歌单"
                    val tracks = (pl["tracks"] as? JsonArray).orEmpty().take(MAX_IMPORT_TRACKS).mapNotNull { el ->
                        val row = el as? JsonObject ?: return@mapNotNull null
                        val title = row["name"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                        if (title.isEmpty()) return@mapNotNull null
                        val artists = ((row["ar"] as? JsonArray) ?: (row["artists"] as? JsonArray)).orEmpty()
                            .mapNotNull { (it as? JsonObject)?.get("name")?.jsonPrimitive?.contentOrNull?.trim() }
                            .filter { it.isNotEmpty() }
                            .joinToString(" / ")
                        ExternalTrackItem(title = title, artist = artists)
                    }
                    if (tracks.isEmpty()) null else ExternalPlaylistResult("网易云音乐", name, tracks)
                }
            }.getOrNull()
            if (parsed != null) return@withContext parsed
        }
        throw IllegalStateException("无法解析网易云歌单（请确认歌单为公开状态）")
    }

    private suspend fun fetchQQMusic(id: String): ExternalPlaylistResult = withContext(Dispatchers.IO) {
        val url = "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&disstid=$id&format=json"
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", BROWSER_UA)
            .header("Referer", "https://y.qq.com/")
            .build()
        httpClient.newCall(req).awaitResponse().use { resp ->
            if (!resp.isSuccessful) throw IOException("请求 QQ 音乐失败 (HTTP ${resp.code})")
            val body = resp.body.string()
            val root = Json.parseToJsonElement(body).jsonObject
            val cd = (root["cdlist"] as? JsonArray)?.firstOrNull() as? JsonObject
                ?: throw IllegalStateException("未找到该 QQ 音乐歌单")
            val name = cd["dissname"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: "QQ 音乐歌单"
            val tracks = (cd["songlist"] as? JsonArray).orEmpty().take(MAX_IMPORT_TRACKS).mapNotNull { el ->
                val row = el as? JsonObject ?: return@mapNotNull null
                val title = (row["songname"]?.jsonPrimitive?.contentOrNull ?: row["name"]?.jsonPrimitive?.contentOrNull)
                    ?.trim().orEmpty()
                if (title.isEmpty()) return@mapNotNull null
                val artist = (row["singer"] as? JsonArray).orEmpty()
                    .mapNotNull { (it as? JsonObject)?.get("name")?.jsonPrimitive?.contentOrNull?.trim() }
                    .filter { it.isNotEmpty() }
                    .joinToString(" / ")
                ExternalTrackItem(title = title, artist = artist)
            }
            if (tracks.isEmpty()) throw IllegalStateException("QQ 音乐歌单为空或设为私密")
            ExternalPlaylistResult("QQ 音乐", name, tracks)
        }
    }

    private suspend fun fetchSpotify(id: String): ExternalPlaylistResult = withContext(Dispatchers.IO) {
        val embedReq = Request.Builder()
            .url("https://open.spotify.com/embed/playlist/$id")
            .header("User-Agent", BROWSER_UA)
            .build()
        val html = httpClient.newCall(embedReq).awaitResponse().use { resp ->
            if (!resp.isSuccessful) throw IOException("请求 Spotify 失败 (HTTP ${resp.code})")
            resp.body.string()
        }
        extractSpotifyEmbedToken(html)?.let { token ->
            fetchSpotifyPathfinder(id, token)?.let { (name, tracks) ->
                return@withContext ExternalPlaylistResult("Spotify", name, tracks)
            }
        }
        val marker = "<script id=\"__NEXT_DATA__\" type=\"application/json\">"
        val start = html.indexOf(marker).takeIf { it >= 0 }?.plus(marker.length)
            ?: throw IllegalStateException("未能读取 Spotify 公开歌单数据")
        val end = html.indexOf("</script>", start).takeIf { it > start }
            ?: throw IllegalStateException("Spotify 数据格式异常")
        val root = Json.parseToJsonElement(html.substring(start, end)).jsonObject
        val entity = root["props"]?.jsonObject?.get("pageProps")?.jsonObject
            ?.get("state")?.jsonObject?.get("data")?.jsonObject?.get("entity")?.jsonObject
            ?: throw IllegalStateException("Spotify 歌单数据为空")
        val name = (entity["name"]?.jsonPrimitive?.contentOrNull ?: entity["title"]?.jsonPrimitive?.contentOrNull)
            ?.takeIf { it.isNotBlank() } ?: "Spotify Playlist"
        val tracks = (entity["trackList"] as? JsonArray).orEmpty().take(MAX_IMPORT_TRACKS).mapNotNull { el ->
            val row = el as? JsonObject ?: return@mapNotNull null
            val title = row["title"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            if (title.isEmpty()) return@mapNotNull null
            val artist = row["subtitle"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            ExternalTrackItem(title = title, artist = artist)
        }
        if (tracks.isEmpty()) throw IllegalStateException("Spotify 歌单为空或不可公开访问")
        ExternalPlaylistResult("Spotify", name, tracks)
    }

    private suspend fun fetchSpotifyPathfinder(id: String, token: String): Pair<String, List<ExternalTrackItem>>? {
        var name = ""
        val tracks = mutableListOf<ExternalTrackItem>()
        var offset = 0
        val pageSize = 100
        var totalCount = Int.MAX_VALUE
        while (tracks.size < MAX_IMPORT_TRACKS && offset < totalCount) {
            currentCoroutineContext().ensureActive()
            val limit = minOf(pageSize, MAX_IMPORT_TRACKS - tracks.size)
            val payload = buildJsonObject {
                put("variables", buildJsonObject {
                    put("uri", "spotify:playlist:$id")
                    put("offset", offset)
                    put("limit", limit)
                })
                put("operationName", "fetchPlaylist")
                put("extensions", buildJsonObject {
                    put("persistedQuery", buildJsonObject {
                        put("version", 1)
                        put("sha256Hash", "b39f62e9b566aa849b1780927de1450f47e02c54abf1e66e513f96e849591e41")
                    })
                })
            }.toString()
            val req = Request.Builder()
                .url("https://api-partner.spotify.com/pathfinder/v1/query")
                .header("Authorization", "Bearer $token")
                .header("User-Agent", BROWSER_UA)
                .post(payload.toRequestBody(jsonMediaType))
                .build()
            val root = runCatching {
                httpClient.newCall(req).awaitResponse().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    Json.parseToJsonElement(resp.body.string()).jsonObject
                }
            }.getOrNull() ?: break
            val pl = root["data"]?.jsonObject?.get("playlistV2")?.jsonObject ?: break
            if (name.isEmpty()) {
                pl["name"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }?.let { name = it }
            }
            val content = pl["content"]?.jsonObject ?: break
            content["totalCount"]?.jsonPrimitive?.longOrNull?.let { tc ->
                totalCount = tc.toInt().coerceAtMost(MAX_IMPORT_TRACKS)
            }
            val items = content["items"] as? JsonArray ?: break
            if (items.isEmpty()) break
            for (el in items) {
                val data = (el as? JsonObject)?.get("itemV2")?.jsonObject?.get("data")?.jsonObject ?: continue
                val title = data["name"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                if (title.isEmpty()) continue
                val artist = (data["artists"]?.jsonObject?.get("items") as? JsonArray).orEmpty()
                    .mapNotNull { (it as? JsonObject)?.get("profile")?.jsonObject?.get("name")?.jsonPrimitive?.contentOrNull?.trim() }
                    .filter { it.isNotEmpty() }
                    .joinToString(" / ")
                tracks += ExternalTrackItem(title = title, artist = artist)
                if (tracks.size >= MAX_IMPORT_TRACKS) break
            }
            offset += items.size
            if (items.size < limit) break
        }
        return if (tracks.isEmpty()) null else (name.ifBlank { "Spotify Playlist" } to tracks)
    }

    private suspend fun fetchAppleMusic(url: String): ExternalPlaylistResult = withContext(Dispatchers.IO) {
        val req = Request.Builder().url(url).header("User-Agent", BROWSER_UA).build()
        val html = httpClient.newCall(req).awaitResponse().use { resp ->
            if (!resp.isSuccessful) throw IOException("请求 Apple Music 失败 (HTTP ${resp.code})")
            resp.body.string()
        }
        var name = "Apple Music Playlist"
        val tracks = mutableListOf<ExternalTrackItem>()
        val marker = "type=\"application/ld+json\">"
        var cursor = 0
        while (true) {
            val pos = html.indexOf(marker, cursor)
            if (pos < 0) break
            val start = pos + marker.length
            val end = html.indexOf("</script>", start)
            if (end < 0) break
            cursor = end + "</script>".length
            val raw = html.substring(start, end)
            val obj = runCatching { Json.parseToJsonElement(raw).jsonObject }.getOrNull() ?: continue
            obj["name"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }?.let { name = it }
            (obj["track"] as? JsonArray).orEmpty().take(MAX_IMPORT_TRACKS - tracks.size).forEach { el ->
                val row = el as? JsonObject ?: return@forEach
                val title = row["name"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                if (title.isEmpty()) return@forEach
                val byArtist = row["byArtist"]
                val artist = when (byArtist) {
                    is JsonArray -> (byArtist.firstOrNull() as? JsonObject)?.get("name")?.jsonPrimitive?.contentOrNull.orEmpty()
                    is JsonObject -> byArtist["name"]?.jsonPrimitive?.contentOrNull.orEmpty()
                    else -> ""
                }.trim()
                tracks += ExternalTrackItem(title = title, artist = artist)
            }
        }
        if (tracks.isEmpty()) throw IllegalStateException("未能从 Apple Music 链接提取曲目")
        ExternalPlaylistResult("Apple Music", name, tracks)
    }

    fun pickBestMatch(item: ExternalTrackItem, candidates: List<Track>): Track? {
        if (candidates.isEmpty()) return null
        val wantTitle = item.title.trim().lowercase(Locale.ROOT)
        val wantArtist = item.artist.trim().lowercase(Locale.ROOT)
        return candidates.maxByOrNull { cand ->
            var score = 0
            val ct = cand.title.trim().lowercase(Locale.ROOT)
            val ca = cand.artist.trim().lowercase(Locale.ROOT)
            if (ct == wantTitle) score += 100
            else if (wantTitle.isNotEmpty() && (ct.contains(wantTitle) || wantTitle.contains(ct))) score += 50
            if (wantArtist.isNotEmpty()) {
                val firstArtist = wantArtist.split('/', ',', '&').first().trim()
                if (ca == wantArtist || (firstArtist.isNotEmpty() && ca.contains(firstArtist))) score += 40
            }
            if (isValidVideoId(cand.id)) score += 10
            score
        }
    }

    suspend fun matchTracks(
        items: List<ExternalTrackItem>,
        search: suspend (String) -> List<Track>,
        onProgress: suspend (Int, Int) -> Unit = { _, _ -> },
    ): List<MatchedTrackResult> {
        val total = items.size
        val results = ArrayList<MatchedTrackResult>(total)
        onProgress(0, total)
        for ((index, item) in items.withIndex()) {
            currentCoroutineContext().ensureActive()
            val directId = item.videoId
            val result = when {
                hasRegionOrUnavailableHint(item.title, item.artist) ->
                    MatchedTrackResult(item, null, MatchStatus.REGION_HINT)
                directId != null && isValidVideoId(directId) ->
                    MatchedTrackResult(item, Track(directId, item.title, item.artist), MatchStatus.MATCHED)
                else -> {
                    val query = listOf(item.title, item.artist).filter { it.isNotBlank() }.joinToString(" ")
                    val found = try {
                        if (query.isBlank()) null else pickBestMatch(item, search(query))
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (_: Exception) {
                        null
                    }
                    when {
                        found != null && isValidVideoId(found.id) ->
                            MatchedTrackResult(item, found, MatchStatus.MATCHED)
                        else -> MatchedTrackResult(item, null, MatchStatus.UNMATCHED)
                    }
                }
            }
            results += result
            onProgress(index + 1, total)
        }
        return results
    }

    fun diagnose(matched: List<MatchedTrackResult>): PlaylistDiagReport {
        val seenIds = HashSet<String>()
        val seenNorm = HashSet<String>()
        val duplicateIndices = mutableListOf<Int>()
        val unmatchedIndices = mutableListOf<Int>()
        val regionHintIndices = mutableListOf<Int>()

        for ((idx, row) in matched.withIndex()) {
            if (row.status == MatchStatus.REGION_HINT || hasRegionOrUnavailableHint(row.source.title, row.source.artist)) {
                regionHintIndices += idx
                continue
            }
            val track = row.matched
            if (track == null || !isValidVideoId(track.id)) {
                unmatchedIndices += idx
                continue
            }
            val norm = "${track.title.trim().lowercase(Locale.ROOT)}::${track.artist.trim().lowercase(Locale.ROOT)}"
            val isDupId = !seenIds.add(track.id)
            val isDupMeta = track.title.trim().isNotEmpty() && !seenNorm.add(norm)
            if (isDupId || isDupMeta) {
                duplicateIndices += idx
            }
        }
        val cleanCount = (matched.size - duplicateIndices.size - unmatchedIndices.size - regionHintIndices.size).coerceAtLeast(0)
        return PlaylistDiagReport(
            duplicateIndices = duplicateIndices,
            unmatchedIndices = unmatchedIndices,
            regionHintIndices = regionHintIndices,
            cleanCount = cleanCount,
            totalCount = matched.size,
        )
    }

    fun diagnoseTracks(tracks: List<Track>): PlaylistDiagReport =
        diagnose(
            tracks.map { tr ->
                val status = when {
                    hasRegionOrUnavailableHint(tr.title, tr.artist) -> MatchStatus.REGION_HINT
                    isValidVideoId(tr.id) -> MatchStatus.MATCHED
                    else -> MatchStatus.UNMATCHED
                }
                MatchedTrackResult(
                    source = ExternalTrackItem(tr.title, tr.artist, tr.id),
                    matched = tr.takeIf { status == MatchStatus.MATCHED },
                    status = status,
                )
            },
        )

    fun cleanTracks(
        matched: List<MatchedTrackResult>,
        report: PlaylistDiagReport,
        excludeDuplicates: Boolean = true,
    ): List<Track> {
        val dupSet = if (excludeDuplicates) report.duplicateIndices.toHashSet() else emptySet()
        val badSet = (report.unmatchedIndices + report.regionHintIndices).toHashSet()
        return matched.mapIndexedNotNull { idx, row ->
            if (idx in dupSet || idx in badSet) null else row.matched
        }
    }
}
