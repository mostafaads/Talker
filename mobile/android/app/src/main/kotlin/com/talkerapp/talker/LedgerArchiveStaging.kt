package com.talkerapp.talker

import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.FileNotFoundException
import java.nio.file.Files
import java.security.MessageDigest
import java.time.OffsetDateTime
import java.time.format.DateTimeParseException
import java.util.UUID

internal class LedgerArchiveStaging(private val directory: File) {
    data class Prepared(
        val id: String,
        val transactionIds: List<String>,
        val payload: ByteArray,
        val manifest: ByteArray,
    ) {
        val count: Int get() = transactionIds.size
    }

    fun load(origin: String): Prepared? {
        val folder = destination(origin)
        if (!folder.exists()) return null
        val payload = File(folder, "ledger-bundle.json")
        check(payload.length() in 1..MAX_BYTES.toLong())
        val bytes = payload.readBytes()
        val manifestFile = File(folder, "manifest.json")
        check(manifestFile.length() in 1..1024L)
        val manifestBytes = manifestFile.readBytes()
        val manifest = JSONObject(manifestBytes.toString(Charsets.UTF_8))
        val bundle = JSONObject(bytes.toString(Charsets.UTF_8))
        val id = bundle.getString("bundle_id")
        check(bundle.getString("type") == "talker.ledger.archive.v1" &&
            manifest.length() == 4 && UUID.fromString(id).toString() == id &&
            id == manifest.getString("evidence_id") &&
            sha256(bytes) == manifest.getString("sha256") &&
            bytes.size == manifest.getInt("byte_count"))
        val records = bundle.getJSONArray("records")
        check(records.length() in 1..128)
        val ids = (0 until records.length()).map { records.getJSONObject(it).getString("transaction_id") }
        check(ids.all { UUID.fromString(it).toString() == it } && ids == ids.toSortedSet().toList())
        return Prepared(id, ids, bytes, manifestBytes)
    }

    fun freeze(
        origin: String,
        canonicalRecords: String,
        keyId: String?,
        hasPendingCorrection: (String) -> Boolean,
    ): Int {
        load(origin)?.let { return it.count }
        val candidates = JSONArray(canonicalRecords)
        check(candidates.length() in 1..128)
        val records = JSONArray()
        for (index in 0 until candidates.length()) {
            val record = candidates.getJSONObject(index)
            if (!hasPendingCorrection(record.getString("transaction_id"))) records.put(record)
        }
        check(records.length() > 0)
        val bundleId = UUID.randomUUID().toString()
        val payload = JSONObject()
            .put("type", "talker.ledger.archive.v1")
            .put("bundle_id", bundleId)
            .put("records", records)
            .toString().toByteArray(Charsets.UTF_8)
        check(payload.size <= MAX_BYTES)
        val manifest = JSONObject()
            .put("transfer_id", UUID.randomUUID().toString())
            .put("evidence_id", bundleId)
            .put("byte_count", payload.size)
            .put("sha256", sha256(payload))
        check(directory.isDirectory || directory.mkdirs())
        val pending = Files.createTempDirectory(directory.toPath(), "preparing-").toFile()
        try {
            write(File(pending, "ledger-bundle.json"), payload)
            write(File(pending, "manifest.json"), manifest.toString().toByteArray(Charsets.UTF_8))
            if (keyId != null) write(File(pending, SIGNER_FILE), keyId.toByteArray(Charsets.US_ASCII))
            check(pending.renameTo(destination(origin)))
        } finally {
            if (pending.exists()) pending.deleteRecursively()
        }
        return records.length()
    }

    fun bindSigner(origin: String, keyId: String) {
        val folder = destination(origin)
        if (folder.isDirectory && !File(folder, SIGNER_FILE).exists()) {
            writeAtomic(File(folder, SIGNER_FILE), keyId)
        }
    }

    fun verifyReturn(
        origin: String,
        envelope: String,
        lookupKey: (String) -> String?,
    ): String {
        val verified = verify(origin, envelope, lookupKey)
        writeAtomic(File(destination(origin), LedgerArchiveReturn.FILENAME), envelope)
        return verified
    }

