package com.mambo.app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.OutputStream
import java.nio.ByteBuffer

/**
 * 将「静图 + 实况视频（.mov / .mp4）」封装为 Android 通用 Motion Photo（动态照片）：
 *  1. 静图统一为标准 JPEG（剥离旧 XMP 与 EOI 之后的尾随数据）；
 *  2. 微博实况视频多为 QuickTime `.mov`，通过系统 MediaExtractor + MediaMuxer 无损重封装为
 *     标准 `.mp4`（只保留 video/audio 轨道、保留旋转信息），兼容 Google 相册与主流国产相册；
 *  3. 注入同时包含 Motion Photo V1（GCamera:MotionPhoto + Container:Directory）与
 *     Legacy MicroVideo（GCamera:MicroVideo + MicroVideoOffset）的 XMP APP1 段；
 *  4. 紧贴 JPEG EOI (`FF D9`) 追加完整 MP4 字节流。
 */
object MotionPhotoPacker {
    private val xmpHeader = "http://ns.adobe.com/xap/1.0/\u0000".toByteArray(Charsets.US_ASCII)
    private val mpfHeader = byteArrayOf(0x4D, 0x50, 0x46, 0x00)
    private val mp4Brands = setOf("isom", "iso2", "iso5", "iso6", "mp41", "mp42", "M4V ", "avc1")

    /**
     * 将 [imageBytes] 与 [videoFile] 合并写出为 Android Motion Photo 到 [output]。
     * 临时重封装文件会在结束时自动清理。
     */
    fun pack(
        imageBytes: ByteArray,
        videoFile: File,
        cacheDir: File,
        output: OutputStream,
    ) {
        val jpeg = ensureJpeg(imageBytes)
        val (mp4File, shouldDelete) = ensureMp4(videoFile, cacheDir)
        try {
            if (mp4File.length() <= 0L) error("实况视频文件为空")
            val rawMp4 = mp4File.readBytes()
            // moov 必须落在 mdat 之前：微博给的实况视频是 moov-at-end（边下边播的排法），
            // 相册解析动态照片时只看头部一小段，moov 在尾部就直接放弃、退化成普通照片。
            val fastStart = makeFastStart(rawMp4)
            // OPPO（ColorOS 相册）还要求两样私货：moov 里的 `lpex` box，以及文件末尾的
            // `uuid` 尾巴（cameralbum! + 43 字节 tail）。缺一则只当普通 JPEG。
            val withLpex = insertOppoLpexBox(fastStart)
            val trailer = buildOppoTrailer(System.currentTimeMillis())
            val videoBytes = withLpex + trailer
            val videoLength = videoBytes.size.toLong()
            // 所有从文件尾回退定位视频起点的字段（GCamera:MicroVideoOffset、
            // Container:Directory 视频项 Item:Length、OpCamera:VideoLength）必须统一使用
            // 最终写出的完整视频字节数（含末尾 uuid box），回退后才能准确落在 `ftyp` 起点。
            val xmpXml = buildMotionPhotoXmp(
                videoLength = videoLength,
                opVideoLength = videoLength,
            )
            val patchedJpeg = injectXmpIntoJpeg(jpeg, xmpXml)
            // MPF 的 MP Entry 里写的是「整张动态照片」的字节数，所以要先把最终尺寸算出来：
            // 当前 JPEG + 即将插入的 MPF 段 + 视频。MPF 段长度固定，先按 0 占位算一次即可。
            val mpfProbe = injectMpfIntojpeg(patchedJpeg, 0)
            val finalJpeg = injectMpfIntojpeg(
                patchedJpeg,
                mpfProbe.size + videoBytes.size,
            )
            output.write(finalJpeg)
            output.write(videoBytes)
            output.flush()
        } finally {
            if (shouldDelete && mp4File.exists()) {
                mp4File.delete()
            }
        }
    }

    /**
     * 把 `moov` 挪到 `mdat` 前面（faststart），并同步改写 `stco` / `co64` 里的数据偏移。
     *
     * 微博的实况视频是 **moov-at-end**：`ftyp → free → mdat → moov`。手机相册识别动态照片时
     * 只读文件头一小段，见不到 `moov` 就当作普通 JPEG；这也是"文件结构看着全对、相册却不动"
     * 的根因。任何不规则（多 mdat、64 位大小异常、没有偏移表）都原样返回，宁可不优化也别写坏。
     */
    fun makeFastStart(mp4: ByteArray): ByteArray {
        return try {
            relocateMoovFirst(mp4) ?: mp4
        } catch (_: Throwable) {
            mp4
        }
    }

    private data class Box(val type: String, val offset: Int, val size: Int, val header: Int)

