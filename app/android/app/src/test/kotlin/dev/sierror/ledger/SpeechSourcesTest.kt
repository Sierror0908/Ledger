package dev.sierror.ledger

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.URI
import java.nio.file.Files
import java.security.cert.Certificate
import java.util.concurrent.CancellationException
import javax.net.ssl.HttpsURLConnection

/** JVM only. A redirect must never change the service the user chose. */
fun main() {
    val primary = SpeechSource.MODELSCOPE
    val backup = SpeechSource.GITHUB
    check(SpeechSource.fromAction("download") == primary)
    check(SpeechSource.fromAction("github") == backup)
    for (input in listOf(null, true, "import", "GITHUB", primary.url, "other")) {
        check(SpeechSource.fromAction(input) == null)
    }
    val cdn = URI("https://cdn-lfs-cn-1.modelscope.cn/prod/lfs-objects/14/91/" +
        primary.sha256.drop(4) + "?part=sample")
    val github = URI("https://release-assets.githubusercontent.com/github-production-release-asset/" +
        "1517769300/9ffbaf78-002a-4bc2-b379-717db4ee0737?part=sample")
    check(primary.origin.host == "modelscope.cn" && primary.origin.path.endsWith("2026-06-05.tar.bz2"))
    check(backup.origin.host == "github.com" && backup.origin.path.endsWith("Ledger-voice-xasr-v1.zip"))
    check(primary.permits(cdn) && backup.permits(github))
    check(!primary.permits(github) && !backup.permits(cdn))
    check(!primary.permits(backup.origin) && !backup.permits(primary.origin))
    check(!primary.permits(cdn.resolve("/prod/lfs-objects/other")))
    check(!backup.permits(github.resolve("/github-production-release-asset/1/file")))

    for (source in SpeechSource.values()) {
        check(source.permits(source.origin))
        check(source.acceptsLength(null) && source.acceptsLength(source.size.toString()))
        check(!source.acceptsLength((source.size + 1).toString()))
        check(!source.acceptsLength((source.size - 1).toString()))
        check(!source.acceptsLength("invalid"))
        check(!source.permits(source.origin.resolve("/different/file")))
        check(!source.permits(URI(source.url + "?target=other")))
        check(source.sha256.matches(Regex("[0-9a-f]{64}")))
        for (target in listOf(source.origin, if (source == primary) cdn else github)) {
            val url = target.toString()
            val host = target.host
            fun authority(value: String) = URI(url.replace(host, value))
            check(source.permits(authority("$host:443")))
            check(!source.permits(authority("$host:80")))
            check(!source.permits(authority("$host:8443")))
            check(!source.permits(authority("name:password@$host")))
            check(!source.permits(authority("$host@other.invalid")))
            check(!source.permits(authority("$host.invalid")))
            check(!source.permits(authority("other.$host")))
            check(!source.permits(URI(url.replace("https:", "http:"))))
            check(!source.permits(URI("$url#fragment")))
        }
    }
    transferChecks(primary, cdn)
    transferChecks(backup, github)
    println("Speech source and HTTP resume checks passed")
}

private class Response(
    source: SpeechSource,
    private val code: Int,
    private val headers: Map<String, String> = emptyMap(),
    private val body: InputStream = byteArrayOf(1, 2, 3).inputStream(),
) : HttpsURLConnection(source.origin.toURL()) {
    override fun connect() {}
    override fun disconnect() {}
    override fun usingProxy() = false
    override fun getCipherSuite() = "test"
    override fun getServerCertificates() = emptyArray<Certificate>()
    override fun getLocalCertificates() = emptyArray<Certificate>()
    override fun getResponseCode() = code
    override fun getHeaderField(name: String?) = headers[name]
    override fun getInputStream() = body
}

