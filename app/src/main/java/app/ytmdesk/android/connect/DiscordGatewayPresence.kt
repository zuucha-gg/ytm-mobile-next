package app.ytmdesk.android.connect

import android.content.Context
import android.os.SystemClock
import androidx.media3.common.Player
import app.ytmdesk.android.DeskApplication
import app.ytmdesk.android.DeskOptions
import app.ytmdesk.android.account.SessionStore
import app.ytmdesk.android.core.Diagnostics
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

internal data class DiscordTrackSnapshot(
    val mediaId: String,
    val title: String,
    val artist: String,
    val album: String,
    val artworkUrl: String,
    val playing: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val playbackSpeed: Float = 1f,
)

internal data class DiscordFormatOptions(
    val line1: String = "{title}",
    val line2: String = "{artist}",
    val line3: String = "{album}",
    val showCover: Boolean = true,
    val showProgress: Boolean = true,
    val hideDetails: Boolean = false,
) {
    companion object {
        fun from(options: DeskOptions?): DiscordFormatOptions = DiscordFormatOptions(
            line1 = options?.discordLine1 ?: "{title}",
            line2 = options?.discordLine2 ?: "{artist}",
            line3 = options?.discordLine3 ?: "{album}",
            showCover = options?.discordShowCover != false,
            showProgress = options?.discordShowProgress != false,
            hideDetails = options?.discordHideDetails == true,
        )
    }
}

internal class DiscordGatewayPresence(context: Context) {
    private val appContext = context.applicationContext
    private val store = SessionStore(appContext)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val http = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .pingInterval(25, TimeUnit.SECONDS)
        .build()
    private val assetHttp = OkHttpClient.Builder()
        .callTimeout(10, TimeUnit.SECONDS)
        .build()

    private val hasTokenFlow = MutableStateFlow(store.hasPrivate(TOKEN_KEY))
    val hasToken: StateFlow<Boolean> = hasTokenFlow.asStateFlow()

    private val currentStatus = MutableStateFlow(
        if (hasTokenFlow.value) STATUS_PAUSED else STATUS_NO_TOKEN,
    )
    val status: StateFlow<String> = currentStatus.asStateFlow()

    private val stateLock = Any()
    private var webSocket: WebSocket? = null
    private var identified = false
    private var connecting = false
    private var active = false
    private var authFailed = false
    private val lastSeq = AtomicLong(-1L)
    private val reconnectAttempt = AtomicInteger(0)

    private var heartbeatJob: Job? = null
    private var reconnectJob: Job? = null
    private var updateJob: Job? = null

    private var lastSnapshot: DiscordTrackSnapshot? = null
    private var lastOptions: DiscordFormatOptions = DiscordFormatOptions()
    private var lastSentElapsedMs: Long = 0L
    private var lastSentPositionMs: Long = 0L
    private var lastPublishedActive = false
    private var pendingPresencePayload: String? = null