    private fun topLevelBoxes(data: ByteArray): List<Box> {
        val boxes = ArrayList<Box>()
        var p = 0
        while (p + 8 <= data.size) {
            var size = readInt(data, p)
            val type = String(data, p + 4, 4, Charsets.US_ASCII)
            var header = 8
            if (size == 1) {
                if (p + 16 > data.size) return boxes
                val largeSize = readLong(data, p + 8)
                if (largeSize < 16L || largeSize > data.size.toLong() - p) return boxes
                size = largeSize.toInt()
                header = 16
            } else if (size == 0) {
                size = data.size - p
            }
            if (size < header || p + size > data.size) return boxes
            boxes.add(Box(type, p, size, header))
            p += size
        }
        return boxes
    }

    private fun relocateMoovFirst(mp4: ByteArray): ByteArray? {
        val boxes = topLevelBoxes(mp4)
        // 顶层 box 没有完整覆盖整个文件时回退，避免静默截断尾部字节。
        if (boxes.isEmpty() || boxes.sumOf { it.size } != mp4.size) return null
        // 多 mdat / 多 moov 的特殊源直接回退，避免重组时遗漏其余 mdat 媒体数据。
        if (boxes.count { it.type == "moov" } != 1) return null
        if (boxes.count { it.type == "mdat" } != 1) return null
        val moov = boxes.first { it.type == "moov" }
        val mdat = boxes.first { it.type == "mdat" }
        if (boxes.indexOf(moov) < boxes.indexOf(mdat)) return mp4 // 已经是 faststart

        // mdat 的 64 位长度改写回 32 位（放得下时），相册对 64 位 mdat 的容忍度更差。
        val mdatHeader = mdat.header
        val mdatSize = mdat.size
        val newMdatHeader = if (mdatSize - (mdatHeader - 8) <= Int.MAX_VALUE) 8 else mdatHeader
        val newMdatSize = mdatSize - (mdatHeader - newMdatHeader)

        val moovBinary = mp4.copyOfRange(moov.offset, moov.offset + moov.size)
        val tables = chunkOffsetTables(moovBinary)
        if (tables.isEmpty()) return null

        val headSize = boxes.filter { it.type != "moov" && it.type != "mdat" }
            .sumOf { it.size }
        val newDataStart = headSize + moov.size + newMdatHeader
        val oldDataStart = mdat.offset + mdatHeader
        val delta = newDataStart - oldDataStart

        for ((entries, count, width) in tables) {
            for (k in 0 until count) {
                val pos = entries + width * k
                if (pos + width > moovBinary.size) return null
                if (width == 4) {
                    val v = readInt(moovBinary, pos)
                    if (v + delta < 0) return null
                    writeInt(moovBinary, pos, v + delta)
                } else {
                    val v = readLong(moovBinary, pos)
                    if (v + delta < 0L) return null
                    writeLong(moovBinary, pos, v + delta)
                }
            }
        }

        val out = ByteArray(headSize + moov.size + newMdatSize)
        var cursor = 0
        for (box in boxes) {
            if (box.type == "moov" || box.type == "mdat") continue
            System.arraycopy(mp4, box.offset, out, cursor, box.size)
            cursor += box.size
        }
        System.arraycopy(moovBinary, 0, out, cursor, moovBinary.size)
        cursor += moovBinary.size
        // mdat 头：size(4) 'mdat'(4)
        writeInt(out, cursor, newMdatSize)
        "mdat".toByteArray(Charsets.US_ASCII).copyInto(out, cursor + 4)
        cursor += newMdatHeader
        System.arraycopy(mp4, oldDataStart, out, cursor, mdatSize - mdatHeader)
        return out
    }

    /** moov 里所有 `stco` / `co64` 偏移表：返回 (表项起点, 项数, 每项字节数)。 */
    private fun chunkOffsetTables(moov: ByteArray): List<Triple<Int, Int, Int>> {
        val tables = ArrayList<Triple<Int, Int, Int>>()
        for ((tag, width) in listOf("stco" to 4, "co64" to 8)) {
            val tagBytes = tag.toByteArray(Charsets.US_ASCII)
            var i = 0
            while (i + 4 <= moov.size) {
                if (moov[i] == tagBytes[0] && moov[i + 1] == tagBytes[1] &&
                    moov[i + 2] == tagBytes[2] && moov[i + 3] == tagBytes[3]
                ) {
                    val box = i - 4
                    if (box >= 0) {
                        val size = readInt(moov, box)
                        val count = readInt(moov, box + 12)
                        val entries = box + 16
                        if (size > 0 && box + size <= moov.size &&
                            count >= 0 && entries + count * width <= moov.size
                        ) {
                            tables.add(Triple(entries, count, width))
                        }
                    }
                    i += 4
                } else {
                    i++
                }
            }
        }
        return tables
    }

    private fun readInt(data: ByteArray, at: Int): Int =
        ((data[at].toInt() and 0xFF) shl 24) or
            ((data[at + 1].toInt() and 0xFF) shl 16) or
            ((data[at + 2].toInt() and 0xFF) shl 8) or
            (data[at + 3].toInt() and 0xFF)

