package app.ytmdesk.android.ui

import app.ytmdesk.android.ui.DeskText as Text
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.text.StaticLayout
import android.text.TextPaint
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import app.ytmdesk.android.catalog.Track
import app.ytmdesk.android.lyrics.LyricLine
import coil3.ImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

internal enum class LyricPosterStyle(val id: String, val label: String) {
    DarkEditorial("dark", "深色杂志"),
    AlbumBlur("blur", "封面模糊"),
    WarmPaper("paper", "暖白纸张"),
    Glass("glass", "毛玻璃"),
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ShareLyricsDialog(
    track: Track,
    lines: List<LyricLine>,
    initialIndex: Int,
    theme: DeskTheme,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val strings = LocalDeskStrings.current
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    val selectedIndices = remember(track.id) {
        mutableStateListOf<Int>().apply {
            val start = initialIndex.coerceIn(0, (lines.size - 1).coerceAtLeast(0))
            if (lines.isNotEmpty()) {
                add(start)
                if (start + 1 < lines.size) add(start + 1)
            }
        }
    }
    var posterStyle by remember { mutableStateOf(LyricPosterStyle.DarkEditorial) }
    var busy by remember { mutableStateOf(false) }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.widthIn(max = 560.dp).fillMaxWidth(.94f).fillMaxHeight(.88f),
            shape = RoundedCornerShape(24.dp),
            color = colors.surface,
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(LocalDeskStrings.current("生成歌词分享海报"), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text("选择 1–6 行歌词并生成高清图片分享（已选 ${selectedIndices.size} 行）。", fontSize = 12.sp, color = colors.onSurfaceVariant)

                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    LyricPosterStyle.entries.forEach { style ->
                        FilterChip(
                            selected = posterStyle == style,
                            onClick = { posterStyle = style },
                            label = { Text(style.label) },
                        )
                    }
                }

                val previewBg = when (posterStyle) {
                    LyricPosterStyle.WarmPaper -> Brush.linearGradient(listOf(Color(0xFFF6F1E7), Color(0xFFEAE2D3)))
                    LyricPosterStyle.AlbumBlur -> Brush.linearGradient(listOf(theme.panel.copy(alpha = 0.92f), Color(0xFF101218)))
                    LyricPosterStyle.Glass -> Brush.linearGradient(listOf(theme.accent.copy(alpha = 0.42f), theme.background))
                    LyricPosterStyle.DarkEditorial -> Brush.linearGradient(listOf(Color(0xFF17181E), Color(0xFF0A0A0E)))
                }
                val previewInk = if (posterStyle == LyricPosterStyle.WarmPaper) Color(0xFF231F1C) else Color.White
                Box(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                        .background(previewBg)
                        .border(
                            1.dp,
                            if (posterStyle == LyricPosterStyle.Glass) Color.White.copy(alpha = 0.28f) else colors.outlineVariant,
                            RoundedCornerShape(18.dp),
                        )
                        .padding(16.dp),
                ) {
                    Column(
                        modifier = if (posterStyle == LyricPosterStyle.Glass) {
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
                                .background(Color.White.copy(alpha = 0.12f))
                                .border(1.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(14.dp))
                                .padding(12.dp)
                        } else Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        val chosen = selectedIndices.sorted().mapNotNull { lines.getOrNull(it) }
                        if (chosen.isEmpty()) {
                            Text(LocalDeskStrings.current("请在下方勾选至少一行歌词"), color = previewInk.copy(alpha = .6f), fontSize = 14.sp)
                        } else {
                            chosen.forEach { line ->
                                RawText(line.text.ifBlank { "—" }, color = previewInk, fontWeight = FontWeight.Bold, fontSize = 17.sp, lineHeight = 23.sp)
                                line.translation?.takeIf { it.isNotBlank() }?.let { tr ->
                                    RawText(tr, color = previewInk.copy(alpha = .72f), fontSize = 13.sp)
                                }
                            }
                        }
                        HorizontalDivider(color = previewInk.copy(alpha = .15f))
                        RawText("${track.title} — ${track.artist}", color = previewInk.copy(alpha = .85f), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }

                LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    itemsIndexed(lines, key = { idx, _ -> idx }) { idx, line ->
                        if (line.text.isBlank()) return@itemsIndexed
                        val checked = idx in selectedIndices
                        Row(
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                                .background(if (checked) colors.primaryContainer else Color.Transparent)
                                .clickable {
                                    if (checked) selectedIndices.remove(idx)
                                    else if (selectedIndices.size < 6) selectedIndices.add(idx)
                                    else android.widget.Toast.makeText(context, strings("最多选择 6 行歌词"), android.widget.Toast.LENGTH_SHORT).show()
                                }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Checkbox(checked = checked, onCheckedChange = null)
                            Spacer(Modifier.width(8.dp))
                            Column(Modifier.weight(1f)) {
                                RawText(line.text, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                line.translation?.takeIf { it.isNotBlank() }?.let {
                                    RawText(it, fontSize = 12.sp, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }

                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = onDismiss, enabled = !busy) { Text(LocalDeskStrings.current("取消")) }
                    Spacer(Modifier.width(6.dp))
                    OutlinedButton(
                        enabled = !busy && selectedIndices.isNotEmpty(),
                        onClick = {
                            busy = true
                            scope.launch {
                                val chosen = selectedIndices.sorted().mapNotNull { lines.getOrNull(it) }
                                val saved = saveLyricPosterToGallery(context, track, chosen, posterStyle, theme)
                                busy = false
                                android.widget.Toast.makeText(
                                    context,
                                    strings(if (saved) "歌词海报已保存到相册" else "保存到相册失败"),
                                    android.widget.Toast.LENGTH_SHORT,
                                ).show()
                            }
                        },
                    ) { Text(LocalDeskStrings.current("保存至相册")) }
                    Spacer(Modifier.width(6.dp))
                    Button(
                        enabled = !busy && selectedIndices.isNotEmpty(),
                        onClick = {
                            busy = true
                            scope.launch {
                                val chosen = selectedIndices.sorted().mapNotNull { lines.getOrNull(it) }
                                val file = renderLyricCardPng(context, track, chosen, posterStyle, theme)
                                busy = false
                                if (file != null) {
                                    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                                    val share = Intent(Intent.ACTION_SEND).apply {
                                        type = "image/png"
                                        putExtra(Intent.EXTRA_STREAM, uri)
                                        putExtra(Intent.EXTRA_TEXT, "${track.title} — ${track.artist}")
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    }
                                    context.startActivity(Intent.createChooser(share, strings("分享歌词海报")))
                                    onDismiss()
                                } else {
                                    android.widget.Toast.makeText(context, strings("生成图片失败"), android.widget.Toast.LENGTH_SHORT).show()
                                }
                            }
                        },
                    ) { Text(if (busy) "正在生成…" else "生成并分享") }
                }
            }
        }
    }
}

private suspend fun renderLyricPosterBitmap(
    context: Context,
    track: Track,
    lines: List<LyricLine>,
    style: LyricPosterStyle,
    theme: DeskTheme,
): Bitmap? = withContext(Dispatchers.IO) {
    runCatching {
        val coverBmp = if (track.artwork.isNotBlank()) {
            runCatching {
                val res = ImageLoader(context).execute(
                    ImageRequest.Builder(context).data(track.artwork).size(512).allowHardware(false).build()
                ) as? SuccessResult
                res?.image?.toBitmap()
            }.getOrNull()
        } else null

        val width = 1080
        val pad = 84
        val cardInset = if (style == LyricPosterStyle.Glass) 52f else 0f
        val innerPad = if (style == LyricPosterStyle.Glass) pad + 32 else pad
        val contentWidth = width - innerPad * 2
        val isLight = style == LyricPosterStyle.WarmPaper
        val textColor = if (isLight) android.graphics.Color.parseColor("#231F1C") else android.graphics.Color.WHITE
        val subColor = if (isLight) android.graphics.Color.parseColor("#6E655B") else android.graphics.Color.argb(195, 255, 255, 255)
        val accentColor = theme.accent.toArgbInt()

        val mainPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = textColor
            textSize = 52f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val transPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = subColor
            textSize = 36f
        }
        val layouts = lines.map { line ->
            val l1 = StaticLayout.Builder.obtain(line.text, 0, line.text.length, mainPaint, contentWidth)
                .setLineSpacing(10f, 1f).build()
            val l2 = line.translation?.takeIf { it.isNotBlank() }?.let { tr ->
                StaticLayout.Builder.obtain(tr, 0, tr.length, transPaint, contentWidth)
                    .setLineSpacing(6f, 1f).build()
            }
            l1 to l2
        }

        val lyricsHeight = layouts.sumOf { (l1, l2) -> l1.height + (l2?.height?.plus(12) ?: 0) + 34 }
        val headerHeight = 200
        val footerHeight = 140
        val totalHeight = (innerPad + headerHeight + lyricsHeight + footerHeight + innerPad).coerceAtLeast(1080)

        val bmp = Bitmap.createBitmap(width, totalHeight, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)

        when (style) {
            LyricPosterStyle.WarmPaper -> {
                val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = LinearGradient(
                        0f, 0f, width.toFloat(), totalHeight.toFloat(),
                        android.graphics.Color.parseColor("#F7F2E8"),
                        android.graphics.Color.parseColor("#E8DFCF"),
                        Shader.TileMode.CLAMP,
                    )
                }
                canvas.drawRect(0f, 0f, width.toFloat(), totalHeight.toFloat(), bgPaint)
                val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.style = Paint.Style.STROKE
                    strokeWidth = 3f
                    color = android.graphics.Color.argb(40, 35, 31, 28)
                }
                canvas.drawRoundRect(RectF(36f, 36f, width - 36f, totalHeight - 36f), 28f, 28f, borderPaint)
            }
            LyricPosterStyle.AlbumBlur -> {
                val basePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = LinearGradient(0f, 0f, width.toFloat(), totalHeight.toFloat(), theme.panel.toArgbInt(), android.graphics.Color.parseColor("#0D0F14"), Shader.TileMode.CLAMP)
                }
                canvas.drawRect(0f, 0f, width.toFloat(), totalHeight.toFloat(), basePaint)
                if (coverBmp != null) {
                    val soft = createSoftBlurredBitmap(coverBmp, 36)
                    val dst = RectF(-60f, -60f, width + 60f, totalHeight + 60f)
                    canvas.drawBitmap(soft, null, dst, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
                    if (soft !== coverBmp) soft.recycle()
                }
                val scrimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = LinearGradient(
                        0f, 0f, 0f, totalHeight.toFloat(),
                        android.graphics.Color.argb(145, 10, 12, 18),
                        android.graphics.Color.argb(215, 8, 9, 14),
                        Shader.TileMode.CLAMP,
                    )
                }
                canvas.drawRect(0f, 0f, width.toFloat(), totalHeight.toFloat(), scrimPaint)
            }
            LyricPosterStyle.Glass -> {
                val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = LinearGradient(
                        0f, 0f, width.toFloat(), totalHeight.toFloat(),
                        theme.panel.toArgbInt(),
                        theme.background.toArgbInt(),
                        Shader.TileMode.CLAMP,
                    )
                }
                canvas.drawRect(0f, 0f, width.toFloat(), totalHeight.toFloat(), bgPaint)
                if (coverBmp != null) {
                    val soft = createSoftBlurredBitmap(coverBmp, 28)
                    canvas.drawBitmap(soft, null, RectF(-40f, -40f, width + 40f, totalHeight + 40f), Paint(Paint.FILTER_BITMAP_FLAG).apply { alpha = 150 })
                    if (soft !== coverBmp) soft.recycle()
                }
                val glowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = RadialGradient(width * 0.25f, totalHeight * 0.2f, width * 0.85f, android.graphics.Color.argb(95, android.graphics.Color.red(accentColor), android.graphics.Color.green(accentColor), android.graphics.Color.blue(accentColor)), android.graphics.Color.TRANSPARENT, Shader.TileMode.CLAMP)
                }
                canvas.drawRect(0f, 0f, width.toFloat(), totalHeight.toFloat(), glowPaint)
                val glassRect = RectF(cardInset, cardInset, width - cardInset, totalHeight - cardInset)
                val glassFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = android.graphics.Color.argb(118, 16, 18, 26)
                }
                val glassStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.style = Paint.Style.STROKE
                    strokeWidth = 2.5f
                    color = android.graphics.Color.argb(72, 255, 255, 255)
                }
                canvas.drawRoundRect(glassRect, 44f, 44f, glassFill)
                canvas.drawRoundRect(glassRect, 44f, 44f, glassStroke)
            }
            LyricPosterStyle.DarkEditorial -> {
                val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = LinearGradient(
                        0f, 0f, width.toFloat(), totalHeight.toFloat(),
                        android.graphics.Color.parseColor("#181920"),
                        android.graphics.Color.parseColor("#0A0B0F"),
                        Shader.TileMode.CLAMP,
                    )
                }
                canvas.drawRect(0f, 0f, width.toFloat(), totalHeight.toFloat(), bgPaint)
                val barPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = accentColor }
                canvas.drawRoundRect(RectF(innerPad.toFloat(), innerPad + headerHeight - 8f, innerPad + 8f, totalHeight - innerPad - footerHeight.toFloat()), 4f, 4f, barPaint)
            }
        }

        // Header: Artwork + Track metadata
        var curY = innerPad.toFloat()
        val artSize = 136f
        if (coverBmp != null) {
            val dst = RectF(innerPad.toFloat(), curY, innerPad + artSize, curY + artSize)
            val clipPath = Path().apply { addRoundRect(dst, 24f, 24f, Path.Direction.CW) }
            canvas.save()
            canvas.clipPath(clipPath)
            canvas.drawBitmap(coverBmp, null, dst, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
            canvas.restore()
        }
        val titleX = if (coverBmp != null) innerPad + artSize + 32f else innerPad.toFloat()
        val titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = textColor
            textSize = 40f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val artistPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = subColor
            textSize = 30f
        }
        canvas.drawText(track.title.take(32), titleX, curY + 56f, titlePaint)
        canvas.drawText(track.artist.take(40), titleX, curY + 104f, artistPaint)

        curY += headerHeight
        val lyricLeft = if (style == LyricPosterStyle.DarkEditorial) innerPad + 28f else innerPad.toFloat()
        layouts.forEach { (l1, l2) ->
            canvas.save()
            canvas.translate(lyricLeft, curY)
            l1.draw(canvas)
            canvas.restore()
            curY += l1.height + 12f
            if (l2 != null) {
                canvas.save()
                canvas.translate(lyricLeft, curY)
                l2.draw(canvas)
                canvas.restore()
                curY += l2.height + 22f
            } else {
                curY += 16f
            }
        }

        val dividerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.argb(48, android.graphics.Color.red(textColor), android.graphics.Color.green(textColor), android.graphics.Color.blue(textColor))
            strokeWidth = 2f
        }
        val footY = totalHeight - innerPad - 40f
        canvas.drawLine(innerPad.toFloat(), footY - 36f, (width - innerPad).toFloat(), footY - 36f, dividerPaint)
        val badgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = subColor
            textSize = 28f
        }
        val shareFooter = "YTM Desk Next · ${DeskStrings.load(context, DeskLanguage.load(context))("歌词海报")}"
        canvas.drawText(shareFooter, innerPad.toFloat(), footY, badgePaint)
        bmp
    }.getOrNull()
}

