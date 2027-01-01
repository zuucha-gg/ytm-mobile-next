package app.ytmdesk.android.ui

import android.widget.Toast
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.Text as RawText
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.ytmdesk.android.DeskViewModel
import app.ytmdesk.android.catalog.ExploreSection
import app.ytmdesk.android.catalog.Track
import app.ytmdesk.android.ui.DeskText as Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * Full-screen vertical Music Reels discovery stream with blurred full-bleed album art,
 * auto-preview playback on the settled page, flip-to-synced-lyrics card, and one-tap actions.
 */
@Composable
internal fun MusicReelsSheet(
    vm: DeskViewModel,
    onOpenFullPlayer: () -> Unit,
    onDismiss: () -> Unit,
) {
    val state by vm.state.collectAsStateWithLifecycle()
    val homeFeed by vm.homeFeed.collectAsStateWithLifecycle()
    val likedIds by vm.likedReelIds.collectAsStateWithLifecycle()
    val strings = LocalDeskStrings.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var reelTracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var fetchingMore by remember { mutableStateOf(false) }

    suspend fun loadInitialReels() {
        loading = true
        try {
            val seedList = buildList {
                state.current?.takeIf { it.id.matches(Regex("[A-Za-z0-9_-]{11}")) }?.let { add(it) }
                addAll(state.queue.filter { it.id.matches(Regex("[A-Za-z0-9_-]{11}")) }.take(6))
                homeFeed?.shelves?.flatMap { it.tracks }
                    ?.filter { it.id.matches(Regex("[A-Za-z0-9_-]{11}")) }
                    ?.take(12)
                    ?.let { addAll(it) }
            }.distinctBy { it.id }

            val seedId = seedList.firstOrNull()?.id
            val radio = if (seedId != null) {
                runCatching { vm.loadRadioTracks(seedId) }.getOrDefault(emptyList())
            } else {
                emptyList()
            }
            val combined = (seedList + radio).distinctBy { it.id }
            if (combined.isNotEmpty()) {
                reelTracks = combined
            } else {
                val charts = runCatching { vm.explore(ExploreSection.Charts, null) }.getOrNull()
                val chartTracks = charts?.shelves?.flatMap { it.tracks }.orEmpty()
                    .ifEmpty { charts?.tracks.orEmpty() }
                    .distinctBy { it.id }
                reelTracks = chartTracks
            }
        } catch (c: CancellationException) {
            throw c
        } finally {
            loading = false
        }
    }

    LaunchedEffect(Unit) { loadInitialReels() }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Box(Modifier.fillMaxSize().background(Color(0xFF0A0A0F))) {
            when {
                loading && reelTracks.isEmpty() -> {
                    Column(
                        Modifier.align(Alignment.Center),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        CircularProgressIndicator(color = Color.White)
                        Text("正在加载刷歌发现流…", color = Color.White.copy(alpha = 0.8f), fontSize = 14.sp)
                    }
                }
                reelTracks.isEmpty() -> {
                    Column(
                        Modifier.align(Alignment.Center).padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text("暂时没有可刷的推荐歌曲", color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        OutlinedButton(onClick = { scope.launch { loadInitialReels() } }) {
                            Text("重试", color = Color.White)
                        }
                    }
                }
                else -> {
                    val pagerState = rememberPagerState(pageCount = { reelTracks.size })

                    // Auto-preview playback when settled page changes & auto-paginate near end
                    LaunchedEffect(pagerState.settledPage, reelTracks.size) {
                        val active = reelTracks.getOrNull(pagerState.settledPage) ?: return@LaunchedEffect
                        if (state.current?.id != active.id) {
                            vm.play(active, reelTracks)
                        }
                        if (!fetchingMore && pagerState.settledPage >= reelTracks.size - 3) {
                            fetchingMore = true
                            try {
                                val more = runCatching { vm.loadRadioTracks(active.id) }.getOrDefault(emptyList())
                                if (more.isNotEmpty()) {
                                    val existing = reelTracks.mapTo(HashSet()) { it.id }
                                    val fresh = more.filter { it.id !in existing }
                                    if (fresh.isNotEmpty()) reelTracks = reelTracks + fresh
                                }
                            } finally {
                                fetchingMore = false
                            }
                        }
                    }

                    VerticalPager(
                        state = pagerState,
                        modifier = Modifier.fillMaxSize(),
                    ) { pageIndex ->
                        val track = reelTracks[pageIndex]
                        val isActiveTrack = state.current?.id == track.id
                        var showLyricsCard by remember(track.id) { mutableStateOf(false) }
                        val isLiked = track.id in likedIds

                        Box(Modifier.fillMaxSize()) {
                            // Full-bleed blurred album artwork
                            if (track.artwork.isNotBlank()) {
                                AsyncImage(
                                    model = track.artwork,
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize().blur(28.dp),
                                )
                            }
                            // Atmospheric dark scrim
                            Box(
                                Modifier.fillMaxSize().background(
                                    Brush.verticalGradient(
                                        0f to Color.Black.copy(alpha = 0.52f),
                                        0.45f to Color.Black.copy(alpha = 0.36f),
                                        1f to Color.Black.copy(alpha = 0.86f),
                                    )
                                )
                            )

                            // Center card: Album Art <-> Synced Lyrics flip
                            Box(
                                modifier = Modifier
                                    .align(Alignment.Center)
                                    .padding(horizontal = 28.dp)
                                    .padding(bottom = 72.dp, top = 52.dp)
                                    .fillMaxWidth()
                                    .widthIn(max = 360.dp)
                                    .aspectRatio(0.92f)
                                    .clip(RoundedCornerShape(28.dp))
                                    .background(Color.White.copy(alpha = 0.10f))
                                    .border(1.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(28.dp))
                                    .clickable { showLyricsCard = !showLyricsCard },
                                contentAlignment = Alignment.Center,
                            ) {
                                AnimatedContent(
                                    targetState = showLyricsCard,
                                    transitionSpec = { fadeIn() togetherWith fadeOut() },
                                    label = "reel_card_flip",
                                ) { lyricsVisible ->
                                    if (!lyricsVisible) {
                                        Box(Modifier.fillMaxSize()) {
                                            AsyncImage(
                                                model = track.artwork,
                                                contentDescription = track.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                            Surface(
                                                shape = RoundedCornerShape(999.dp),
                                                color = Color.Black.copy(alpha = 0.54f),
                                                modifier = Modifier
                                                    .align(Alignment.BottomCenter)
                                                    .padding(bottom = 14.dp),
                                            ) {
                                                Row(
                                                    Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                ) {
                                                    PlayerIcon(Glyph.Lyrics, null, Color.White, 14)
                                                    Text("轻点翻转歌词", color = Color.White, fontSize = 11.sp)
                                                }
                                            }
                                        }
                                    } else {
                                        ReelSyncedLyricsCard(
                                            isActive = isActiveTrack,
                                            state = state,
                                            modifier = Modifier.fillMaxSize().padding(18.dp),
                                        )
                                    }
                                }
                            }

                            // Right-side vertical action rail
                            Column(
                                modifier = Modifier
                                    .align(Alignment.BottomEnd)
                                    .navigationBarsPadding()
                                    .padding(end = 14.dp, bottom = 116.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(14.dp),
                            ) {
                                ReelRailButton(
                                    glyph = if (isLiked) Glyph.HeartFilled else Glyph.Heart,
                                    label = "喜欢",
                                    tint = if (isLiked) Color(0xFFFF4D6D) else Color.White,
                                ) {
                                    val likedNow = vm.toggleReelLike(track.id)
                                    Toast.makeText(
                                        context,
                                        strings(if (likedNow) "已加入喜欢" else "已取消喜欢"),
                                        Toast.LENGTH_SHORT,
                                    ).show()
                                }
                                ReelRailButton(
                                    glyph = Glyph.Lyrics,
                                    label = "歌词",
                                    tint = if (showLyricsCard) Color(0xFF9BE7FF) else Color.White,
                                ) {
                                    showLyricsCard = !showLyricsCard
                                }
                                ReelRailButton(
                                    glyph = Glyph.Queue,
                                    label = "下一首",
                                ) {
                                    vm.enqueueNext(track)
                                    Toast.makeText(context, strings("已加入下一首播放"), Toast.LENGTH_SHORT).show()
                                }
                                ReelRailButton(
                                    glyph = Glyph.Down,
                                    label = "切歌",
                                ) {
                                    val nextIdx = (pageIndex + 1).coerceAtMost(reelTracks.lastIndex)
                                    if (nextIdx != pageIndex) {
                                        scope.launch { pagerState.animateScrollToPage(nextIdx) }
                                    }
                                }
                                ReelRailButton(
                                    glyph = Glyph.Expand,
                                    label = "完整播放",
                                ) {
                                    if (state.current?.id != track.id) {
                                        vm.play(track, reelTracks)
                                    }
                                    onOpenFullPlayer()
                                }
                            }

                            // Bottom track info + play/pause + progress
                            Column(
                                modifier = Modifier
                                    .align(Alignment.BottomStart)
                                    .navigationBarsPadding()
                                    .fillMaxWidth()
                                    .padding(start = 20.dp, end = 86.dp, bottom = 24.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Surface(
                                        shape = CircleShape,
                                        color = Color.White.copy(alpha = 0.18f),
                                        modifier = Modifier
                                            .size(44.dp)
                                            .border(1.dp, Color.White.copy(alpha = 0.28f), CircleShape)
                                            .clickable {
                                                if (isActiveTrack) vm.toggle()
                                                else vm.play(track, reelTracks)
                                            },
                                    ) {
                                        Box(contentAlignment = Alignment.Center) {
                                            PlayerIcon(
                                                glyph = if (isActiveTrack && state.playing) Glyph.Pause else Glyph.Play,
                                                label = if (isActiveTrack && state.playing) "暂停" else "播放",
                                                color = Color.White,
                                                size = 20,
                                            )
                                        }
                                    }
                                    Column(Modifier.weight(1f)) {
                                        RawText(
                                            text = track.title,
                                            color = Color.White,
                                            fontSize = 18.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        RawText(
                                            text = track.artist,
                                            color = Color.White.copy(alpha = 0.78f),
                                            fontSize = 13.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                val progress = if (isActiveTrack && state.duration > 0L) {
                                    (state.position.toFloat() / state.duration.toFloat()).coerceIn(0f, 1f)
                                } else 0f
                                LinearProgressIndicator(
                                    progress = { progress },
                                    modifier = Modifier.fillMaxWidth().height(3.dp).clip(CircleShape),
                                    color = Color.White,
                                    trackColor = Color.White.copy(alpha = 0.22f),
                                )
                            }
                        }
                    }
                }
            }

            // Top overlay header
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Surface(
                    shape = RoundedCornerShape(999.dp),
                    color = Color.Black.copy(alpha = 0.45f),
                    modifier = Modifier.border(1.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(999.dp)),
                ) {
                    Row(
                        Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        PlayerIcon(Glyph.Reels, null, Color.White, 16)
                        Text("刷歌发现", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
                Spacer(Modifier.weight(1f))
                Surface(
                    shape = CircleShape,
                    color = Color.Black.copy(alpha = 0.45f),
                    modifier = Modifier
                        .size(38.dp)
                        .border(1.dp, Color.White.copy(alpha = 0.18f), CircleShape)
                        .clickable(onClick = onDismiss),
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        PlayerIcon(Glyph.Close, "关闭", Color.White, 18)
                    }
                }
            }
        }
    }
}

@Composable
private fun ReelRailButton(
    glyph: Glyph,
    label: String,
    tint: Color = Color.White,
    onClick: () -> Unit,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.clickable(onClick = onClick),
    ) {
        Surface(
            shape = CircleShape,
            color = Color.Black.copy(alpha = 0.42f),
            modifier = Modifier
                .size(46.dp)
                .border(1.dp, Color.White.copy(alpha = 0.2f), CircleShape),
        ) {
            Box(contentAlignment = Alignment.Center) {
                PlayerIcon(glyph, label, tint, 21)
            }
        }
        Text(label, color = Color.White.copy(alpha = 0.9f), fontSize = 11.sp)
    }
}

@Composable
private fun ReelSyncedLyricsCard(
    isActive: Boolean,
    state: app.ytmdesk.android.DeskState,
    modifier: Modifier = Modifier,
) {
    val lines = if (isActive) state.lyrics?.lines.orEmpty() else emptyList()
    val listState = rememberLazyListState()
    val activeIdx = remember(lines, state.position) {
        if (lines.isEmpty()) -1
        else lines.indexOfLast { it.start in 0..state.position }
    }

    LaunchedEffect(activeIdx) {
        if (activeIdx >= 0) {
            runCatching { listState.animateScrollToItem((activeIdx - 2).coerceAtLeast(0)) }
        }
    }

    Box(modifier, contentAlignment = Alignment.Center) {
        when {
            !isActive || state.lyricsLoading -> {
                CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(28.dp))
            }
            lines.isEmpty() -> {
                Text("暂无同步歌词", color = Color.White.copy(alpha = 0.72f), fontSize = 14.sp)
            }
            else -> {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    contentPadding = PaddingValues(vertical = 24.dp),
                ) {
                    itemsIndexed(lines) { idx, line ->
                        val focused = idx == activeIdx
                        RawText(
                            text = line.text,
                            color = if (focused) Color.White else Color.White.copy(alpha = 0.45f),
                            fontSize = if (focused) 18.sp else 14.sp,
                            fontWeight = if (focused) FontWeight.Bold else FontWeight.Normal,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }
    }
}
