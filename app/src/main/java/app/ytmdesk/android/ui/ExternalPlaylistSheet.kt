package app.ytmdesk.android.ui

import app.ytmdesk.android.ui.DeskText as Text
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.Text as RawText
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.ytmdesk.android.DeskViewModel
import app.ytmdesk.android.catalog.ExternalPlaylistTools
import app.ytmdesk.android.catalog.ExternalTrackItem
import app.ytmdesk.android.catalog.MatchStatus
import app.ytmdesk.android.catalog.MatchedTrackResult
import app.ytmdesk.android.catalog.PlaylistDiagReport
import app.ytmdesk.android.catalog.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ExternalPlaylistImportDialog(
    vm: DeskViewModel,
    onDismiss: () -> Unit,
    onSavedLocalPlaylist: (() -> Unit)? = null,
    initialTracksForDiag: List<Track>? = null,
    initialPlaylistName: String? = null,
) {
    val context = LocalContext.current
    val strings = LocalDeskStrings.current
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()

    var inputText by remember { mutableStateOf("") }
    var playlistName by remember(initialPlaylistName) { mutableStateOf(initialPlaylistName.orEmpty()) }
    var sourceLabel by remember { mutableStateOf(if (initialTracksForDiag != null) "歌单体检" else "") }
    var matchedResults by remember(initialTracksForDiag) {
        mutableStateOf(
            initialTracksForDiag?.map { tr ->
                val status = when {
                    ExternalPlaylistTools.hasRegionOrUnavailableHint(tr.title, tr.artist) -> MatchStatus.REGION_HINT
                    ExternalPlaylistTools.isValidVideoId(tr.id) -> MatchStatus.MATCHED
                    else -> MatchStatus.UNMATCHED
                }
                MatchedTrackResult(
                    source = ExternalTrackItem(tr.title, tr.artist, tr.id),
                    matched = tr.takeIf { status == MatchStatus.MATCHED },
                    status = status,
                )
            }.orEmpty(),
        )
    }
    var diagReport by remember(initialTracksForDiag) {
        mutableStateOf<PlaylistDiagReport?>(initialTracksForDiag?.let(ExternalPlaylistTools::diagnoseTracks))
    }
    var excludeDuplicates by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var progress by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var activeJob by remember { mutableStateOf<Job?>(null) }

    val dupSet = remember(diagReport) { diagReport?.duplicateIndices?.toSet().orEmpty() }
    val cleanTracks = remember(matchedResults, diagReport, excludeDuplicates) {
        val report = diagReport ?: return@remember emptyList()
        ExternalPlaylistTools.cleanTracks(matchedResults, report, excludeDuplicates)
    }

    Dialog(
        onDismissRequest = {
            activeJob?.cancel()
            onDismiss()
        },
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(
            modifier = Modifier.widthIn(max = 600.dp).fillMaxWidth(.95f).fillMaxHeight(.90f),
            shape = RoundedCornerShape(24.dp),
            color = colors.surface,
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    PlayerIcon(Glyph.Library, null, colors.primary, 20)
                    Spacer(Modifier.width(8.dp))
                    Text(
                        if (initialTracksForDiag != null) "歌单健康体检" else "外部歌单导入与体检",
                        modifier = Modifier.weight(1f),
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                    )
                    PlayerButton(Glyph.Close, "关闭", colors.onSurface) {
                        activeJob?.cancel()
                        onDismiss()
                    }
                }

                if (initialTracksForDiag == null) {
                    OutlinedTextField(
                        value = inputText,
                        onValueChange = { inputText = it; errorMessage = null },
                        modifier = Modifier.fillMaxWidth().heightIn(min = 84.dp, max = 140.dp),
                        label = { Text("粘贴歌单链接或曲目列表（每行「歌名 - 歌手」）") },
                        placeholder = { Text("支持 Spotify / 网易云 / QQ 音乐 / Apple Music / YouTube") },
                        enabled = !busy,
                    )
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Button(
                            enabled = !busy && inputText.isNotBlank(),
                            onClick = {
                                errorMessage = null
                                statusMessage = null
                                matchedResults = emptyList()
                                diagReport = null
                                activeJob = scope.launch {
                                    busy = true
                                    try {
                                        statusMessage = strings("正在解析歌单…")
                                        val parsed = vm.parseExternalPlaylist(inputText)
                                        sourceLabel = parsed.source
                                        playlistName = parsed.name
                                        statusMessage = null
                                        progress = 0 to parsed.tracks.size
                                        val matched = vm.matchExternalTracks(parsed.tracks) { done, total ->
                                            progress = done to total
                                        }
                                        matchedResults = matched
                                        diagReport = ExternalPlaylistTools.diagnose(matched)
                                    } catch (e: CancellationException) {
                                        statusMessage = strings("已取消解析。")
                                    } catch (e: Exception) {
                                        errorMessage = e.message ?: strings("解析外部歌单失败。")
                                    } finally {
                                        progress = null
                                        busy = false
                                    }
                                }
                            },
                        ) { Text("解析并匹配") }
                        if (busy) {
                            OutlinedButton(onClick = { activeJob?.cancel() }) { Text("停止") }
                        }
                        if (sourceLabel.isNotBlank() && !busy) {
                            RawText(sourceLabel, fontSize = 12.sp, color = colors.onSurfaceVariant)
                        }
                    }
                }

                progress?.let { (done, total) ->
                    LinearProgressIndicator(
                        progress = { done.toFloat() / total.coerceAtLeast(1) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text("正在匹配 $done / $total 首…", fontSize = 12.sp, color = colors.onSurfaceVariant)
                } ?: if (busy) {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                } else Unit

                statusMessage?.let { RawText(it, fontSize = 12.sp, color = colors.primary) }
                errorMessage?.let { RawText(it, fontSize = 12.sp, color = colors.error) }

                diagReport?.let { report ->
                    Surface(
                        shape = RoundedCornerShape(14.dp),
                        color = colors.surfaceVariant.copy(alpha = 0.48f),
                        modifier = Modifier.fillMaxWidth()
                            .border(1.dp, colors.outlineVariant, RoundedCornerShape(14.dp)),
                    ) {
                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                PlayerIcon(Glyph.Check, null, colors.primary, 16)
                                Text("体检结果", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                                Spacer(Modifier.weight(1f))
                                Text("共 ${report.totalCount} 首 · 可用 ${report.cleanCount} 首", fontSize = 12.sp, color = colors.primary)
                            }
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                AssistChip(onClick = {}, label = { Text("有效 ${report.cleanCount}") })
                                AssistChip(onClick = {}, label = { Text("重复 ${report.duplicateIndices.size}") })
                                AssistChip(onClick = {}, label = { Text("未匹配 ${report.unmatchedIndices.size}") })
                                if (report.regionHintIndices.isNotEmpty()) {
                                    AssistChip(onClick = {}, label = { Text("地区受限提示 ${report.regionHintIndices.size}") })
                                }
                            }
                            if (report.duplicateIndices.isNotEmpty()) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Checkbox(checked = excludeDuplicates, onCheckedChange = { excludeDuplicates = it })
                                    Text("保存或播放时自动去除重复曲目", fontSize = 12.sp)
                                }
                            }
                            OutlinedTextField(
                                value = playlistName,
                                onValueChange = { playlistName = it },
                                label = { Text("本地歌单名称") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                }

                LazyColumn(
                    Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    itemsIndexed(matchedResults) { idx, row ->
                        val isDup = idx in dupSet
                        val badge = when {
                            row.status == MatchStatus.REGION_HINT -> "地区受限"
                            row.status == MatchStatus.UNMATCHED || row.matched == null -> "未匹配"
                            isDup -> "重复"
                            else -> "已匹配"
                        }
                        val badgeColor = when (badge) {
                            "已匹配" -> colors.primary
                            "重复" -> colors.tertiary
                            else -> colors.error
                        }
                        Row(
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp))
                                .background(colors.surfaceVariant.copy(alpha = 0.28f))
                                .padding(horizontal = 10.dp, vertical = 7.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f)) {
                                RawText(
                                    row.matched?.title ?: row.source.title,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val artist = row.matched?.artist?.ifBlank { row.source.artist } ?: row.source.artist
                                if (artist.isNotBlank()) {
                                    RawText(
                                        artist,
                                        fontSize = 11.sp,
                                        color = colors.onSurfaceVariant,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            Spacer(Modifier.width(8.dp))
                            Text(badge, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = badgeColor)
                        }
                    }
                }

                if (cleanTracks.isNotEmpty()) {
                    FlowRow(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        OutlinedButton(
                            enabled = !busy,
                            onClick = {
                                vm.enqueueAll(cleanTracks)
                                android.widget.Toast.makeText(
                                    context,
                                    strings("已加入队列 · ${cleanTracks.size} 首"),
                                    android.widget.Toast.LENGTH_SHORT,
                                ).show()
                                onDismiss()
                            },
                        ) { Text("加入队列") }
                        OutlinedButton(
                            enabled = !busy,
                            onClick = {
                                vm.play(cleanTracks.first(), cleanTracks)
                                onDismiss()
                            },
                        ) { Text("播放全部") }
                        Button(
                            enabled = !busy,
                            onClick = {
                                scope.launch {
                                    busy = true
                                    try {
                                        val saved = vm.saveLocalPlaylist(
                                            name = playlistName.ifBlank { "导入歌单" },
                                            source = sourceLabel.ifBlank { "外部导入" },
                                            tracks = cleanTracks,
                                        )
                                        android.widget.Toast.makeText(
                                            context,
                                            strings("已保存本地歌单：${saved.name}"),
                                            android.widget.Toast.LENGTH_SHORT,
                                        ).show()
                                        onSavedLocalPlaylist?.invoke()
                                        onDismiss()
                                    } catch (e: CancellationException) {
                                        throw e
                                    } catch (_: Exception) {
                                        errorMessage = strings("保存本地歌单失败。")
                                    } finally {
                                        busy = false
                                    }
                                }
                            },
                        ) { Text("保存为本地歌单") }
                    }
                }
            }
        }
    }
}
