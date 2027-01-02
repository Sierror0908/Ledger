package dev.sierror.ledger

import java.math.BigInteger
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.RSAPublicKeySpec

internal object ChatGptSignature {
    fun verify(n: ByteArray, e: ByteArray, input: ByteArray, signature: ByteArray): Boolean {
        val modulus = BigInteger(1, n)
        require(modulus.bitLength() in 2048..8192 && e.size in 1..8)
        val key = KeyFactory.getInstance("RSA").generatePublic(RSAPublicKeySpec(modulus, BigInteger(1, e)))
        return Signature.getInstance("SHA256withRSA").run {
            initVerify(key)
            update(input)
            verify(signature)
        }
    }
}