    private fun writeInt(data: ByteArray, at: Int, value: Int) {
        data[at] = ((value ushr 24) and 0xFF).toByte()
        data[at + 1] = ((value ushr 16) and 0xFF).toByte()
        data[at + 2] = ((value ushr 8) and 0xFF).toByte()
        data[at + 3] = (value and 0xFF).toByte()
    }

    private fun readLong(data: ByteArray, at: Int): Long =
        (readInt(data, at).toLong() shl 32) or (readInt(data, at + 4).toLong() and 0xFFFFFFFFL)

    private fun writeLong(data: ByteArray, at: Int, value: Long) {
        writeInt(data, at, (value ushr 32).toInt())
        writeInt(data, at + 4, value.toInt())
    }

    /**
     * 在 `moov` 末尾插入 OPPO 的 `lpex` box（`LivePhotoExtension` + JSON），并修正
     * `stco`/`co64`：box 插在 moov 内部，只对落在 `moovEnd` 之后的 chunk 偏移加 delta，
     * 避免 faststart 回退（moov 仍在 mdat 之后）时误改位于 moov 之前的 mdat 偏移。
     *
     * 载荷逐字段对齐 Z-LC 从真机 OPPO 样本提取的 `lpex_payload`（字段顺序一致）。
     * 已有 `lpex` 时原样返回。
     */
    fun insertOppoLpexBox(mp4: ByteArray): ByteArray {
        return try {
            val boxes = topLevelBoxes(mp4)
            if (boxes.isEmpty() || boxes.sumOf { it.size } != mp4.size) return mp4
            val moov = boxes.firstOrNull { it.type == "moov" } ?: return mp4
            if (moov.header != 8) return mp4
            val moovEnd = moov.offset + moov.size
            val hasLpex = topLevelBoxesIn(mp4, moov.offset + moov.header, moovEnd)
                .any { it.type == "lpex" }
            if (hasLpex) return mp4

            val payload = buildLpexPayload(mp4)
            val box = ByteArray(8 + payload.size)
            writeInt(box, 0, box.size)
            "lpex".toByteArray(Charsets.US_ASCII).copyInto(box, 4)
            payload.copyInto(box, 8)

            val out = ByteArray(mp4.size + box.size)
            System.arraycopy(mp4, 0, out, 0, moovEnd)
            System.arraycopy(box, 0, out, moovEnd, box.size)
            System.arraycopy(mp4, moovEnd, out, moovEnd + box.size, mp4.size - moovEnd)
            // moov 变大
            writeInt(out, moov.offset, moov.size + box.size)
            // 仅把落在 moovEnd 之后的数据偏移 + box.size
            val moovBinary = out.copyOfRange(moov.offset, moov.offset + moov.size + box.size)
            shiftChunkOffsets(moovBinary, box.size, afterOffset = moovEnd)
            System.arraycopy(
                moovBinary, 0, out, moov.offset, moovBinary.size,
            )
            out
        } catch (_: Throwable) {
            mp4
        }
    }

    private fun topLevelBoxesIn(data: ByteArray, start: Int, end: Int): List<Box> {
        val boxes = ArrayList<Box>()
        var p = start
        while (p + 8 <= end) {
            var size = readInt(data, p)
            val type = String(data, p + 4, 4, Charsets.US_ASCII)
            var header = 8
            if (size == 1) {
                if (p + 16 > end) return boxes
                val largeSize = readLong(data, p + 8)
                if (largeSize < 16L || largeSize > end.toLong() - p) return boxes
                size = largeSize.toInt()
                header = 16
            } else if (size == 0) {
                size = end - p
            }
            if (size < header || p + size > end) return boxes
            boxes.add(Box(type, p, size, header))
            p += size
        }
        return boxes
    }

    /** 只在给定字节区间内给指向 `afterOffset` 及之后的 stco/co64 偏移加 delta。 */
    private fun shiftChunkOffsets(moov: ByteArray, delta: Int, afterOffset: Int = 0) {
        for ((entries, count, width) in chunkOffsetTables(moov)) {
            for (k in 0 until count) {
                val pos = entries + width * k
                if (pos + width > moov.size) return
                if (width == 4) {
                    val v = readInt(moov, pos)
                    if (v >= afterOffset) {
                        writeInt(moov, pos, v + delta)
                    }
                } else {
                    val v = readLong(moov, pos)
                    if (v >= afterOffset.toLong()) {
                        writeLong(moov, pos, v + delta)
                    }
                }
            }
        }
    }

