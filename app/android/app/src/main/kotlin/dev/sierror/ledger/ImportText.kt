package dev.sierror.ledger

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset

/** Only the statement picker may accept legacy spreadsheet text encodings. */
internal object ImportText {
    class Failure(val code: String, message: String) : IOException(message)

    fun mimeTypes(statement: Boolean): Array<String> {
        val plain = arrayOf("application/json", "text/*", "application/octet-stream")
        return if (statement) plain + arrayOf(
            "text/csv", "text/tab-separated-values", "application/csv",
            "application/x-csv", "application/vnd.ms-excel",
        ) else plain
    }

    fun read(input: InputStream, statement: Boolean): String {
        val limitMb = if (statement) 8 else 64
        val out = ByteArrayOutputStream()
        val chunk = ByteArray(32 * 1024)
        while (true) {
            val n = input.read(chunk)
            if (n < 0) break
            if (out.size() + n > limitMb * 1024 * 1024) throw Failure("size", "文件超过 $limitMb MB")
            out.write(chunk, 0, n)
        }
        val bytes = out.toByteArray()
        fun starts(vararg prefix: Int) = bytes.size >= prefix.size &&
            prefix.indices.all { bytes[it] == prefix[it].toByte() }
        fun decode(encoding: Charset, skip: Int) =
            encoding.newDecoder().decode(ByteBuffer.wrap(bytes, skip, bytes.size - skip)).toString()
        fun invalid(): Nothing = throw Failure("encoding", "文件编码无效或内容不完整，请重新导出 UTF-8 文件")

        if (starts(0x50, 0x4b, 3, 4) || starts(0xd0, 0xcf, 0x11, 0xe0) ||
            starts(0x4c, 0x47, 0x52, 0x42, 0x31)) { // ZIP/XLSX, OLE/XLS, device-bound LGRB1
            throw Failure("format", "请选择明文文件，无法直接导入工作簿、压缩包或加密备份")
        }
        val text = try {
            when {
                // A signature is authoritative. Never retry malformed signed data as GBK.
                starts(0xef, 0xbb, 0xbf) -> decode(Charsets.UTF_8, 3)
                !statement -> decode(Charsets.UTF_8, 0)
                starts(0xff, 0xfe, 0, 0) || starts(0, 0, 0xfe, 0xff) -> invalid()
                starts(0xff, 0xfe) -> decode(Charsets.UTF_16LE, 2)
                starts(0xfe, 0xff) -> decode(Charsets.UTF_16BE, 2)
                else -> try {
                    decode(Charsets.UTF_8, 0)
                } catch (_: CharacterCodingException) {
                    // Payment apps still export GBK CSV. Keep JSON strict even in the statement picker.
                    val first = bytes.firstOrNull { it.toInt() !in 0..32 }?.toInt()
                    if (first == '{'.code || first == '['.code) invalid()
                    decode(charset("GB18030"), 0)
                }
            }
        } catch (_: CharacterCodingException) {
            invalid()
        }
        if (text.isBlank()) throw Failure("size", "文件为空")
        if ('\u0000' in text || text.startsWith('\ufeff')) invalid()
        return text
    }
}
