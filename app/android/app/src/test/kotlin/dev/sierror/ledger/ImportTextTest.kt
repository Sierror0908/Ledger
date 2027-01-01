package dev.sierror.ledger

/** Standalone JVM regression checks. No Android or Flutter dependencies. */
fun main() {
    fun read(bytes: ByteArray, statement: Boolean = true) = ImportText.read(bytes.inputStream(), statement)
    fun expect(code: String, bytes: ByteArray, statement: Boolean = true) {
        val failure = runCatching { read(bytes, statement) }.exceptionOrNull()
        check(failure is ImportText.Failure && failure.code == code) { "Expected $code, got $failure" }
    }
    val csv = "日期,商家,金额\r\n2026-12-01,蔬菜摊,0.01\r\n"
    val excel = csv.replace(',', '\t') + "2026-12-02\t🍵\t17.20\r\n"
    val backup = " { \"note\":\"原样保留\ufeff内容\", \"fen\":1 }\r\n"
    val utf8 = "\ufeff".toByteArray()
    val le = byteArrayOf(-1, -2)
    val be = byteArrayOf(-2, -1)
    val gb = charset("GB18030")
    check("application/vnd.ms-excel" in ImportText.mimeTypes(true))
    check("application/vnd.ms-excel" !in ImportText.mimeTypes(false))
    check(read(csv.toByteArray()) == csv)
    check(read(utf8 + csv.toByteArray()) == csv)
    check(read(csv.toByteArray(gb)) == csv)
    check(read(le + excel.toByteArray(Charsets.UTF_16LE)) == excel)
    check(read(be + excel.toByteArray(Charsets.UTF_16BE)) == excel)
    check(read(backup.toByteArray(), false) == backup)
    check(read(utf8 + backup.toByteArray(), false) == backup)

    expect("encoding", utf8 + csv.toByteArray(gb))
    expect("encoding", backup.toByteArray(gb))
    expect("encoding", backup.toByteArray(gb), false)
    expect("encoding", le + backup.toByteArray(Charsets.UTF_16LE), false)
    expect("encoding", le + byteArrayOf(1))
    expect("encoding", be + byteArrayOf(0xd8.toByte(), 0))
    expect("encoding", le + byteArrayOf(0, 0, 1, 0, 0, 0))
    expect("encoding", csv.toByteArray(Charsets.UTF_16LE))
    expect("encoding", csv.toByteArray() + byteArrayOf(0x81.toByte()))
    expect("encoding", utf8 + utf8 + csv.toByteArray())
    expect("format", "LGRB1".toByteArray() + byteArrayOf(-1), false)
    expect("format", byteArrayOf(0x50, 0x4b, 3, 4))
    expect("format", byteArrayOf(-48, -49, 17, -32))
    expect("size", utf8)
    expect("size", ByteArray(8 * 1024 * 1024 + 1))
    println("ImportText checks passed")
}