    fun verifiedReturn(origin: String, lookupKey: (String) -> String?): String? {
        val proof = AtomicFile(File(destination(origin), LedgerArchiveReturn.FILENAME))
        val envelope = try {
            proof.openRead().use {
                check(proof.baseFile.length() in 1..LedgerArchiveReturn.MAX_ENVELOPE.toLong())
                it.bufferedReader(Charsets.UTF_8).readText()
            }
        } catch (_: FileNotFoundException) {
            return null
        }
        return verify(origin, envelope, lookupKey)
    }

    fun pendingWirelessUpload(origin: String): Map<String, Any>? {
        val prepared = load(origin) ?: return null
        if (wirelessVerifiedAt(origin, prepared) != null) return null
        return mapOf(
            "origin" to origin,
            "path" to File(destination(origin), "ledger-bundle.json").absolutePath,
            "manifest" to prepared.manifest.toString(Charsets.UTF_8),
            "transactionIds" to prepared.transactionIds,
        )
    }

    fun saveWirelessReceipt(origin: String, manifest: String, verifiedAt: String) {
        val prepared = checkNotNull(load(origin))
        val expected = JSONObject(prepared.manifest.toString(Charsets.UTF_8))
        check(matchesManifest(expected, JSONObject(manifest)))
        val stamp = checkNotNull(utcInstant(verifiedAt))
        val existing = wirelessVerifiedAt(origin, prepared)
        if (existing != null) {
            check(existing == stamp)
            return
        }
        val receipt = JSONObject().put("manifest", expected).put("verified_at", stamp)
        writeAtomic(File(destination(origin), WIRELESS_RECEIPT), receipt.toString())
        check(wirelessVerifiedAt(origin, prepared) == stamp)
    }

    private fun wirelessVerifiedAt(origin: String, prepared: Prepared): String? {
        val proof = AtomicFile(File(destination(origin), WIRELESS_RECEIPT))
        return try {
            val receipt = proof.openRead().use {
                if (proof.baseFile.length() !in 1..2048L) return null
                JSONObject(it.bufferedReader(Charsets.UTF_8).readText())
            }
            val expected = JSONObject(prepared.manifest.toString(Charsets.UTF_8))
            if (receipt.length() == 2 && matchesManifest(expected, receipt.getJSONObject("manifest"))) {
                utcInstant(receipt.getString("verified_at"))
            } else null
        } catch (_: FileNotFoundException) {
            null
        } catch (_: JSONException) {
            null
        }
    }

    private fun matchesManifest(expected: JSONObject, received: JSONObject): Boolean =
        received.length() == expected.length() && expected.keys().asSequence().all { expected.get(it) == received.opt(it) }

    private fun utcInstant(value: String): String? = try {
        val stamp = OffsetDateTime.parse(value)
        if (stamp.offset.totalSeconds == 0) stamp.toInstant().toString() else null
    } catch (_: DateTimeParseException) {
        null
    }

    private fun verify(origin: String, envelope: String, lookupKey: (String) -> String?): String {
        val prepared = checkNotNull(load(origin))
        val signer = File(destination(origin), SIGNER_FILE)
        check(signer.length() == 64L)
        val keyId = signer.readText(Charsets.US_ASCII)
        return LedgerArchiveReturn.verify(envelope, prepared, keyId, checkNotNull(lookupKey(keyId)))
    }

    private fun writeAtomic(file: File, value: String) {
        val atomic = AtomicFile(file)
        val output = atomic.startWrite()
        try {
            output.write(value.toByteArray(Charsets.UTF_8))
            atomic.finishWrite(output)
        } catch (error: Exception) {
            atomic.failWrite(output)
            throw error
        }
    }

    private fun destination(origin: String) = File(directory, sha256(origin.toByteArray(Charsets.UTF_8)))

    private fun write(file: File, bytes: ByteArray) {
        FileOutputStream(file).use {
            it.write(bytes)
            it.fd.sync()
        }
    }

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }

    companion object {
        private const val MAX_BYTES = 4 * 1024 * 1024
        private const val SIGNER_FILE = "desktop-key-id"
        private const val WIRELESS_RECEIPT = "wireless-receipt.json"
    }
}