private fun transferChecks(source: SpeechSource, cdn: URI) {
    val root = Files.createTempDirectory("ledger-transfer").toFile()
    val pin = "\"same-version\""
    val partial = File(root, source.sha256 + ".part")
    val redirect = Response(source, 302, mapOf("Location" to cdn.toString()))
    fun checkRange(response: Response, start: Int?) {
        val range: String? = response.getRequestProperty("Range")
        val validator: String? = response.getRequestProperty("If-Range")
        if (start == null) check(range == null && validator == null)
        else check(range == "bytes=$start-" && validator == pin)
    }

    fun partialResponse(offset: Int) = mapOf(
        "ETag" to pin,
        "Content-Range" to "bytes $offset-" + (source.size - 1) + "/" + source.size,
        "Content-Length" to (source.size - offset).toString(),
    )
    fun incomplete(vararg replies: Response) {
        val pending = replies.iterator()
        val download = SpeechDownload(root, source) { pending.next() }
        val failure = runCatching { download.fetch {} }.exceptionOrNull()
        check(!pending.hasNext() && failure is IOException)
    }
    try {
        val first = Response(source, 200, mapOf("ETag" to pin))
        incomplete(first)
        checkRange(first, null)
        check(partial.length() == 3L)
        // Fresh object, simulating a restart. Only an exact 206 may append.
        val next = Response(source, 206, partialResponse(3))
        incomplete(redirect, next)
        checkRange(next, 3)
        check(partial.length() == 6L)

        val full = Response(source, 200, mapOf("ETag" to pin))
        incomplete(full)
        checkRange(full, 6)
        check(partial.length() == 3L)
        for (bad in listOf(
            Response(source, 206, partialResponse(2)),
            Response(source, 206, partialResponse(3) + ("Content-Length" to "12")),
            Response(source, 206, partialResponse(3) + ("Content-Range" to "bytes 3-20/21")),
            Response(source, 206, partialResponse(3) + ("ETag" to "\"changed\"")),
            Response(source, 206, partialResponse(3) - "ETag"),
            Response(source, 206, partialResponse(3) + ("ETag" to "W/$pin")),
            Response(source, 416),
        )) {
            val fresh = Response(source, 200, mapOf("ETag" to pin))
            incomplete(bad, fresh)
            checkRange(bad, 3)
            checkRange(fresh, null)
            check(partial.length() == 3L)
        }
        for (weak in listOf("W/$pin", "unquoted", "\"invalid\r\n\"")) {
            incomplete(Response(source, 200, mapOf("ETag" to weak)))
            val safe = Response(source, 200, mapOf("ETag" to pin))
            incomplete(safe)
            checkRange(safe, null)
            check(partial.length() == 3L)
        }
        incomplete(Response(source, 302, mapOf("Location" to "https://not-permitted.example/download")))
        incomplete(Response(source, 200, mapOf("Content-Length" to "12")))
        incomplete(Response(source, 200, mapOf("Content-Encoding" to "gzip")))
        val cancelled = SpeechDownload(root, source) { Response(source, 206, partialResponse(3)) }
        check(runCatching {
            cancelled.fetch { if (it > 3) cancelled.stop() }
        }.exceptionOrNull() is CancellationException)
        check(cancelled.stopped)
        check(runCatching { cancelled.beginCommit() }.exceptionOrNull() is CancellationException)
        cancelled.discard()
        check(root.list()!!.isEmpty())
        val committing = SpeechDownload(root, source)
        committing.beginCommit()
        check(!committing.stop())
    } finally {
        root.deleteRecursively()
    }
}

internal fun resumeRealFile(dir: File, source: SpeechSource, archive: File): Pair<SpeechDownload, File> {
    val at = 65536L
    val first = Response(source, 200, mapOf("ETag" to "\"fixture\""),
        archive.inputStream().use { it.readNBytes(at.toInt()) }.inputStream())
    val download = SpeechDownload(dir, source) { first }
    check(runCatching { download.fetch {} }.exceptionOrNull() is IOException)
    check(download.bytes == at)
    val last = Response(
        source, 206,
        mapOf("ETag" to "\"fixture\"", "Content-Range" to "bytes $at-" + (source.size - 1) + "/" + source.size),
        archive.inputStream().apply { skipNBytes(at) },
    )
    val resumed = SpeechDownload(dir, source) { last }
    val file = resumed.fetch {}
    check(last.getRequestProperty("Range") == "bytes=$at-")
    check(file.length() == source.size)
    return resumed to file
}
