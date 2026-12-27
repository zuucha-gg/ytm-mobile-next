package app.ytmdesk.android.ui

import app.ytmdesk.android.ui.DeskText as Text
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.ytmdesk.android.catalog.Track
import app.ytmdesk.android.lyrics.LyricTimingLogic
import app.ytmdesk.android.lyrics.TimingLine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.util.Locale

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun LyricTimingEditorDialog(
    track: Track,
    initialDraft: String,
    playing: Boolean,
    positionMs: Long,
    offsetMs: Int,
    onOffsetChange: (Int) -> Unit,
    onTogglePlay: () -> Unit,
    onSave: suspend (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val strings = LocalDeskStrings.current
    val colors = MaterialTheme.colorScheme
    val scope = rememberCoroutineScope()
    var editorTab by remember { mutableIntStateOf(0) }
    var lrcDraft by remember(track.id, initialDraft) { mutableStateOf(initialDraft) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    val timingLines = remember(track.id, initialDraft) {
        mutableStateListOf<TimingLine>().apply { addAll(LyricTimingLogic.parseTimingLines(initialDraft)) }
    }
    var focusIdx by remember { mutableIntStateOf(0) }

    Dialog(onDismissRequest = { if (!saving) onDismiss() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.widthIn(max = 580.dp).fillMaxWidth(.95f).fillMaxHeight(.90f),
            shape = RoundedCornerShape(24.dp),
            color = colors.surface,
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                RawText(
                    "${strings("歌词时间轴编辑器")} · ${track.title}",
                    fontWeight = FontWeight.Bold,
                    fontSize = 17.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                // Per-track Global Offset Section (-5000ms to +5000ms)
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = colors.surfaceVariant.copy(alpha = 0.45f),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Text("全局歌词偏移", fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f))
                            RawText(
                                LyricTimingLogic.formatOffsetMs(offsetMs),
                                fontWeight = FontWeight.Bold,
                                fontSize = 13.sp,
                                color = colors.primary,
                            )
                        }
                        DeskSlider(
                            value = offsetMs.coerceIn(LyricTimingLogic.MIN_OFFSET_MS, LyricTimingLogic.MAX_OFFSET_MS).toFloat(),
                            onValueChange = { raw ->
                                val snapped = ((raw / 50f).toInt() * 50)
                                onOffsetChange(LyricTimingLogic.clampOffset(snapped))
                            },
                            valueRange = LyricTimingLogic.MIN_OFFSET_MS.toFloat()..LyricTimingLogic.MAX_OFFSET_MS.toFloat(),
                        )
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            listOf(-500 to "-500ms", -100 to "-100ms").forEach { (delta, label) ->
                                OutlinedButton(
                                    onClick = { onOffsetChange(LyricTimingLogic.adjustOffset(offsetMs, delta)) },
                                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                                    modifier = Modifier.height(32.dp),
                                ) { RawText(label, fontSize = 11.sp) }
                            }
                            FilledTonalButton(
                                onClick = { onOffsetChange(0) },
                                enabled = offsetMs != 0,
                                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                                modifier = Modifier.height(32.dp),
                            ) { Text("重置", fontSize = 11.sp) }
                            listOf(100 to "+100ms", 500 to "+500ms").forEach { (delta, label) ->
                                OutlinedButton(
                                    onClick = { onOffsetChange(LyricTimingLogic.adjustOffset(offsetMs, delta)) },
                                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                                    modifier = Modifier.height(32.dp),
                                ) { RawText(label, fontSize = 11.sp) }
                            }
                        }
                    }
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = editorTab == 0, onClick = {
                        if (editorTab == 1) {
                            timingLines.clear()
                            timingLines.addAll(LyricTimingLogic.parseTimingLines(lrcDraft))
                            focusIdx = focusIdx.coerceIn(0, (timingLines.size - 1).coerceAtLeast(0))
                        }
                        editorTab = 0
                    }, label = { Text("逐行时间轴") })
                    FilterChip(selected = editorTab == 1, onClick = {
                        if (editorTab == 0 && timingLines.isNotEmpty()) {
                            lrcDraft = LyricTimingLogic.formatTimingLines(timingLines)
                        }
                        editorTab = 1
                    }, label = { Text("LRC 源码编辑") })
                }

                if (editorTab == 0) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = onTogglePlay) { Text(if (playing) "暂停播放" else "开始播放") }
                        RawText(formatShortTime(positionMs), fontWeight = FontWeight.SemiBold, color = colors.primary)
                        Spacer(Modifier.weight(1f))
                        Button(
                            enabled = focusIdx in timingLines.indices,
                            onClick = {
                                if (focusIdx in timingLines.indices) {
                                    timingLines[focusIdx] = timingLines[focusIdx].copy(timeMs = positionMs.coerceAtLeast(0L))
                                    if (focusIdx + 1 < timingLines.size) focusIdx++
                                }
                            },
                        ) { Text("敲击打轴") }
                    }
                    LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        itemsIndexed(timingLines) { idx, item ->
                            val focused = idx == focusIdx
                            Row(
                                Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp))
                                    .background(if (focused) colors.primaryContainer else Color.Transparent)
                                    .clickable { focusIdx = idx }
                                    .padding(horizontal = 8.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                val tLabel = item.timeMs?.let {
                                    String.format(Locale.US, "[%02d:%02d.%01d]", it / 60_000, (it % 60_000) / 1000, (it % 1000) / 100)
                                } ?: "[--:--.-]"
                                RawText(
                                    tLabel,
                                    fontSize = 11.sp,
                                    color = if (item.timeMs != null) colors.primary else colors.onSurfaceVariant,
                                    modifier = Modifier.width(68.dp),
                                )
                                RawText(
                                    item.text.ifBlank { "—" },
                                    Modifier.weight(1f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    fontSize = 13.sp,
                                )
                                TextButton(
                                    onClick = {
                                        val nextV = when (item.voice) { "" -> "v2"; "v2" -> "bg"; else -> "" }
                                        timingLines[idx] = item.copy(voice = nextV)
                                    },
                                    contentPadding = PaddingValues(horizontal = 4.dp),
                                ) {
                                    Text(when (item.voice) { "v2" -> "对唱"; "bg" -> "和声"; else -> "主唱" }, fontSize = 11.sp)
                                }
                                TextButton(
                                    onClick = {
                                        timingLines[idx] = item.copy(timeMs = ((item.timeMs ?: positionMs) - 100L).coerceAtLeast(0L))
                                    },
                                    contentPadding = PaddingValues(horizontal = 4.dp),
                                ) { RawText("-0.1s", fontSize = 11.sp) }
                                TextButton(
                                    onClick = {
                                        timingLines[idx] = item.copy(timeMs = (item.timeMs ?: positionMs) + 100L)
                                    },
                                    contentPadding = PaddingValues(horizontal = 4.dp),
                                ) { RawText("+0.1s", fontSize = 11.sp) }
                            }
                        }
                    }
                } else {
                    OutlinedTextField(
                        value = lrcDraft,
                        onValueChange = { lrcDraft = it; errorMessage = null },
                        modifier = Modifier.fillMaxWidth().weight(1f),
                        label = { Text("输入 [mm:ss.xx] 或 [mm:ss.xx]v2:/bg: 歌词") },
                    )
                }

                errorMessage?.let { Text(it, color = colors.error, fontSize = 12.sp) }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = onDismiss, enabled = !saving) { Text("取消") }
                    Spacer(Modifier.width(8.dp))
                    Button(
                        enabled = !saving,
                        onClick = {
                            val finalRaw = if (editorTab == 0 && timingLines.isNotEmpty()) {
                                LyricTimingLogic.formatTimingLines(timingLines)
                            } else lrcDraft
                            saving = true
                            scope.launch {
                                try {
                                    onSave(finalRaw)
                                    onDismiss()
                                } catch (e: CancellationException) {
                                    throw e
                                } catch (e: Exception) {
                                    errorMessage = e.message ?: "无法解析或保存该 LRC。"
                                } finally {
                                    saving = false
                                }
                            }
                        },
                    ) { Text("保存并固定") }
                }
            }
        }
    }
}

private fun formatShortTime(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return String.format(Locale.US, "%d:%02d", totalSec / 60, totalSec % 60)
}
