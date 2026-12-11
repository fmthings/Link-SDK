package com.fmthings.fmlink_usb

/** MIDI 1.0 envelope defined in link-sdk/protocol/USB_CONTROL.md. One instance per opened endpoint pair. */
internal class ControlSysEx(token: Int) {
    private val header = byteArrayOf(0xf0.toByte(), 0x7d, 70, 76, 1, 0, 0, 0, 0, 0)
    private val partial = ByteArray(326)
    private var size = 0
    private var skip = 0

    init {
        require(token in 1 until (1 shl 28))
        for (i in 0..3) header[6 + i] = ((token ushr (7 * i)) and 127).toByte()
    }

    fun packet(op: Int, frame: ByteArray): ByteArray {
        require(if (op == 1) frame.size in 20..276 else frame.isEmpty() && op in 2..3)
        val bytes = header.copyOf(11 + frame.size + (frame.size + 6) / 7)
        bytes[5] = op.toByte()
        var cursor = 10
        for (start in frame.indices step 7) {
            val at = cursor++
            var mask = 0
            for (bit in 0 until minOf(7, frame.size - start)) {
                val value = frame[start + bit].toInt()
                if (value < 0) mask = mask or (1 shl bit)
                bytes[cursor++] = (value and 127).toByte()
            }
            bytes[at] = mask.toByte()
        }
        bytes[cursor] = 0xf7.toByte()
        return bytes
    }

    fun reset() { size = 0; skip = 0 }

    fun receive(value: Int, op: Int, request: ByteArray): ByteArray? {
        when (value) {
            in 0xf8..0xff -> return null
            0xf0 -> { size = 1; partial[0] = header[0]; skip = 0 }
            0xf7 -> {
                if (size < 10 || (0..9).any { partial[it] != if (it == 5) op.toByte() else header[it] }) {
                    reset()
                    return null
                }
                if (op != 1) {
                    val exact = size == 10
                    reset()
                    return if (exact) byteArrayOf() else null
                }
                val decoded = decode() ?: return null
                if (decoded.size >= 20 && decoded[4].toInt() == 2 && decoded[5] == request[5] &&
                    (8..11).all { decoded[it] == request[it] } &&
                    decoded.size == 20 + (decoded[12].toInt() and 255) + ((decoded[13].toInt() and 255) shl 8)) {
                    reset()
                    return decoded
                }
            }
            in 0xc0..0xdf, 0xf1, 0xf3 -> skip = 1
            in 0x80..0xef, 0xf2 -> skip = 2
            in 0xf4..0xf6 -> skip = 0
            else -> if (skip > 0) skip-- else if (size == partial.size) reset()
                    else if (size > 0) partial[size++] = value.toByte()
        }
        return null
    }

    private fun decode(): ByteArray? {
        val frame = ByteArray(276)
        var used = 0
        var pos = 10
        while (pos < size) {
            val mask = partial[pos++].toInt()
            val count = minOf(7, size - pos)
            if (count == 0 || mask ushr count != 0 || used + count > frame.size) return null
            for (bit in 0 until count) {
                frame[used++] = (partial[pos++].toInt() or (((mask ushr bit) and 1) shl 7)).toByte()
            }
        }
        return frame.copyOf(used)
    }
}
