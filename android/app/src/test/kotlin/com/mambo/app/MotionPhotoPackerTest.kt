package com.mambo.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class MotionPhotoPackerTest {

    private fun box(type: String, payload: ByteArray): ByteArray {
        val out = ByteArray(8 + payload.size)
        val size = out.size
        out[0] = ((size ushr 24) and 0xFF).toByte()
        out[1] = ((size ushr 16) and 0xFF).toByte()
        out[2] = ((size ushr 8) and 0xFF).toByte()
        out[3] = (size and 0xFF).toByte()
        type.toByteArray(Charsets.US_ASCII).copyInto(out, 4)
        payload.copyInto(out, 8)
        return out
    }

    private fun intBytes(v: Int): ByteArray = byteArrayOf(
        ((v ushr 24) and 0xFF).toByte(),
        ((v ushr 16) and 0xFF).toByte(),
        ((v ushr 8) and 0xFF).toByte(),
        (v and 0xFF).toByte(),
    )

    private fun stcoBox(vararg offsets: Int): ByteArray {
        val baos = ByteArrayOutputStream()
        baos.write(ByteArray(4)) // version + flags
        baos.write(intBytes(offsets.size))
        for (o in offsets) baos.write(intBytes(o))
        return box("stco", baos.toByteArray())
    }

    private fun minimalJpeg(): ByteArray {
        // SOI + APP0(JFIF) + SOS(0xDA) + dummy scan data + EOI
        val app0 = byteArrayOf(
            0xFF.toByte(), 0xE0.toByte(), 0x00, 0x10,
            0x4A, 0x46, 0x49, 0x46, 0x00,
            0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
        )
        val sos = byteArrayOf(
            0xFF.toByte(), 0xDA.toByte(), 0x00, 0x08,
            0x01, 0x01, 0x00, 0x00, 0x3F, 0x00,
            0x11, 0x22, 0x33,
            0xFF.toByte(), 0xD9.toByte(),
        )
        return byteArrayOf(0xFF.toByte(), 0xD8.toByte()) + app0 + sos
    }

    private fun moovAtEndMp4(): ByteArray {
        val ftyp = box("ftyp", "isom\u0000\u0000\u0002\u0000isommp41".toByteArray(Charsets.US_ASCII))
        val mdatPayload = "VIDEO_MEDIA_DATA_1234567890".toByteArray(Charsets.US_ASCII)
        val mdat = box("mdat", mdatPayload)
        val oldDataOffset = ftyp.size + 8
        val moov = box("moov", stcoBox(oldDataOffset))
        return ftyp + mdat + moov
    }

    private fun extractXmp(jpeg: ByteArray): String {
        val header = "http://ns.adobe.com/xap/1.0/\u0000".toByteArray(Charsets.US_ASCII)
        var pos = 2
        while (pos + 4 < jpeg.size) {
            if ((jpeg[pos].toInt() and 0xFF) != 0xFF) break
            val marker = jpeg[pos + 1].toInt() and 0xFF
            if (marker == 0xDA || marker == 0xD9) break
            val len = ((jpeg[pos + 2].toInt() and 0xFF) shl 8) or (jpeg[pos + 3].toInt() and 0xFF)
            if (marker == 0xE1 && len > 2 + header.size) {
                val match = header.indices.all { jpeg[pos + 4 + it] == header[it] }
                if (match) {
                    val start = pos + 4 + header.size
                    val end = pos + 2 + len
                    return String(jpeg, start, end - start, Charsets.UTF_8)
                }
            }
            pos += 2 + len
        }
        error("XMP segment not found")
    }

    @Test
    fun xmpHasNoDuplicateNamespaceAttributes() {
        val xml = MotionPhotoPacker.buildMotionPhotoXmp(videoLength = 12345L)
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }
        val doc = factory.newDocumentBuilder().parse(ByteArrayInputStream(xml.toByteArray(Charsets.UTF_8)))
        assertNotNull(doc.documentElement)
        val descriptions = doc.getElementsByTagNameNS("http://www.w3.org/1999/02/22-rdf-syntax-ns#", "Description")
        assertEquals(1, descriptions.length)
        val desc = descriptions.item(0).attributes
        val cameraNs = "http://ns.google.com/photos/1.0/camera/"
        assertEquals("1", desc.getNamedItemNS(cameraNs, "MotionPhoto").nodeValue)
        assertEquals("12345", desc.getNamedItemNS(cameraNs, "MicroVideoOffset").nodeValue)
        assertEquals("12345", desc.getNamedItemNS("http://ns.oplus.com/photos/1.0/camera/", "VideoLength").nodeValue)
    }

    @Test
    fun packOffsetsPointExactlyToFtypStartAndXmlParsesStrictly() {
        val tempDir = File(System.getProperty("java.io.tmpdir"), "hobo_mp_test_${System.nanoTime()}").apply {
            mkdirs()
        }
        try {
            val mp4File = File(tempDir, "sample.mp4")
            mp4File.writeBytes(moovAtEndMp4())
            val out = ByteArrayOutputStream()
            MotionPhotoPacker.pack(minimalJpeg(), mp4File, tempDir, out)
            val packed = out.toByteArray()

            // 严格命名空间 XML 解析必须通过
            val xmp = extractXmp(packed)
            val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
            val doc = factory.newDocumentBuilder().parse(ByteArrayInputStream(xmp.toByteArray(Charsets.UTF_8)))
            val desc = doc.getElementsByTagNameNS(
                "http://www.w3.org/1999/02/22-rdf-syntax-ns#",
                "Description",
            ).item(0).attributes

            val microOffset = desc.getNamedItemNS(
                "http://ns.google.com/photos/1.0/camera/",
                "MicroVideoOffset",
            ).nodeValue.toInt()
            val opLen = desc.getNamedItemNS(
                "http://ns.oplus.com/photos/1.0/camera/",
                "VideoLength",
            ).nodeValue.toInt()

            val items = doc.getElementsByTagNameNS("http://ns.google.com/photos/1.0/container/", "Item")
            assertEquals(2, items.length)
            val itemVideoLen = items.item(1).attributes.getNamedItemNS(
                "http://ns.google.com/photos/1.0/container/item/",
                "Length",
            ).nodeValue.toInt()

            assertEquals(opLen, microOffset)
            assertEquals(opLen, itemVideoLen)

            // start = 文件总长 - MicroVideoOffset，紧接着第 4..8 字节必须是 "ftyp"
            val start = packed.size - microOffset
            assertTrue("video start out of bounds", start > 0 && start + 8 <= packed.size)
            assertEquals("ftyp", String(packed, start + 4, 4, Charsets.US_ASCII))
            // 紧贴视频前两个字节必须是 JPEG EOI (FF D9)
            assertEquals(0xFF, packed[start - 2].toInt() and 0xFF)
            assertEquals(0xD9, packed[start - 1].toInt() and 0xFF)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun makeFastStartFallsBackWhenMultipleMdatBoxesExist() {
        val ftyp = box("ftyp", "isom\u0000\u0000\u0002\u0000isommp41".toByteArray(Charsets.US_ASCII))
        val mdat1 = box("mdat", "CHUNK1".toByteArray(Charsets.US_ASCII))
        val mdat2 = box("mdat", "CHUNK2".toByteArray(Charsets.US_ASCII))
        val moov = box("moov", stcoBox(ftyp.size + 8, ftyp.size + mdat1.size + 8))
        val multiMdat = ftyp + mdat1 + mdat2 + moov

        val result = MotionPhotoPacker.makeFastStart(multiMdat)
        assertEquals(multiMdat.size, result.size)
        assertTrue(result.contentEquals(multiMdat))
    }

    @Test
    fun insertOppoLpexDoesNotCorruptStcoWhenMoovIsAfterMdat() {
        val raw = moovAtEndMp4()
        val ftypSize = 24
        val expectedStco = ftypSize + 8
        val patched = MotionPhotoPacker.insertOppoLpexBox(raw)
        val stcoIdx = String(patched, Charsets.ISO_8859_1).indexOf("stco")
        assertTrue(stcoIdx > 0)
        val entryOffset = stcoIdx + 12
        val actual = ((patched[entryOffset].toInt() and 0xFF) shl 24) or
            ((patched[entryOffset + 1].toInt() and 0xFF) shl 16) or
            ((patched[entryOffset + 2].toInt() and 0xFF) shl 8) or
            (patched[entryOffset + 3].toInt() and 0xFF)
        assertEquals(expectedStco, actual)
    }

    @Test
    fun injectMpfReplacesExistingMpfWithoutDuplication() {
        val once = MotionPhotoPacker.injectMpfIntojpeg(minimalJpeg(), 1000)
        val twice = MotionPhotoPacker.injectMpfIntojpeg(once, 2000)
        assertEquals(once.size, twice.size)
    }
}
