package dev.sierror.ledger

import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.RSAPublicKey

fun main() {
    val pair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
    val public = pair.public as RSAPublicKey
    val input = "test-header.test-payload".toByteArray()
    val signature = Signature.getInstance("SHA256withRSA").run {
        initSign(pair.private)
        update(input)
        sign()
    }
    val n = public.modulus.toByteArray().takeLast(256).toByteArray()
    val e = public.publicExponent.toByteArray()
    check(ChatGptSignature.verify(n, e, input, signature))
    check(!ChatGptSignature.verify(n, e, input + 0, signature))
    println("ChatGPT RS256 verification passed")
}
