package ai.reveric

import android.annotation.TargetApi
import android.graphics.ImageFormat
import android.hardware.HardwareBuffer
import android.media.Image
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.roundToLong

// The engine owns each Image after pushImage. Only publish after the requested
// presentation timestamp reaches ImageReader, never on releaseOutputBuffer alone.
class ComposeTextures : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var registry: TextureRegistry
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val sessions = mutableMapOf<Long, Pair<TextureRegistry.ImageTextureEntry, Decoder>>()
    private var detached = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        registry = binding.textureRegistry
        channel = MethodChannel(binding.binaryMessenger, "reveric/compose_textures")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detached = true
        channel.setMethodCallHandler(null)
        for ((texture, decoder) in sessions.values) {
            texture.release()
            worker.execute { decoder.close() }
        }
        sessions.clear()
        worker.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29) {
            result.error("video_texture_unsupported", "Hardware buffer textures require Android 10", null)
            return
        }
        val id = call.argument<Number>("id")?.toLong()
        val session = sessions[id]
        when {
            call.method == "open" -> {
                val path = call.argument<String>("path")
                val fps = call.argument<Double>("fps")
                val w = call.argument<Int>("width")
                val h = call.argument<Int>("height")
                val bt709 = call.argument<Boolean>("bt709")
                val fullRange = call.argument<Boolean>("fullRange")
                if (path == null || fps == null || fps <= 0 || w == null || h == null ||
                    bt709 == null || fullRange == null) {
                    result.error("invalid_argument", "Missing video metadata", null)
                    return
                }
                val rotation = call.argument<Int>("rotation") ?: 0
                val tenBit = call.argument<Boolean>("tenBit") ?: false
                val vfr = call.argument<Boolean>("vfr") ?: false
                val texture = registry.createImageTexture()
                val decoder = Decoder(fps, vfr)
                sessions[texture.id()] = texture to decoder
                worker.execute {
                    try {
                        decoder.open(path, w, h, bt709, fullRange, rotation, tenBit)
                        main.post { if (!detached) result.success(texture.id()) }
                    } catch (e: Exception) {
                        decoder.close()
                        main.post {
                            if (!detached) {
                                sessions.remove(texture.id())
                                texture.release()
                                reportFailure(result, "Open", e)
                            }
                        }
                    }
                }
            }
            session == null -> result.error("invalid_argument", "Unknown texture", null)
            call.method == "close" -> {
                sessions.remove(id)
                session.first.release()
                worker.execute {
                    session.second.close()
                    main.post { if (!detached) result.success(null) }
                }
            }
            call.method == "read" -> {
                val frame = call.argument<Int>("frame") ?: return result.error("invalid_argument", "Missing frame", null)
                val timeUs = call.argument<Number>("timeUs")?.toLong()
                worker.execute {
                    try {
                        val image = session.second.read(frame, timeUs)
                        main.post {
                            if (detached || sessions[id] !== session) {
                                image?.close()
                                if (!detached) result.error("video_texture", "Texture closed during read", null)
                            } else {
                                if (image != null) session.first.pushImage(image)
                                result.success(null)
                            }
                        }
                    } catch (e: Exception) {
                        main.post {
                            if (!detached) reportFailure(result, "Frame $frame", e)
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private class UnsupportedVideo(message: String) : Exception(message)
    private class FrameFailure(message: String) : Exception(message)

    @TargetApi(29)
    private fun reportFailure(result: MethodChannel.Result, stage: String, e: Exception) {
        val code = when {
            e is UnsupportedVideo -> "video_texture_unsupported"
            e is MediaCodec.CodecException && (e.isTransient ||
                e.errorCode == MediaCodec.CodecException.ERROR_INSUFFICIENT_RESOURCE ||
                e.errorCode == MediaCodec.CodecException.ERROR_RECLAIMED) -> "video_texture_busy"
            else -> "video_texture"
        }
        val detail = when (e) {
            is UnsupportedVideo, is FrameFailure -> e.message
            is MediaCodec.CodecException -> e.diagnosticInfo
            else -> e.javaClass.simpleName
        }
        result.error(code, "$stage: $detail", null)
    }

    @TargetApi(29)
    private class Decoder(private val fps: Double, private val vfr: Boolean) {
        private val extractor = MediaExtractor()
        private var codec: MediaCodec? = null
        private var reader: ImageReader? = null
        private val ready = Semaphore(0)
        private var positionUs = -1L
        private var inputEnded = false
        private var outputEnded = false
        private var pendingIndex = -1
        private var pendingUs = -1L
        private var closed = false

        fun open(path: String, w: Int, h: Int, bt709: Boolean, fullRange: Boolean,
                 rotation: Int, tenBit: Boolean) {
            if (rotation % 90 != 0) throw UnsupportedVideo("Unsupported display rotation")
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).singleOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: throw UnsupportedVideo("Expected one video track")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val mime = requireNotNull(format.getString(MediaFormat.KEY_MIME))
            // The common Flutter GPU snapshot applies the display transform. Decode
            // into a native sampling surface in source orientation, with no CPU readback.
            format.setInteger(MediaFormat.KEY_ROTATION, 0)
            val swap = rotation % 180 != 0
            if (tenBit) {
                if (mime != MediaFormat.MIMETYPE_VIDEO_HEVC) throw UnsupportedVideo("Expected HEVC Main 10")
                format.setInteger(MediaFormat.KEY_PROFILE, CodecProfileLevel.HEVCProfileMain10)
            }
            // Avoid resolution-based color defaults for untagged HD and UHD sources.
            val standard = when {
                bt709 -> MediaFormat.COLOR_STANDARD_BT709
                format.getInteger(MediaFormat.KEY_COLOR_STANDARD, 0) == MediaFormat.COLOR_STANDARD_BT601_PAL ->
                    MediaFormat.COLOR_STANDARD_BT601_PAL
                else -> MediaFormat.COLOR_STANDARD_BT601_NTSC
            }
            format.setInteger(MediaFormat.KEY_COLOR_STANDARD, standard)
            format.setInteger(MediaFormat.KEY_COLOR_RANGE,
                if (fullRange) MediaFormat.COLOR_RANGE_FULL else MediaFormat.COLOR_RANGE_LIMITED)
            val info = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.firstOrNull {
                if (it.isEncoder || !it.isHardwareAccelerated || mime !in it.supportedTypes) {
                    return@firstOrNull false
                }
                val caps = it.getCapabilitiesForType(mime)
                (!tenBit || caps.profileLevels.any { level ->
                    level.profile == CodecProfileLevel.HEVCProfileMain10
                }) && caps.isFormatSupported(format)
            } ?: throw UnsupportedVideo("No hardware decoder for $mime ${w}x$h")
            val output = ImageReader.newInstance(
                if (swap) h else w, if (swap) w else h,
                ImageFormat.PRIVATE, 4, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE
            )
            reader = output
            output.setOnImageAvailableListener({ ready.release() }, Handler(Looper.getMainLooper()))
            val decoder = MediaCodec.createByCodecName(info.name)
            codec = decoder
            try {
                decoder.configure(format, output.surface, null, 0)
            } catch (e: IllegalArgumentException) {
                // Some decoders advertise the profile but reject PRIVATE surfaces.
                throw UnsupportedVideo("Unsupported decoder format or output surface")
            }
            decoder.start()
        }

        fun read(frame: Int, timeUs: Long?): Image? {
            val decoder = checkNotNull(codec)
            val target = if (vfr) requireNotNull(timeUs) else (frame * 1_000_000.0 / fps).roundToLong()
            require(target >= 0)
            if (target == positionUs) return null
            if (target < positionUs || target - positionUs > 12_000_000 / fps) {
                extractor.seekTo(target, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                // Flushing before any output may lose the codec-specific data.
                if (positionUs >= 0) decoder.flush()
                inputEnded = false
                outputEnded = false
                pendingIndex = -1
                positionUs = -1
            }
            val info = MediaCodec.BufferInfo()
            val deadline = SystemClock.elapsedRealtime() + 5000
            var candidate: Image? = null
            try {
                // For VFR, keep the last frame at or before target. Hold at most one
                // later codec slot for the next request. A repeated interval can reuse
                // the already published Flutter texture without transferring an Image.
                while (pendingIndex >= 0 || !outputEnded) {
                    if (SystemClock.elapsedRealtime() >= deadline) throw FrameFailure("Decoder timeout at ${target}us")
                    if (pendingIndex < 0) {
                        feed(decoder)
                        val index = decoder.dequeueOutputBuffer(info, 1000)
                        if (index < 0) continue
                        outputEnded = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        if (info.size == 0 || info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                            decoder.releaseOutputBuffer(index, false)
                            continue
                        }
                        pendingIndex = index
                        pendingUs = info.presentationTimeUs
                    }
                    val delta = pendingUs - target
                    if (vfr && delta > 0) break
                    val publish = vfr || abs(delta) < 100_000 / fps
                    decoder.releaseOutputBuffer(pendingIndex, publish)
                    pendingIndex = -1
                    if (!publish) {
                        if (delta > 0) break
                        continue
                    }
                    candidate?.close()
                    candidate = null
                    if (!ready.tryAcquire(2, TimeUnit.SECONDS)) throw FrameFailure("ImageReader timeout")
                    candidate = reader?.acquireNextImage() ?: throw FrameFailure("Missing output image")
                    if (!vfr || delta == 0L) break
                }
                if (candidate == null && (!vfr || positionUs < 0)) {
                    throw FrameFailure("Missing output at ${target}us")
                }
                positionUs = target
                return candidate.also { candidate = null }
            } finally {
                candidate?.close()
            }
        }

        private fun feed(decoder: MediaCodec) {
            if (inputEnded) return
            val index = decoder.dequeueInputBuffer(1000)
            if (index < 0) return
            val buffer = checkNotNull(decoder.getInputBuffer(index))
            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) {
                decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                inputEnded = true
            } else {
                decoder.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                extractor.advance()
            }
        }

        fun close() {
            if (closed) return
            closed = true
            try {
                codec?.release()
            } finally {
                reader?.close()
                extractor.release()
            }
        }
    }
}
