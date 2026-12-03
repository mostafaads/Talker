package com.talkerapp.talker

import android.content.ContentResolver
import android.content.SharedPreferences
import android.net.Uri
import android.provider.DocumentsContract
import android.util.AtomicFile
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.time.OffsetDateTime
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

internal class UsbArchiveDocuments(
    private val resolver: ContentResolver,
    private val preferences: SharedPreferences,
    private val receipts: ReceiptInbox,
    private val proofDirectory: File,
) {
    fun export(tree: Uri, origin: String): String {
        val batch = freeze(origin)
        val id = batch.getString("batch_id")
        val members = batch.getJSONArray("members")
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val batchDirectory = checkNotNull(
            DocumentsContract.createDocument(resolver, parent, DIRECTORY, "Talker Archive $id"),
        )
        for (index in 0 until members.length()) {
            val manifest = members.getJSONObject(index)
            val source = checkNotNull(receipts.backupSource(manifest.getString("evidence_id")))
            val folder = create(batchDirectory, DIRECTORY, manifest.getString("transfer_id"))
            val payload = create(folder, "application/octet-stream", "payload.bin")
            val length = manifest.getLong("byte_count")
            val sha256 = manifest.getString("sha256")
            checkNotNull(resolver.openOutputStream(payload, "w")).use { out ->
                File(source.getValue("path") as String).inputStream().use { input ->
                    check(matches(input, length, sha256, out))
                }
            }
            checkNotNull(resolver.openInputStream(payload)).use { input ->
                check(matches(input, length, sha256))
            }
            writeJson(folder, "manifest.json", manifest)
        }
        writeJson(batchDirectory, "batch.json", batch)
        return documentName(batchDirectory)
    }

    private data class PendingReturn(
        val batch: String,
        val batchId: String,
        val keyId: String,
        val publicKey: String,
        val expected: Set<String>,
    ) {
        fun withFiles(files: Map<String, String>): Map<String, Any> =
            mapOf("batch" to batch, "keyId" to keyId, "publicKey" to publicKey, "files" to files)
    }

    private fun pendingReturn(origin: String): PendingReturn? {
        val batch = preferences.getString("usb-batch|$origin", null) ?: return null
        val keyId = preferences.getString("usb-batch-key|$origin", null) ?: return null
        val key = preferences.getString("usb-key|$origin|$keyId", null) ?: return null
        val record = JSONObject(batch)
        val id = record.getString("batch_id")
        check(UUID.fromString(id).toString() == id)
        val members = record.getJSONArray("members")
        check(members.length() in 1..1024)
        val names = buildSet {
            for (index in 0 until members.length()) {
                add(members.getJSONObject(index).getString("transfer_id") + ".receipt.json")
            }
        }
        check(names.size == members.length())
        return PendingReturn(batch, id, keyId, key, names)
    }

    fun readReturn(tree: Uri, origin: String): Map<String, Any> {
        val pending = checkNotNull(pendingReturn(origin))
        val returned = mutableMapOf<String, String>()
        val treeId = DocumentsContract.getTreeDocumentId(tree)
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, treeId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        checkNotNull(resolver.query(children, projection, null, null, null)).use { rows ->
            while (rows.moveToNext()) {
                val name = rows.getString(1)
                check(name in pending.expected && name !in returned && rows.getString(2) != DIRECTORY)
                val document = DocumentsContract.buildDocumentUriUsingTree(tree, rows.getString(0))
                returned[name] = readText(document, MAX_ENVELOPE)
            }
        }
        check(returned.keys == pending.expected)
        return pending.withFiles(returned)
    }

    fun saveVerifiedReturn(origin: String, batchId: String, keyId: String, files: Map<String, String>) {
        val pending = checkNotNull(pendingReturn(origin))
        check(pending.batchId == batchId && pending.keyId == keyId && files.keys == pending.expected)
        check(files.values.all { it.length in 1..MAX_ENVELOPE })
        check(proofDirectory.isDirectory || proofDirectory.mkdirs())
        val record = JSONObject().put("key_id", keyId).put("files", JSONObject(files))
        val bytes = record.toString().toByteArray(Charsets.UTF_8)
        check(bytes.size <= MAX_PROOF)
        val proof = AtomicFile(File(proofDirectory, "$batchId.json"))
        val output = proof.startWrite()
        try {
            output.write(bytes)
            proof.finishWrite(output)
        } catch (error: Exception) {
            proof.failWrite(output)
            throw error
        }
    }

    fun savedReturn(origin: String): Map<String, Any>? {
        val pending = pendingReturn(origin) ?: return null
        val proof = AtomicFile(File(proofDirectory, "${pending.batchId}.json"))
        val record = try {
            proof.openRead().use { JSONObject(readText(it, MAX_PROOF)) }
        } catch (_: FileNotFoundException) {
            return null
        }
        check(record.getString("key_id") == pending.keyId)
        val files = record.getJSONObject("files")
        check(files.keys().asSequence().toSet() == pending.expected)
        return pending.withFiles(pending.expected.associateWith(files::getString))
    }

    fun removeConfirmedCopies(origin: String, batchId: String): Int {
        val pending = checkNotNull(pendingReturn(origin))
        check(pending.batchId == batchId)
        val data = checkNotNull(savedReturn(origin))
        val files = data.getValue("files") as Map<*, *>
        val publicKey = base64(pending.publicKey, 256)
        val batch = JSONObject(pending.batch)
        check(batch.getString("type") == "talker.usb.batch.v1")
        val members = batch.getJSONArray("members")
        val eligible = eligibleReceipts(origin, includeMissing = true)
            .map { it.getValue("id") }.toSet()

        // Check the entire batch before touching any file.
        val copies = (0 until members.length()).map { index ->
            val manifest = members.getJSONObject(index)
            val id = manifest.getString("evidence_id")
            val transfer = manifest.getString("transfer_id")
            check(id in eligible && UUID.fromString(transfer).toString() == transfer)
            val envelope = JSONObject(files["$transfer.receipt.json"] as String)
            check(envelope.length() == 2)
            val payload = base64(envelope.getString("payload_b64"), 4096)
            val signature = base64(envelope.getString("signature_b64"), 80)
            check(UsbArchiveSignature.verify(publicKey, pending.keyId, payload, signature))
            val claim = JSONObject(payload.toString(Charsets.UTF_8))
            check(claim.length() == 3 && claim.getString("type") == "talker.usb.receipt.v1" &&
                claim.getString("key_id") == pending.keyId)
            val receipt = claim.getJSONObject("receipt")
            check(receipt.length() == 2 && OffsetDateTime.parse(receipt.getString("verified_at")).offset.totalSeconds == 0)
            val signedManifest = receipt.getJSONObject("manifest")
            check(manifest.length() == 4 && signedManifest.length() == 4 &&
                manifest.keys().asSequence().all { manifest.get(it) == signedManifest.get(it) })

            val source = checkNotNull(receipts.indexedSource(id))
            val size = manifest.getLong("byte_count")
            val hash = manifest.getString("sha256")
            check(source.getValue("bytes") == size && source.getValue("sha256") == hash)
            val file = File(source.getValue("path") as String)
            // An absent file can be retried after an interruption between deletion and indexing.
            check(!file.exists() || (file.isFile && file.inputStream().use { matches(it, size, hash) }))
            id to file
        }
        check(copies.map { it.first }.toSet().size == copies.size)
        for ((id, file) in copies) {
            check(!file.exists() || file.delete())
            receipts.recordUsbArchived(id)
        }
        check(preferences.edit().remove("usb-batch|$origin").remove("usb-batch-key|$origin").commit())
        return copies.size
    }

    private fun base64(value: String, limit: Int): ByteArray {
        val bytes = Base64.decode(value, Base64.DEFAULT)
        check(bytes.size in 1..limit && Base64.encodeToString(bytes, Base64.NO_WRAP) == value)
        return bytes
    }

    fun readText(uri: Uri, limit: Int): String =
        checkNotNull(resolver.openInputStream(uri)).use { readText(it, limit) }

    private fun readText(input: InputStream, limit: Int): String {
        val bytes = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(1024)
        while (true) {
            val size = input.read(buffer)
            if (size < 0) break
            check(bytes.size() + size <= limit)
            bytes.write(buffer, 0, size)
        }
        return bytes.toString("UTF-8")
    }

    private fun freeze(origin: String): JSONObject {
        val key = "usb-batch|$origin"
        preferences.getString(key, null)?.let { return JSONObject(it) }
        val candidates = eligibleReceipts(origin).take(1024)
        check(candidates.isNotEmpty()) { "No eligible receipts" }
        val members = JSONArray()
        val changes = preferences.edit()
        for (row in candidates) {
            val evidence = row.getValue("id")
            val source = checkNotNull(receipts.backupSource(evidence))
            val transferKey = "$evidence|$origin|transfer"
            val transfer = preferences.getString(transferKey, null) ?: UUID.randomUUID().toString()
            changes.putString(transferKey, transfer)
            members.put(JSONObject()
                .put("transfer_id", transfer)
                .put("evidence_id", evidence)
                .put("byte_count", source.getValue("bytes"))
                .put("sha256", source.getValue("sha256")))
        }
        val batch = JSONObject()
            .put("type", "talker.usb.batch.v1")
            .put("batch_id", UUID.randomUUID().toString())
            .put("members", members)
        preferences.getString("usb-active-key|$origin", null)?.let {
            changes.putString("usb-batch-key|$origin", it)
        }
        check(changes.putString(key, batch.toString()).commit())
        return batch
    }

    private fun eligibleReceipts(origin: String, includeMissing: Boolean = false): List<Map<String, String>> {
        val cairo = TimeZone.getTimeZone("Africa/Cairo")
        val dates = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
            timeZone = cairo
            isLenient = false
        }
        val cutoff = Calendar.getInstance(cairo).apply { add(Calendar.MONTH, -3) }
        val before = dates.format(cutoff.time)
        return receipts.approvedArchiveCandidates(origin, includeMissing)
            .filter { row ->
                val date = row.getValue("receiptDate")
                date < before && DATE.matches(date) &&
                    runCatching { dates.format(checkNotNull(dates.parse(date))) == date }.getOrDefault(false)
            }
    }

    private fun create(parent: Uri, type: String, name: String): Uri {
        val child = checkNotNull(DocumentsContract.createDocument(resolver, parent, type, name))
        check(documentName(child) == name)
        return child
    }

    private fun documentName(uri: Uri): String {
        val projection = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
        checkNotNull(resolver.query(uri, projection, null, null, null)).use { rows ->
            check(rows.moveToFirst())
            return rows.getString(0)
        }
    }

    private fun writeJson(parent: Uri, name: String, value: JSONObject) {
        val uri = create(parent, "application/json", name)
        val bytes = value.toString().toByteArray(Charsets.UTF_8)
        checkNotNull(resolver.openOutputStream(uri, "w")).use { it.write(bytes) }
        checkNotNull(resolver.openInputStream(uri)).use {
            check(it.readNBytesCompat(bytes.size).contentEquals(bytes) && it.read() == -1)
        }
    }

    private fun matches(input: InputStream, length: Long, sha256: String, output: OutputStream? = null): Boolean {
        val hash = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(32 * 1024)
        var size = 0L
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            size += count
            if (size > length) return false
            hash.update(buffer, 0, count)
            output?.write(buffer, 0, count)
        }
        val actual = hash.digest().joinToString("") { "%02x".format(Locale.ROOT, it.toInt() and 0xff) }
        return size == length && actual == sha256
    }

    private fun InputStream.readNBytesCompat(size: Int): ByteArray {
        val bytes = ByteArray(size)
        var offset = 0
        while (offset < size) {
            val count = read(bytes, offset, size - offset)
            if (count < 0) break
            offset += count
        }
        return if (offset == size) bytes else bytes.copyOf(offset)
    }

    companion object {
        private const val MAX_ENVELOPE = 8192
        private const val MAX_PROOF = 10 * 1024 * 1024
        private const val DIRECTORY = DocumentsContract.Document.MIME_TYPE_DIR
        private val DATE = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")
    }
}