    private val assetCache = object : LinkedHashMap<String, String>(EXTERNAL_ASSET_CACHE_SIZE + 1, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?): Boolean =
            size > EXTERNAL_ASSET_CACHE_SIZE
    }

    fun saveToken(rawToken: String): Boolean {
        val clean = sanitizeToken(rawToken) ?: return false
        store.putPrivate(TOKEN_KEY, JSONObject().put("token", clean))
        hasTokenFlow.value = true
        synchronized(stateLock) {
            authFailed = false
            reconnectAttempt.set(0)
        }
        currentStatus.value = STATUS_PAUSED
        disconnectSocketOnly()
        return true
    }

    fun clearToken() {
        store.removePrivate(TOKEN_KEY)
        hasTokenFlow.value = false
        synchronized(stateLock) {
            authFailed = false
            active = false
            pendingPresencePayload = null
            lastSnapshot = null
            lastPublishedActive = false
        }
        stopInternal(STATUS_NO_TOKEN)
    }

    private fun readToken(): String? {
        val raw = store.getPrivate(TOKEN_KEY)?.optString("token").orEmpty()
        return sanitizeToken(raw)
    }

    fun update(player: Player, force: Boolean = false) {
        val opts = (appContext as? DeskApplication)?.preferences?.state?.value
        if (opts?.discordStandalone != true) {
            stop()
            return
        }
        if (!hasTokenFlow.value) {
            currentStatus.value = STATUS_NO_TOKEN
            return
        }
        synchronized(stateLock) {
            if (authFailed) {
                currentStatus.value = STATUS_AUTH_INVALID
                return
            }
            active = true
        }

        val item = player.currentMediaItem
        val playbackState = player.playbackState
        val isPlaying = player.isPlaying &&
            item != null &&
            playbackState != Player.STATE_IDLE &&
            playbackState != Player.STATE_ENDED

        val formatOptions = DiscordFormatOptions.from(opts)
        val snapshot = if (isPlaying && item != null) {
            val title = item.mediaMetadata.title?.toString().orEmpty().take(180)
            if (title.isBlank()) null else DiscordTrackSnapshot(
                mediaId = item.mediaId,
                title = title,
                artist = item.mediaMetadata.artist?.toString().orEmpty().take(180),
                album = item.mediaMetadata.albumTitle?.toString().orEmpty().take(180),
                artworkUrl = item.mediaMetadata.artworkUri?.toString().orEmpty(),
                playing = true,
                positionMs = player.currentPosition.coerceAtLeast(0L),
                durationMs = player.duration.coerceAtLeast(0L),
                playbackSpeed = player.playbackParameters.speed.takeIf { it > 0f } ?: 1f,
            )
        } else {
            null
        }

        val nowElapsed = SystemClock.elapsedRealtime()
        if (!force && !shouldDispatch(snapshot, formatOptions, nowElapsed)) return

        lastSnapshot = snapshot
        lastOptions = formatOptions
        lastSentElapsedMs = nowElapsed
        lastSentPositionMs = snapshot?.positionMs ?: 0L

        updateJob?.cancel()
        updateJob = scope.launch {
            try {
                dispatchSnapshot(snapshot, formatOptions)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Diagnostics.record("discord.gateway.update_failed", e)
            }
        }
    }

    private fun shouldDispatch(
        snapshot: DiscordTrackSnapshot?,
        options: DiscordFormatOptions,
        nowElapsed: Long,
    ): Boolean {
        if (snapshot == null) {
            return lastPublishedActive
        }
        val prev = lastSnapshot
        if (prev == null || prev.mediaId != snapshot.mediaId || prev.playing != snapshot.playing) return true
        if (options != lastOptions) return true
        if (nowElapsed - lastSentElapsedMs < MIN_UPDATE_INTERVAL_MS) return false
        val expectedPos = lastSentPositionMs + ((nowElapsed - lastSentElapsedMs) * snapshot.playbackSpeed).toLong()
        val drift = kotlin.math.abs(snapshot.positionMs - expectedPos)
        if (drift >= SEEK_DRIFT_THRESHOLD_MS) return true
        return nowElapsed - lastSentElapsedMs >= PERIODIC_REFRESH_MS
    }

    private suspend fun dispatchSnapshot(
        snapshot: DiscordTrackSnapshot?,
        options: DiscordFormatOptions,
    ) {
        val token = readToken()
        if (token == null) {
            hasTokenFlow.value = false
            stopInternal(STATUS_NO_TOKEN)
            return
        }

        if (snapshot == null) {
            val clearPayload = buildPresenceUpdatePayload(
                track = null,
                options = options,
                resolvedLargeImage = null,
                nowEpochMs = System.currentTimeMillis(),
            ).toString()
            val sent = sendPresenceOrQueue(clearPayload, connectIfNeeded = false)
            if (sent || !lastPublishedActive) {
                lastPublishedActive = false
                if (!authFailed) currentStatus.value = STATUS_PAUSED
            }
            return
        }

        val largeImage = if (!options.hideDetails && options.showCover && snapshot.artworkUrl.isNotBlank()) {
            resolveExternalAsset(token, snapshot.artworkUrl)
        } else {
            null
        }
        val payload = buildPresenceUpdatePayload(
            track = snapshot,
            options = options,
            resolvedLargeImage = largeImage,
            nowEpochMs = System.currentTimeMillis(),
        ).toString()

        val sent = sendPresenceOrQueue(payload, connectIfNeeded = true)
        lastPublishedActive = true
        if (sent) {
            currentStatus.value = STATUS_PUBLISHED
        } else if (!authFailed) {
            currentStatus.value = STATUS_CONNECTING
        }
    }

    private fun sendPresenceOrQueue(payload: String, connectIfNeeded: Boolean): Boolean {
        val ws: WebSocket?
        val ready: Boolean
        synchronized(stateLock) {
            pendingPresencePayload = payload
            ws = webSocket
            ready = identified
        }
        if (ws != null && ready) {
            return ws.send(payload)
        }
        if (connectIfNeeded) {
            ensureConnected()
        }
        return false
    }

    private fun ensureConnected() {
        synchronized(stateLock) {
            if (!active || authFailed || connecting || webSocket != null) return
            connecting = true
        }
        val token = readToken()
        if (token == null) {
            synchronized(stateLock) { connecting = false }
            hasTokenFlow.value = false
            currentStatus.value = STATUS_NO_TOKEN
            return
        }
        currentStatus.value = STATUS_CONNECTING
        val request = Request.Builder().url(GATEWAY_URL).build()
        val socket = http.newWebSocket(request, GatewayListener(token))
        synchronized(stateLock) {
            webSocket = socket
        }
    }

    private inner class GatewayListener(private val token: String) : WebSocketListener() {
        override fun onMessage(webSocket: WebSocket, text: String) {
            val obj = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return
            obj["s"]?.jsonPrimitive?.longOrNull?.let { lastSeq.set(it) }
            val op = obj["op"]?.jsonPrimitive?.intOrNull ?: return
            when (op) {
                OP_HELLO -> {
                    val intervalMs = obj["d"]?.jsonObject?.get("heartbeat_interval")?.jsonPrimitive?.longOrNull
                        ?.coerceAtLeast(5_000L) ?: 41_250L
                    startHeartbeat(webSocket, intervalMs)
                    val identify = buildIdentifyPayload(token).toString()
                    webSocket.send(identify)
                }
                OP_HEARTBEAT -> {
                    webSocket.send(buildHeartbeatPayload(lastSeq.get().takeIf { it >= 0L }).toString())
                }
                OP_DISPATCH -> {
                    val event = obj["t"]?.jsonPrimitive?.contentOrNull
                    if (event == "READY") {
                        val pending: String?
                        synchronized(stateLock) {
                            connecting = false
                            identified = true
                            reconnectAttempt.set(0)
                            pending = pendingPresencePayload
                        }
                        if (pending != null) {
                            webSocket.send(pending)
                            currentStatus.value = if (lastPublishedActive) STATUS_PUBLISHED else STATUS_PAUSED
                        } else {
                            currentStatus.value = STATUS_PAUSED
                        }
                    }
                }
                OP_RECONNECT -> {
                    handleSocketDrop(webSocket, closeCode = 1000, retryAfterMs = 1_500L)
                }
                OP_INVALID_SESSION -> {
                    lastSeq.set(-1L)
                    handleSocketDrop(webSocket, closeCode = 1000, retryAfterMs = 3_000L)
                }
            }
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            handleClose(webSocket, code)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            handleClose(webSocket, code)
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            Diagnostics.record("discord.gateway.failure", t)
            val code = if (response?.code == 401) CLOSE_AUTH_FAILED else 1006
            handleClose(webSocket, code)
        }
    }

    private fun handleSocketDrop(socket: WebSocket, closeCode: Int, retryAfterMs: Long) {
        socket.close(closeCode, "reconnect")
        handleClose(socket, closeCode, overrideDelayMs = retryAfterMs)
    }

    private fun handleClose(socket: WebSocket, code: Int, overrideDelayMs: Long? = null) {
        val shouldReconnect: Boolean
        synchronized(stateLock) {
            if (webSocket !== socket && webSocket != null) return
            webSocket = null
            connecting = false
            identified = false
            heartbeatJob?.cancel()
            heartbeatJob = null
            if (code == CLOSE_AUTH_FAILED) {
                authFailed = true
                shouldReconnect = false
            } else {
                shouldReconnect = active && hasTokenFlow.value
            }
        }
        if (code == CLOSE_AUTH_FAILED) {
            Diagnostics.record("discord.gateway.auth_failed")
            currentStatus.value = STATUS_AUTH_INVALID
            return
        }
        if (shouldReconnect) {
            scheduleReconnect(overrideDelayMs)
        }
    }

    private fun startHeartbeat(socket: WebSocket, intervalMs: Long) {
        heartbeatJob?.cancel()
        heartbeatJob = scope.launch {
            // Initial jitter per Discord Gateway spec
            delay((intervalMs * 0.25).toLong().coerceIn(1_000L, 10_000L))
            while (isActive) {
                val seq = lastSeq.get().takeIf { it >= 0L }
                val ok = socket.send(buildHeartbeatPayload(seq).toString())
                if (!ok) break
                delay(intervalMs)
            }
        }
    }

    private fun scheduleReconnect(overrideDelayMs: Long? = null) {
        reconnectJob?.cancel()
        val attempt = reconnectAttempt.getAndIncrement().coerceAtMost(4)
        val backoffMs = overrideDelayMs ?: (2_000L shl attempt).coerceAtMost(30_000L)
        currentStatus.value = STATUS_CONNECTING
        reconnectJob = scope.launch {
            delay(backoffMs)
            ensureConnected()
        }
    }

    private suspend fun resolveExternalAsset(token: String, artworkUrl: String): String? {
        if (!artworkUrl.startsWith("http://") && !artworkUrl.startsWith("https://")) return null
        synchronized(assetCache) {
            assetCache[artworkUrl]?.let { return it }
        }
        return withContext(Dispatchers.IO) {
            runCatching {
                val reqBody = buildJsonObject {
                    putJsonArray("urls") { add(JsonPrimitive(artworkUrl)) }
                }.toString().toRequestBody(JSON_MEDIA_TYPE)
                val req = Request.Builder()
                    .url("https://discord.com/api/v9/applications/$APPLICATION_ID/external-assets")
                    .header("Authorization", token)
                    .post(reqBody)
                    .build()
                assetHttp.newCall(req).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val body = resp.body?.string().orEmpty()
                    val parsed = parseExternalAssetPath(body)
                    if (parsed != null) {
                        synchronized(assetCache) { assetCache[artworkUrl] = parsed }
                    }
                    parsed
                }
            }.getOrNull()
        }
    }

    private fun disconnectSocketOnly() {
        heartbeatJob?.cancel()
        heartbeatJob = null
        reconnectJob?.cancel()
        reconnectJob = null
        val ws = synchronized(stateLock) {
            val existing = webSocket
            webSocket = null
            connecting = false
            identified = false
            existing
        }
        ws?.close(1000, "token_changed")
    }

    fun stop() {
        stopInternal(if (hasTokenFlow.value) STATUS_PAUSED else STATUS_NO_TOKEN)
    }

    private fun stopInternal(nextStatus: String) {
        updateJob?.cancel()
        updateJob = null
        heartbeatJob?.cancel()
        heartbeatJob = null
        reconnectJob?.cancel()
        reconnectJob = null
        val ws: WebSocket?
        val wasIdentified: Boolean
        synchronized(stateLock) {
            active = false
            ws = webSocket
            wasIdentified = identified
            webSocket = null
            connecting = false
            identified = false
            pendingPresencePayload = null
            lastSnapshot = null
            lastPublishedActive = false
            lastSeq.set(-1L)
            reconnectAttempt.set(0)
        }
        if (ws != null) {
            if (wasIdentified) {
                runCatching {
                    ws.send(
                        buildPresenceUpdatePayload(
                            track = null,
                            options = DiscordFormatOptions(),
                            resolvedLargeImage = null,
                            nowEpochMs = System.currentTimeMillis(),
                        ).toString(),
                    )
                }
            }
            ws.close(1000, "stopped")
        }
        currentStatus.value = nextStatus
    }

    companion object {
        const val APPLICATION_ID = "1564484730005626991"
        private const val GATEWAY_URL = "wss://gateway.discord.gg/?v=10&encoding=json"
        private const val TOKEN_KEY = "discordGatewayToken"
        private const val EXTERNAL_ASSET_CACHE_SIZE = 64
        private const val MIN_UPDATE_INTERVAL_MS = 2_500L
        private const val SEEK_DRIFT_THRESHOLD_MS = 3_500L
        private const val PERIODIC_REFRESH_MS = 25_000L

        private const val OP_DISPATCH = 0
        private const val OP_HEARTBEAT = 1
        private const val OP_IDENTIFY = 2
        private const val OP_PRESENCE_UPDATE = 3
        private const val OP_RECONNECT = 7
        private const val OP_INVALID_SESSION = 9
        private const val OP_HELLO = 10
        private const val CLOSE_AUTH_FAILED = 4004

        const val STATUS_NO_TOKEN = "未配置 Discord Token"
        const val STATUS_CONNECTING = "正在连接 Discord..."
        const val STATUS_PUBLISHED = "已独立发布 Listening 状态"
        const val STATUS_PAUSED = "已暂停（等待播放）"
        const val STATUS_AUTH_INVALID = "Discord Token 无效，请重新登录"

        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
        private val json = Json { ignoreUnknownKeys = true }

        internal fun sanitizeToken(raw: String?): String? {
            if (raw == null) return null
            val cleaned = raw.trim().trim('"').trim('\'').trim()
            if (cleaned.length < 20 || cleaned.any { it.isWhitespace() }) return null
            return cleaned
        }

        internal fun formatTemplate(
            template: String,
            title: String,
            artist: String,
            album: String,
        ): String = template
            .replace("{title}", title)
            .replace("{artist}", artist)
            .replace("{album}", album.ifBlank { artist })
            .trim()
            .take(128)

        internal fun formatExternalAssetPath(rawPath: String?): String? {
            val trimmed = rawPath?.trim().orEmpty()
            if (trimmed.isBlank()) return null
            return if (trimmed.startsWith("mp:")) trimmed else "mp:$trimmed"
        }

        internal fun parseExternalAssetPath(responseBody: String): String? {
            val arr = runCatching { json.parseToJsonElement(responseBody).jsonArray }.getOrNull() ?: return null
            val first = arr.firstOrNull()?.jsonObject ?: return null
            return formatExternalAssetPath(first["external_asset_path"]?.jsonPrimitive?.contentOrNull)
        }

        internal fun buildHeartbeatPayload(seq: Long?): JsonObject = buildJsonObject {
            put("op", OP_HEARTBEAT)
            put("d", if (seq != null) JsonPrimitive(seq) else JsonNull)
        }

        internal fun buildIdentifyPayload(token: String): JsonObject = buildJsonObject {
            put("op", OP_IDENTIFY)
            putJsonObject("d") {
                put("token", token)
                putJsonObject("properties") {
                    put("os", "Android")
                    put("browser", "Discord Android")
                    put("device", "Android")
                }
                putJsonObject("presence") {
                    put("status", "online")
                    put("since", 0)
                    put("activities", JsonArray(emptyList()))
                    put("afk", false)
                }
            }
        }

        internal fun buildPresenceUpdatePayload(
            track: DiscordTrackSnapshot?,
            options: DiscordFormatOptions,
            resolvedLargeImage: String?,
            nowEpochMs: Long,
        ): JsonObject = buildJsonObject {
            put("op", OP_PRESENCE_UPDATE)
            putJsonObject("d") {
                put("since", 0)
                put("status", "online")
                put("afk", false)
                put("activities", buildJsonArray {
                    if (track != null && track.playing) {
                        add(buildActivityObject(track, options, resolvedLargeImage, nowEpochMs))
                    }
                })
            }
        }

        internal fun buildActivityObject(
            track: DiscordTrackSnapshot,
            options: DiscordFormatOptions,
            resolvedLargeImage: String?,
            nowEpochMs: Long,
        ): JsonObject {
            val hide = options.hideDetails
            val details = if (hide) {
                "正在听歌"
            } else {
                formatTemplate(options.line1, track.title, track.artist, track.album)
                    .ifBlank { track.title.take(128) }
            }
            val state = if (hide) {
                "YTM Desk Next"
            } else {
                formatTemplate(options.line2, track.title, track.artist, track.album)
                    .ifBlank { track.artist.take(128) }
            }
            val largeText = if (hide) {
                ""
            } else {
                formatTemplate(options.line3, track.title, track.artist, track.album)
            }
            val largeImage = if (!hide && options.showCover) {
                formatExternalAssetPath(resolvedLargeImage)
            } else {
                null
            }

            return buildJsonObject {
                put("name", "YouTube Music")
                put("type", 2)
                put("application_id", APPLICATION_ID)
                if (details.isNotBlank()) put("details", details)
                if (state.isNotBlank()) put("state", state)
                if (largeImage != null || largeText.isNotBlank()) {
                    putJsonObject("assets") {
                        if (largeImage != null) put("large_image", largeImage)
                        if (largeText.isNotBlank()) put("large_text", largeText)
                    }
                }
                if (!hide && options.showProgress && track.durationMs > 0L) {
                    val speed = track.playbackSpeed.takeIf { it > 0f } ?: 1f
                    val posMs = track.positionMs.coerceIn(0L, track.durationMs)
                    val elapsedRealMs = (posMs / speed).toLong()
                    val remainingRealMs = ((track.durationMs - posMs) / speed).toLong()
                    putJsonObject("timestamps") {
                        put("start", nowEpochMs - elapsedRealMs)
                        put("end", nowEpochMs + remainingRealMs)
                    }
                }
            }
        }
    }
}