    /** `lpex` 载荷：`LivePhotoExtension` + 一段 JSON（字段与真机一致）。 */
    private fun buildLpexPayload(mp4: ByteArray): ByteArray {
        val (videoWidth, videoHeight) = videoDimensions(mp4)
        val rotation = videoRotation(mp4)
        val json = "{" +
            "\"coverFramePts\":0," +
            "\"cropRect\":[0,0,$videoWidth,$videoHeight]," +
            "\"desc\":\"OppoMotionVideoExt\"," +
            "\"matrixCount\":0," +
            "\"originPhotoSize\":[$videoWidth,$videoHeight]," +
            "\"photoCropFactor\":1.0," +
            "\"photoCropMatrix\":[1,0,0,0,1,0,0,0,1]," +
            "\"photoCropRect\":[0,0,$videoWidth,$videoHeight]," +
            "\"photoEisCropFactor\":[1.0,1.0]," +
            "\"photoEisMatrix\":[1,0,0,0,1,0,0,0,1]," +
            "\"subVideoScaleFactor\":0.5," +
            "\"version\":1," +
            "\"videoOrientation\":$rotation," +
            "\"videoSize\":[$videoWidth,$videoHeight]}"
        val head = "LivePhotoExtension".toByteArray(Charsets.US_ASCII)
        return head + json.toByteArray(Charsets.UTF_8)
    }

    /** 从 stsd 里读视频宽高（读不到给 0，与真机缺信息时的行为一致）。 */
    private fun videoDimensions(mp4: ByteArray): Pair<Int, Int> {
        val stsd = indexOf(mp4, "stsd")
        if (stsd < 0 || stsd + 36 > mp4.size) return 0 to 0
        val w = readU16(mp4, stsd + 32)
        val h = readU16(mp4, stsd + 34)
        return w to h
    }

    private fun videoRotation(mp4: ByteArray): Int {
        // tkhd matrix 里的旋转需要逐字节解析；这里保守给 0（竖屏视频由播放器按 matrix 处理）。
        return 0
    }

    private fun indexOf(data: ByteArray, text: String): Int {
        val needle = text.toByteArray(Charsets.US_ASCII)
        var i = 0
        val last = data.size - needle.size
        while (i <= last) {
            var match = true
            for (k in needle.indices) {
                if (data[i + k] != needle[k]) {
                    match = false
                    break
                }
            }
            if (match) return i + 4 // 指向 type 之后的内容起点
            i++
        }
        return -1
    }

    private fun readU16(data: ByteArray, at: Int): Int =
        ((data[at].toInt() and 0xFF) shl 8) or (data[at + 1].toInt() and 0xFF)

    /**
     * 文件末尾的 OPPO/vivo 兼容尾巴：`[uuid box: size "uuid" payload]`，
     * payload = `vivoMediaExtInfovivo` + JSON + u32(jsonLen) + `cameralbum!` +
     * u32(tailLen+4) + tail（`motionphoto` + 17×'0' + FFFFFFFF + 11 字节 magic）。
     */
    fun buildOppoTrailer(imageTimeMs: Long): ByteArray {
        val json = "{" +
            "\"com.android.camera.imageTime\":$imageTimeMs," +
            "\"com.vivo.gallery.file.convert\":10004," +
            "\"com.android.camera.livephoto\":\"motionphoto00000000000000000\"," +
            "\"version\":2200}"
        val jsonBytes = json.toByteArray(Charsets.UTF_8)
        val id = "motionphoto00000000000000000".toByteArray(Charsets.US_ASCII)
        val magic = byteArrayOf(
            0x1B, 0x2A, 0x39, 0x48, 0x57, 0x66, 0x75, 0x84.toByte(), 0x93.toByte(),
            0xA2.toByte(), 0xB3.toByte(),
        )
        val tail = ByteArray(43)
        id.copyInto(tail, 0)
        for (i in 28..31) tail[i] = 0xFF.toByte()
        magic.copyInto(tail, 32)

        val marker = "cameralbum!".toByteArray(Charsets.US_ASCII)
        val prefix = "vivoMediaExtInfovivo".toByteArray(Charsets.US_ASCII)
        val payload = ByteArray(prefix.size + jsonBytes.size + 4 + marker.size + 4 + tail.size)
        var p = 0
        prefix.copyInto(payload, p); p += prefix.size
        jsonBytes.copyInto(payload, p); p += jsonBytes.size
        writeInt(payload, p, jsonBytes.size); p += 4
        marker.copyInto(payload, p); p += marker.size
        writeInt(payload, p, tail.size + 4); p += 4
        tail.copyInto(payload, p); p += tail.size

        val box = ByteArray(8 + payload.size)
        writeInt(box, 0, box.size)
        "uuid".toByteArray(Charsets.US_ASCII).copyInto(box, 4)
        payload.copyInto(box, 8)
        return box
    }

