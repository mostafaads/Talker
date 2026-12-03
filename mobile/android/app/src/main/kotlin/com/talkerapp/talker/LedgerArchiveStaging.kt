package com.talkerapp.talker

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.security.MessageDigest
import java.util.UUID

internal class LedgerArchiveStaging(private val directory: File) {
    data class Prepared(val id: String, val count: Int, val payload: ByteArray, val manifest: ByteArray)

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
        check(UUID.fromString(id).toString() == id &&
            id == manifest.getString("evidence_id") &&
            sha256(bytes) == manifest.getString("sha256") &&
            bytes.size == manifest.getInt("byte_count"))
        return Prepared(id, bundle.getJSONArray("records").length(), bytes, manifestBytes)
    }

    fun freeze(origin: String, canonicalRecords: String): Int {
        load(origin)?.let { return it.count }
        val records = JSONArray(canonicalRecords)
        check(records.length() in 1..128)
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
            check(pending.renameTo(destination(origin)))
        } finally {
            if (pending.exists()) pending.deleteRecursively()
        }
        return records.length()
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
    }
}
