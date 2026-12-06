package com.talkerapp.talker

import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException
import java.security.MessageDigest
import java.util.UUID

internal class ReceiptAnalysisRetries(root: File) {
    private val folder = File(root, "receipt-analysis-retries")

    fun read(origin: String, session: String): String? = read(file(origin, session))

    fun write(origin: String, session: String, payload: String, clear: Boolean) {
        val target = file(origin, session)
        if (clear) {
            if (read(target) == payload) {
                target.delete()
                check(read(target) == null)
            }
            return
        }
        val bytes = payload.toByteArray(Charsets.UTF_8)
        require(bytes.size <= 160 * 1024)
        val output = target.startWrite()
        try {
            output.write(bytes)
            target.finishWrite(output)
        } catch (error: Exception) {
            target.failWrite(output)
            throw error
        }
        check(read(target) == payload)
    }

    private fun file(origin: String, session: String): AtomicFile {
        require(origin.length in 1..2048)
        val id = UUID.fromString(session)
        val scope = MessageDigest.getInstance("SHA-256").digest(origin.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        return AtomicFile(File(folder, "$id-$scope.json"))
    }

    private fun read(target: AtomicFile): String? = try {
        target.openRead().use { it.bufferedReader(Charsets.UTF_8).readText() }
    } catch (_: FileNotFoundException) {
        null
    }
}