    /** 确保静图是有效 JPEG，非 JPEG（如 WebP/PNG）先解码再转存为高质量 JPEG。 */
    fun ensureJpeg(bytes: ByteArray): ByteArray {
        if (bytes.size >= 4 &&
            (bytes[0].toInt() and 0xFF) == 0xFF &&
            (bytes[1].toInt() and 0xFF) == 0xD8
        ) {
            return trimAfterEoi(bytes)
        }
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            ?: error("无法解码实况静图")
        return try {
            ByteArrayOutputStream().use { baos ->
                if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 95, baos)) {
                    error("无法编码实况静图")
                }
                baos.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    /**
     * 确保视频为标准 MP4 容器。微博实况视频常为 QuickTime `.mov` (`ftypqt  `)，
     * 部分系统相册只认 MP4，这里无损重封装一次；重封装失败时回退原文件。
     */
    fun ensureMp4(source: File, cacheDir: File): Pair<File, Boolean> {
        if (!source.isFile || source.length() <= 0L) error("实况视频文件为空")
        if (isAlreadyMp4(source)) return source to false
        val out = File(cacheDir, "mambo_mp_${System.nanoTime()}.mp4")
        return try {
            remuxToMp4(source, out)
            if (out.isFile && out.length() > 0L) {
                out to true
            } else {
                out.delete()
                source to false
            }
        } catch (_: Throwable) {
            out.delete()
            source to false
        }
    }

    private fun isAlreadyMp4(file: File): Boolean {
        val header = ByteArray(12)
        val read = file.inputStream().use { it.read(header) }
        if (read < 12) return false
        val box = String(header, 4, 4, Charsets.US_ASCII)
        val brand = String(header, 8, 4, Charsets.US_ASCII)
        return box == "ftyp" && brand in mp4Brands
    }

    private fun remuxToMp4(input: File, output: File) {
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        try {
            extractor.setDataSource(input.absolutePath)
            val trackCount = extractor.trackCount
            if (trackCount <= 0) error("视频不含有效轨道")

            val trackMap = LinkedHashMap<Int, Int>()
            // 部分 4K/HEVC 实况图单帧关键帧可能超过 256 KB，默认给足 2 MB 避免 readSampleData 溢出。
            var maxBufferSize = 2 * 1024 * 1024
            var rotation = 0
            muxer = MediaMuxer(output.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

            var videoTrackAdded = false
            var audioTrackAdded = false
            for (i in 0 until trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME).orEmpty()
                // 跳过 QuickTime 元数据轨道（如 meta / timed metadata），否则 MediaMuxer 会抛异常。
                // 视频/音频各只取第一条：实况短视频偶尔带多条 video track，
                // 多轨的 JPEG 动态照片部分相册会直接放弃识别，只当普通图片。
                if (mime.startsWith("video/")) {
                    if (videoTrackAdded) continue
                    if (format.containsKey(MediaFormat.KEY_ROTATION)) {
                        rotation = format.getInteger(MediaFormat.KEY_ROTATION)
                    }
                    if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        val size = format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                        if (size > maxBufferSize) maxBufferSize = size
                    }
                    trackMap[i] = muxer.addTrack(format)
                    extractor.selectTrack(i)
                    videoTrackAdded = true
                } else if (mime.startsWith("audio/")) {
                    if (audioTrackAdded) continue
                    if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        val size = format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                        if (size > maxBufferSize) maxBufferSize = size
                    }
                    trackMap[i] = muxer.addTrack(format)
                    extractor.selectTrack(i)
                    audioTrackAdded = true
                }
            }
            if (trackMap.isEmpty()) error("未找到可封装的音视频轨道")
            if (rotation != 0) muxer.setOrientationHint(rotation)

            muxer.start()
            muxerStarted = true

            val buffer = ByteBuffer.allocate(maxBufferSize)
            val info = MediaCodec.BufferInfo()
            while (true) {
                info.offset = 0
                info.size = extractor.readSampleData(buffer, 0)
                if (info.size < 0) break
                val srcTrack = extractor.sampleTrackIndex
                val dstTrack = trackMap[srcTrack]
                if (dstTrack != null) {
                    info.presentationTimeUs = extractor.sampleTime.coerceAtLeast(0L)
                    val sampleFlags = extractor.sampleFlags
                    var codecFlags = 0
                    if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                        codecFlags = codecFlags or MediaCodec.BUFFER_FLAG_KEY_FRAME
                    }
                    if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_PARTIAL_FRAME) != 0) {
                        codecFlags = codecFlags or MediaCodec.BUFFER_FLAG_PARTIAL_FRAME
                    }
                    info.flags = codecFlags
                    muxer.writeSampleData(dstTrack, buffer, info)
                }
                if (!extractor.advance()) break
            }
        } finally {
            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Throwable) {
            }
            try {
                muxer?.release()
            } catch (_: Throwable) {
            }
            try {
                extractor.release()
            } catch (_: Throwable) {
            }
        }
    }

    /**
     * 生成 Motion Photo 的 XMP 元数据（兼容 Google / 小米 / OPPO / vivo）。
     *
     * 注意按 XML 命名空间规则，同一个元素上不能用两个前缀（如 `GCamera:` 与 `Camera:`）
     * 对同一命名空间写入同名属性，否则严格 XML 解析器会报 duplicate attribute 并直接丢弃
     * 整段 XMP。这里统一只保留 `GCamera` 一套声明：
     * - Motion Photo V1：`GCamera:MotionPhoto*` + `Container:Directory`；
     * - Legacy MicroVideo：`GCamera:MicroVideo*`（兼容旧 ROM）；
     * - OPPO / vivo 私有字段：`OpCamera:*`、`VCamera:*`；
     * - [videoLength] 与 [opVideoLength] 均应传入最终追加在 JPEG 之后的完整视频字节数。
     */
    fun buildMotionPhotoXmp(
        videoLength: Long,
        /** 视频轨（含尾部 trailer）的总字节数，OPPO 的 `OpCamera:VideoLength` 用它。 */
        opVideoLength: Long = videoLength,
    ): String {
        val cameraNs = "http://ns.google.com/photos/1.0/camera/"
        return """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 5.1.0-jc003">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about=""
                xmlns:GCamera="$cameraNs"
                xmlns:OpCamera="http://ns.oplus.com/photos/1.0/camera/"
                xmlns:VCamera="http://ns.vivo.com/photos/1.0/camera/"
                xmlns:Container="http://ns.google.com/photos/1.0/container/"
                xmlns:Item="http://ns.google.com/photos/1.0/container/item/"
                GCamera:MotionPhoto="1"
                GCamera:MotionPhotoVersion="1"
                GCamera:MotionPhotoPresentationTimestampUs="0"
                GCamera:MicroVideo="1"
                GCamera:MicroVideoVersion="1"
                GCamera:MicroVideoOffset="$videoLength"
                GCamera:MicroVideoPresentationTimestampUs="0"
                OpCamera:MotionPhotoPrimaryPresentationTimestampUs="0"
                OpCamera:MotionPhotoOwner="oplus"
                OpCamera:OLivePhotoVersion="2"
                OpCamera:VideoLength="$opVideoLength"
                OpCamera:MotionPhotoEnable="True"
                VCamera:VMotionPhotoVersion="1"
                VCamera:VMediaKitVersion="1.0.0.8"
                Container:Version="1">
              <Container:Directory>
                <rdf:Seq>
                  <rdf:li rdf:parseType="Resource">
                    <Container:Item
                        Item:Mime="image/jpeg"
                        Item:Semantic="Primary"
                        Item:Length="0"
                        Item:Padding="0"/>
                  </rdf:li>
                  <rdf:li rdf:parseType="Resource">
                    <Container:Item
                        Item:Mime="video/mp4"
                        Item:Semantic="MotionPhoto"
                        Item:Length="$videoLength"
                        Item:Padding="0"/>
                  </rdf:li>
                </rdf:Seq>
              </Container:Directory>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
    """.trimIndent()
    }

    /**
     * 在 JPEG 里插入 MPF（Multi-Picture Format）APP2 段：OPPO 相册要求动态照片带这一段
     * （`NumberOfImages=1` 的 Baseline Primary），缺了只当普通 JPEG。
     * 若原图已存在 MPF 段会先剥离，避免出现重复 APP2 MPF。
     *
     * 结构与 `oppo-live-photo-maker` 的实现一致：TIFF 头 + 3 项 IFD
     * （MPFVersion / NumberOfImages / MPEntry）+ 一条 16 字节 MP Entry。
     * [imageSize] 是**整张动态照片**的字节数（JPEG + MPF + 视频），按规范写在 MP Entry 里。
     */
    fun injectMpfIntojpeg(jpeg: ByteArray, imageSize: Int): ByteArray {
        val cleaned = stripExistingMpf(jpeg)
        val seg = buildMpfSegment(imageSize)
        val at = findAppInsertionPoint(cleaned)
        val out = ByteArray(cleaned.size + seg.size)
        System.arraycopy(cleaned, 0, out, 0, at)
        System.arraycopy(seg, 0, out, at, seg.size)
        System.arraycopy(cleaned, at, out, at + seg.size, cleaned.size - at)
        return out
    }

    /** 剥离原 JPEG 里可能已存在的 MPF APP2 段，避免重复写入。 */
    private fun stripExistingMpf(jpeg: ByteArray): ByteArray {
        if (jpeg.size < 4 || (jpeg[0].toInt() and 0xFF) != 0xFF ||
            (jpeg[1].toInt() and 0xFF) != 0xD8
        ) {
            return jpeg
        }
        val out = ByteArrayOutputStream(jpeg.size)
        out.write(0xFF)
        out.write(0xD8)
        var pos = 2
        var removed = false
        while (pos + 1 < jpeg.size) {
            if ((jpeg[pos].toInt() and 0xFF) != 0xFF) break
            var markerPos = pos + 1
            while (markerPos < jpeg.size && (jpeg[markerPos].toInt() and 0xFF) == 0xFF) {
                markerPos++
            }
            if (markerPos >= jpeg.size) break
            val marker = jpeg[markerPos].toInt() and 0xFF
            if (marker == 0xDA || marker == 0xD9) {
                out.write(jpeg, pos, jpeg.size - pos)
                return if (removed) out.toByteArray() else jpeg
            }
            if (marker == 0x01 || marker in 0xD0..0xD7) {
                out.write(jpeg, pos, markerPos + 1 - pos)
                pos = markerPos + 1
                continue
            }
            if (markerPos + 2 >= jpeg.size) break
            val segLen = ((jpeg[markerPos + 1].toInt() and 0xFF) shl 8) or
                (jpeg[markerPos + 2].toInt() and 0xFF)
            val segEnd = markerPos + 1 + segLen
            if (segLen < 2 || segEnd > jpeg.size) break
            val isMpf = marker == 0xE2 &&
                segLen >= 2 + mpfHeader.size &&
                matchesPrefix(jpeg, markerPos + 3, mpfHeader)
            if (isMpf) {
                removed = true
            } else {
                out.write(jpeg, pos, segEnd - pos)
            }
            pos = segEnd
        }
        if (!removed) return jpeg
        if (pos < jpeg.size) out.write(jpeg, pos, jpeg.size - pos)
        return out.toByteArray()
    }

    private fun buildMpfSegment(imageSize: Int): ByteArray {
        // TIFF 头（大端）+ IFD@8
        val tiff = byteArrayOf(0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08)
        val mpEntryOffset = 8 + 2 + 3 * 12 + 4
        val body = ByteArray(4 + 8 + 2 + 36 + 4 + 16)
        var p = 0
        // "MPF\0"
        body[p++] = 0x4D; body[p++] = 0x50; body[p++] = 0x46; body[p++] = 0x00
        System.arraycopy(tiff, 0, body, p, tiff.size); p += tiff.size
        // IFD: count = 3
        writeU16(body, p, 3); p += 2
        // 0xB000 MPFVersion, type UNDEFINED(7), count 4, value "0100"
        writeU16(body, p, 0xB000); p += 2
        writeU16(body, p, 7); p += 2
        writeU32(body, p, 4); p += 4
        body[p++] = 0x30; body[p++] = 0x31; body[p++] = 0x30; body[p++] = 0x30
        // 0xB001 NumberOfImages, type LONG(4), count 1, value 1
        writeU16(body, p, 0xB001); p += 2
        writeU16(body, p, 4); p += 2
        writeU32(body, p, 1); p += 4
        writeU32(body, p, 1); p += 4
        // 0xB002 MPEntry, type UNDEFINED(7), count 16, offset = mpEntryOffset
        writeU16(body, p, 0xB002); p += 2
        writeU16(body, p, 7); p += 2
        writeU32(body, p, 16); p += 4
        writeU32(body, p, mpEntryOffset); p += 4
        // next IFD = 0
        writeU32(body, p, 0); p += 4
        // MP Entry：attribute 0x00030000（Baseline MP Primary）、size、offset 0、dep 0、desc 0
        writeU32(body, p, 0x00030000); p += 4
        writeU32(body, p, imageSize); p += 4
        writeU32(body, p, 0); p += 4
        writeU16(body, p, 0); p += 2
        writeU16(body, p, 0); p += 2

        val segLen = body.size + 2
        val segment = ByteArray(2 + 2 + body.size)
        segment[0] = 0xFF.toByte()
        segment[1] = 0xE2.toByte()
        writeU16(segment, 2, segLen)
        System.arraycopy(body, 0, segment, 4, body.size)
        return segment
    }

    /** 最后一个 APPn 段之后、DQT/DHT/SOF/SOS 之前，是插 APP2 的合法位置。 */
    private fun findAppInsertionPoint(jpeg: ByteArray): Int {
        if (jpeg.size < 4 || (jpeg[0].toInt() and 0xFF) != 0xFF ||
            (jpeg[1].toInt() and 0xFF) != 0xD8
        ) {
            return 0
        }
        var i = 2
        var lastAppEnd = 2
        while (i < jpeg.size - 1) {
            while (i + 1 < jpeg.size && (jpeg[i].toInt() and 0xFF) == 0xFF &&
                (jpeg[i + 1].toInt() and 0xFF) == 0xFF
            ) {
                i++
            }
            if (i >= jpeg.size - 1 || (jpeg[i].toInt() and 0xFF) != 0xFF) return lastAppEnd
            val marker = jpeg[i + 1].toInt() and 0xFF
            if (marker == 0xDA || marker == 0xD9) return lastAppEnd
            if (marker in 0xC0..0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
                return lastAppEnd
            }
            if (marker == 0xDB || marker == 0xC4) return lastAppEnd
            if (marker == 0x01 || marker in 0xD0..0xD7) {
                i += 2
                continue
            }
            if (i + 4 > jpeg.size) return lastAppEnd
            val segLen = ((jpeg[i + 2].toInt() and 0xFF) shl 8) or
                (jpeg[i + 3].toInt() and 0xFF)
            if (segLen < 2 || i + 2 + segLen > jpeg.size) return lastAppEnd
            i += 2 + segLen
            lastAppEnd = i
        }
        return lastAppEnd
    }

    private fun writeU16(dst: ByteArray, at: Int, value: Int) {
        dst[at] = ((value ushr 8) and 0xFF).toByte()
        dst[at + 1] = (value and 0xFF).toByte()
    }

    private fun writeU32(dst: ByteArray, at: Int, value: Int) {
        dst[at] = ((value ushr 24) and 0xFF).toByte()
        dst[at + 1] = ((value ushr 16) and 0xFF).toByte()
        dst[at + 2] = ((value ushr 8) and 0xFF).toByte()
        dst[at + 3] = (value and 0xFF).toByte()
    }

    /**
     * 在 JPEG 头部（APP0/EXIF 之后、SOS 之前）插入 XMP APP1 段，同时移除已有 XMP 段避免冲突。
     */
    fun injectXmpIntoJpeg(jpeg: ByteArray, xmpXml: String): ByteArray {
        val xmpBytes = xmpXml.toByteArray(Charsets.UTF_8)
        val payloadLength = 2 + xmpHeader.size + xmpBytes.size
        if (payloadLength > 0xFFFF) error("XMP 元数据超出长度上限")

        val out = ByteArrayOutputStream(jpeg.size + payloadLength + 4)
        // 写入 SOI (FF D8)
        out.write(0xFF)
        out.write(0xD8)

        var pos = 2
        var xmpInserted = false

        fun writeXmpSegment() {
            if (xmpInserted) return
            out.write(0xFF)
            out.write(0xE1)
            out.write((payloadLength shr 8) and 0xFF)
            out.write(payloadLength and 0xFF)
            out.write(xmpHeader)
            out.write(xmpBytes)
            xmpInserted = true
        }

        while (pos + 1 < jpeg.size) {
            if ((jpeg[pos].toInt() and 0xFF) != 0xFF) break
            // 跳过填充 0xFF
            var markerPos = pos + 1
            while (markerPos < jpeg.size && (jpeg[markerPos].toInt() and 0xFF) == 0xFF) {
                markerPos++
            }
            if (markerPos >= jpeg.size) break
            val marker = jpeg[markerPos].toInt() and 0xFF

            // SOS (FF DA) 或 EOI (FF D9)：先写 XMP，再把剩余压缩流完整写出。
            if (marker == 0xDA || marker == 0xD9) {
                writeXmpSegment()
                out.write(jpeg, pos, jpeg.size - pos)
                return out.toByteArray()
            }

            // 独立标记（无长度字段）：TEM(01) / RST0..7(D0..D7)
            if (marker == 0x01 || marker in 0xD0..0xD7) {
                out.write(jpeg, pos, markerPos + 1 - pos)
                pos = markerPos + 1
                continue
            }

            if (markerPos + 2 >= jpeg.size) break
            val segLen = ((jpeg[markerPos + 1].toInt() and 0xFF) shl 8) or
                (jpeg[markerPos + 2].toInt() and 0xFF)
            val segEnd = markerPos + 1 + segLen
            if (segLen < 2 || segEnd > jpeg.size) break

            val isExistingXmp = marker == 0xE1 &&
                segLen >= 2 + xmpHeader.size &&
                matchesPrefix(jpeg, markerPos + 3, xmpHeader)

            // 在 APP0(E0) 和 EXIF APP1(E1) 之后、首个非 APP0/APP1 段之前写入 XMP，
            // 保证 XMP 靠近文件头，各类相册快速扫描都能第一时间识别。
            if (!xmpInserted && marker != 0xE0 && marker != 0xE1) {
                writeXmpSegment()
            }

            if (!isExistingXmp) {
                out.write(jpeg, pos, segEnd - pos)
            }
            pos = segEnd
        }

        if (!xmpInserted) writeXmpSegment()
        if (pos < jpeg.size) out.write(jpeg, pos, jpeg.size - pos)
        return out.toByteArray()
    }

    /** 去掉最后一个 EOI (`FF D9`) 之后的尾随数据，确保视频紧贴 JPEG 末尾。 */
    private fun trimAfterEoi(jpeg: ByteArray): ByteArray {
        var i = jpeg.size - 2
        while (i >= 2) {
            if ((jpeg[i].toInt() and 0xFF) == 0xFF && (jpeg[i + 1].toInt() and 0xFF) == 0xD9) {
                return if (i + 2 == jpeg.size) jpeg else jpeg.copyOf(i + 2)
            }
            i--
        }
        return jpeg
    }

    private fun matchesPrefix(data: ByteArray, offset: Int, prefix: ByteArray): Boolean {
        if (offset + prefix.size > data.size) return false
        for (i in prefix.indices) {
            if (data[offset + i] != prefix[i]) return false
        }
        return true
    }
}
