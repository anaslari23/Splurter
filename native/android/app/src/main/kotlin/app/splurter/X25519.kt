package app.splurter

import java.math.BigInteger

/** X25519 (RFC 7748) with BigInteger. Not constant-time; fine for a LAN link whose keys are used once per connection. */
object X25519 {
    val BASE = ByteArray(32).also { it[0] = 9 }
    private val P = BigInteger.ONE.shiftLeft(255) - BigInteger.valueOf(19)
    private val A24 = BigInteger.valueOf(121665)

    private fun dec(b: ByteArray, clampBits: Boolean): BigInteger {
        val c = b.copyOf(32)
        if (clampBits) { c[0] = (c[0].toInt() and 248).toByte(); c[31] = ((c[31].toInt() and 127) or 64).toByte() } else c[31] = (c[31].toInt() and 127).toByte()
        return BigInteger(1, c.reversedArray())
    }

    fun mul(k: ByteArray, u: ByteArray): ByteArray {
        val kn = dec(k, true); val x1 = dec(u, false)
        var x2 = BigInteger.ONE; var z2 = BigInteger.ZERO; var x3 = x1; var z3 = BigInteger.ONE; var swap = false
        for (t in 254 downTo 0) {
            val bit = kn.testBit(t)
            if (swap != bit) { x2 = x3.also { x3 = x2 }; z2 = z3.also { z3 = z2 } }
            swap = bit
            val a = (x2 + z2).mod(P); val aa = a * a % P; val b = (x2 - z2).mod(P); val bb = b * b % P; val e = (aa - bb).mod(P)
            val c = (x3 + z3).mod(P); val d = (x3 - z3).mod(P); val da = d * a % P; val cb = c * b % P
            x3 = (da + cb).mod(P).let { it * it % P }; z3 = (da - cb).mod(P).let { it * it % P } * x1 % P
            x2 = aa * bb % P; z2 = e * ((aa + A24 * e) % P) % P
        }
        if (swap) { x2 = x3.also { x3 = x2 }; z2 = z3.also { z3 = z2 } }
        val r = (x2 * z2.modPow(P - BigInteger.TWO, P) % P).toByteArray().reversedArray()
        return ByteArray(32).also { r.copyInto(it, 0, 0, minOf(32, r.size)) }
    }
}
