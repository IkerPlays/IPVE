package com.ikerplays.ipve

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.text.SpannableString
import android.text.Spanned
import android.text.style.AbsoluteSizeSpan
import android.text.style.BackgroundColorSpan
import android.text.style.ForegroundColorSpan
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.OverlaySettings
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Brightness
import androidx.media3.effect.Contrast
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.HslAdjustment
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.RgbFilter
import androidx.media3.effect.RgbMatrix
import androidx.media3.effect.ScaleAndRotateTransformation
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.effect.TextOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Exporta el proyecto con Media3 Transformer: decodificación y codificación
 * por hardware (MediaCodec) y efectos procesados en la GPU (OpenGL).
 */
@UnstableApi
class ExportEngine(
    private val context: Context,
    private val plan: Map<String, Any?>,
    private val channel: MethodChannel,
    private val onFinished: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private var transformer: Transformer? = null
    private var result: MethodChannel.Result? = null
    private var done = false
    private var cancelled = false

    private fun num(m: Map<*, *>, k: String, d: Double = 0.0) = (m[k] as? Number)?.toDouble() ?: d
    private fun int(m: Map<*, *>, k: String, d: Int = 0) = (m[k] as? Number)?.toInt() ?: d
    private fun bool(m: Map<*, *>, k: String) = m[k] as? Boolean ?: false
    private fun str(m: Map<*, *>, k: String) = m[k] as String

    fun start(res: MethodChannel.Result) {
        result = res
        try {
            val w = int(plan, "width")
            val h = int(plan, "height")
            val fps = int(plan, "fps", 30)
            val hevc = bool(plan, "hevc")
            val bitrate = int(plan, "bitrate", 8_000_000)
            val totalMs = (plan["totalMs"] as Number).toLong()

            @Suppress("UNCHECKED_CAST")
            val clips = plan["clips"] as List<Map<String, Any?>>
            @Suppress("UNCHECKED_CAST")
            val texts = (plan["texts"] as? List<Map<String, Any?>>) ?: emptyList()
            @Suppress("UNCHECKED_CAST")
            val audios = (plan["audios"] as? List<Map<String, Any?>>) ?: emptyList()

            // --- Secuencia principal ---
            val items = clips.map { buildClip(it, w, h, fps) }
            val videoSeq = EditedMediaItemSequence.Builder(items)
                .experimentalSetForceAudioTrack(true).build()
            val sequences = mutableListOf(videoSeq)

            // --- Audio extra: una secuencia por pista con huecos ---
            for (a in audios) {
                val startMs = (a["startMs"] as Number).toLong()
                val inMs = (a["inMs"] as Number).toLong()
                val outMs = (a["outMs"] as Number).toLong()
                val item = MediaItem.Builder()
                    .setUri(Uri.fromFile(File(str(a, "path"))))
                    .setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder()
                            .setStartPositionMs(inMs).setEndPositionMs(outMs).build()
                    ).build()
                val edited = EditedMediaItem.Builder(item)
                    .setRemoveVideo(true)
                    .setEffects(Effects(listOf(volumeProcessor(num(a, "volume", 1.0).toFloat())), emptyList()))
                    .build()
                val b = EditedMediaItemSequence.Builder(emptyList<EditedMediaItem>())
                if (startMs > 0) b.addGap(startMs * 1000)
                b.addItem(edited)
                sequences.add(b.build())
            }

            // --- Efectos globales: fps + textos ---
            val global = mutableListOf<Effect>()
            global.add(FrameDropEffect.createDefaultFrameDropEffect(fps.toFloat()))
            val overlays = texts.filter { str(it, "text").isNotBlank() }.map { buildText(it, w, h) }
            if (overlays.isNotEmpty()) global.add(OverlayEffect(overlays))

            val composition = Composition.Builder(sequences)
                .setEffects(Effects(emptyList(), global))
                .build()

            val encoderFactory = DefaultEncoderFactory.Builder(context)
                .setRequestedVideoEncoderSettings(
                    VideoEncoderSettings.Builder().setBitrate(bitrate).build()
                )
                .setEnableFallback(true)
                .build()

            val t = Transformer.Builder(context)
                .setVideoMimeType(if (hevc) MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoderFactory)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        finish { it.success(null) }
                    }

                    override fun onError(
                        composition: Composition,
                        exportResult: ExportResult,
                        exportException: ExportException
                    ) {
                        if (cancelled) finish { it.error("cancelled", "cancelado", null) }
                        else finish {
                            it.error(
                                "export_failed",
                                "${exportException.errorCodeName}: ${exportException.message}",
                                null
                            )
                        }
                    }
                })
                .build()
            transformer = t
            File(str(plan, "output")).apply { parentFile?.mkdirs(); delete() }
            t.start(composition, str(plan, "output"))
            pollProgress(totalMs)
        } catch (e: Throwable) {
            finish { it.error("export_failed", e.message ?: e.toString(), null) }
        }
    }

    private fun finish(block: (MethodChannel.Result) -> Unit) {
        if (done) return
        done = true
        main.removeCallbacksAndMessages(null)
        onFinished()
        result?.let(block)
    }

    fun cancel() {
        cancelled = true
        transformer?.cancel()
        finish { it.error("cancelled", "cancelado", null) }
    }

    private fun pollProgress(totalMs: Long) {
        val holder = ProgressHolder()
        val tick = object : Runnable {
            override fun run() {
                if (done) return
                val st = transformer?.getProgress(holder)
                if (st == Transformer.PROGRESS_STATE_AVAILABLE) {
                    channel.invokeMethod("exportProgress", holder.progress / 100.0)
                }
                main.postDelayed(this, 250)
            }
        }
        main.postDelayed(tick, 250)
    }

    // ---------------------------------------------------------------------

    private fun volumeProcessor(volume: Float): AudioProcessor {
        val p = ChannelMixingAudioProcessor()
        for (ch in 1..2) {
            p.putChannelMixingMatrix(ChannelMixingMatrix.create(ch, ch).scaleBy(volume))
        }
        return p
    }

    private fun buildClip(c: Map<String, Any?>, w: Int, h: Int, fps: Int): EditedMediaItem {
        val isImage = str(c, "kind") == "image"
        val inMs = (c["inMs"] as Number).toLong()
        val outMs = (c["outMs"] as Number).toLong()
        val speed = num(c, "speed", 1.0).toFloat()
        val uri = Uri.fromFile(File(str(c, "path")))

        val mib = MediaItem.Builder().setUri(uri)
        if (isImage) {
            mib.setImageDurationMs(outMs - inMs)
        } else {
            mib.setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(inMs).setEndPositionMs(outMs).build()
            )
        }

        val video = mutableListOf<Effect>()
        val audio = mutableListOf<AudioProcessor>()

        if (!isImage && speed != 1f) {
            video.add(SpeedChangeEffect(speed))
            audio.add(SonicAudioProcessor().apply { setSpeed(speed); setPitch(1f) })
        }

        // Rotación / espejo
        val rot = int(c, "rotation")
        val flipH = bool(c, "flipH")
        val flipV = bool(c, "flipV")
        if (rot != 0 || flipH || flipV) {
            video.add(
                ScaleAndRotateTransformation.Builder()
                    .setScale(if (flipH) -1f else 1f, if (flipV) -1f else 1f)
                    .setRotationDegrees(-rot.toFloat())
                    .build()
            )
        }

        // Encuadre
        video.add(
            Presentation.createForWidthAndHeight(
                w, h,
                if (bool(c, "fill")) Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
                else Presentation.LAYOUT_SCALE_TO_FIT
            )
        )

        // Color
        @Suppress("UNCHECKED_CAST")
        val adj = (c["adjust"] as? Map<String, Any?>) ?: emptyMap()
        val brightness = num(adj, "brightness").toFloat()
        val contrast = num(adj, "contrast").toFloat()
        val saturation = num(adj, "saturation").toFloat()
        if (brightness != 0f) video.add(Brightness(brightness * 0.5f))
        if (contrast != 0f) video.add(Contrast(contrast))
        if (saturation != 0f) {
            video.add(HslAdjustment.Builder().adjustSaturation(saturation * 100f).build())
        }
        when (adj["preset"] as? String) {
            "bw" -> video.add(RgbFilter.createGrayscaleFilter())
            "sepia" -> video.add(matrixEffect(SEPIA))
            "vintage" -> video.add(matrixEffect(SEPIA))
            "cool" -> video.add(matrixEffect(floatArrayOf(
                0.92f, 0f, 0f, 0f,
                0f, 1f, 0f, 0f,
                0f, 0f, 1.12f, 0f,
                0f, 0f, 0f, 1f)))
            "warm" -> video.add(matrixEffect(floatArrayOf(
                1.12f, 0f, 0f, 0f,
                0f, 1.02f, 0f, 0f,
                0f, 0f, 0.9f, 0f,
                0f, 0f, 0f, 1f)))
        }

        // Fundidos (a negro) como RgbMatrix dependiente del tiempo
        val fadeIn = int(c, "fadeInMs").toLong()
        val fadeOut = int(c, "fadeOutMs").toLong()
        val durMs = ((outMs - inMs) / speed).toLong()
        if (fadeIn > 0 || fadeOut > 0) {
            video.add(RgbMatrix { tUs, _ ->
                val t = tUs / 1000.0
                var a = 1.0
                if (fadeIn > 0 && t < fadeIn) a = minOf(a, t / fadeIn)
                if (fadeOut > 0 && t > durMs - fadeOut) a = minOf(a, (durMs - t) / fadeOut)
                val k = a.coerceIn(0.0, 1.0).toFloat()
                floatArrayOf(k, 0f, 0f, 0f, 0f, k, 0f, 0f, 0f, 0f, k, 0f, 0f, 0f, 0f, 1f)
            })
        }

        val vol = num(c, "volume", 1.0).toFloat()
        if (vol != 1f) audio.add(volumeProcessor(vol))
        val hasAudio = bool(c, "hasAudio") && !isImage

        val b = EditedMediaItem.Builder(mib.build())
            .setRemoveAudio(!hasAudio)
            .setEffects(Effects(audio, video))
        if (isImage) b.setFrameRate(fps).setDurationUs((outMs - inMs) * 1000)
        return b.build()
    }

    private fun matrixEffect(m: FloatArray): Effect = RgbMatrix { _, _ -> m }

    private fun buildText(t: Map<String, Any?>, w: Int, h: Int): TextOverlay {
        val x = num(t, "x", 0.5).toFloat()
        val y = num(t, "y", 0.5).toFloat()
        val sizePx = (h * num(t, "size", 0.07)).toFloat().coerceAtLeast(8f)
        val startUs = (t["startMs"] as Number).toLong() * 1000
        val endUs = (t["endMs"] as Number).toLong() * 1000
        val color = (t["color"] as Number).toInt()
        val box = bool(t, "box")
        val text = str(t, "text")
        val settings = StaticOverlaySettings.Builder()
            .setOverlayFrameAnchor(0f, 0f)
            .setBackgroundFrameAnchor(x * 2f - 1f, 1f - y * 2f)
            .build()
        return object : TextOverlay() {
            override fun getText(presentationTimeUs: Long): SpannableString {
                if (presentationTimeUs < startUs || presentationTimeUs >= endUs) {
                    return SpannableString(" ").also {
                        it.setSpan(AbsoluteSizeSpan(1), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                }
                val s = SpannableString(text)
                s.setSpan(ForegroundColorSpan(color), 0, s.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                s.setSpan(AbsoluteSizeSpan(sizePx.toInt()), 0, s.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                if (box) s.setSpan(BackgroundColorSpan(0x8C000000.toInt()), 0, s.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                return s
            }

            override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings = settings
        }
    }

    companion object {
        // Matriz RGBA 4x4 (column-major) de sepia.
        private val SEPIA = floatArrayOf(
            0.393f, 0.349f, 0.272f, 0f,
            0.769f, 0.686f, 0.534f, 0f,
            0.189f, 0.168f, 0.131f, 0f,
            0f, 0f, 0f, 1f
        )
    }
}