private fun createSoftBlurredBitmap(source: Bitmap, downscaleSize: Int): Bitmap {
    val small = Bitmap.createScaledBitmap(source, downscaleSize.coerceAtLeast(8), downscaleSize.coerceAtLeast(8), true)
    return Bitmap.createScaledBitmap(small, 256, 256, true).also {
        if (small !== source) small.recycle()
    }
}

private suspend fun renderLyricCardPng(
    context: Context,
    track: Track,
    lines: List<LyricLine>,
    style: LyricPosterStyle,
    theme: DeskTheme,
): File? = withContext(Dispatchers.IO) {
    val bmp = renderLyricPosterBitmap(context, track, lines, style, theme) ?: return@withContext null
    runCatching {
        val outFile = File(context.cacheDir, "share-lyrics-${System.currentTimeMillis()}.png")
        outFile.outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 95, it) }
        outFile
    }.also { bmp.recycle() }.getOrNull()
}

private suspend fun saveLyricPosterToGallery(
    context: Context,
    track: Track,
    lines: List<LyricLine>,
    style: LyricPosterStyle,
    theme: DeskTheme,
): Boolean = withContext(Dispatchers.IO) {
    val bmp = renderLyricPosterBitmap(context, track, lines, style, theme) ?: return@withContext false
    try {
        val safeTitle = track.title.replace(Regex("[^A-Za-z0-9\\u4e00-\\u9fa5_-]+"), "_").take(36).ifBlank { "lyrics" }
        val fileName = "YTMDesk_${safeTitle}_${System.currentTimeMillis()}.png"
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/YTM Desk")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return@withContext false
        val ok = runCatching {
            resolver.openOutputStream(uri)?.use { out ->
                bmp.compress(Bitmap.CompressFormat.PNG, 95, out)
            } ?: false
        }.getOrDefault(false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            if (ok) {
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } else {
                resolver.delete(uri, null, null)
            }
        }
        ok
    } catch (_: Exception) {
        false
    } finally {
        bmp.recycle()
    }
}

private fun Color.toArgbInt(): Int = android.graphics.Color.argb(
    (alpha * 255).toInt(),
    (red * 255).toInt(),
    (green * 255).toInt(),
    (blue * 255).toInt(),
)
