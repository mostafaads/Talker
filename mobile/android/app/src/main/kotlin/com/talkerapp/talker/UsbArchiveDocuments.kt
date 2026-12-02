package com.talkerapp.talker

import android.content.ContentResolver
import android.content.SharedPreferences
import android.net.Uri
import android.provider.DocumentsContract
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

internal class UsbArchiveDocuments(
    private val resolver: ContentResolver,
    private val preferences: SharedPreferences,
    private val receipts: ReceiptInbox,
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

    fun readReturn(tree: Uri, origin: String): Map<String, Any> {
        val batch = checkNotNull(preferences.getString("usb-batch|$origin", null))
        val keyId = checkNotNull(preferences.getString("usb-batch-key|$origin", null))
        val publicKey = checkNotNull(preferences.getString("usb-key|$origin|$keyId", null))
        val members = JSONObject(batch).getJSONArray("members")
        check(members.length() in 1..1024)
        val expected = buildSet {
            for (index in 0 until members.length()) {
                add(members.getJSONObject(index).getString("transfer_id") + ".receipt.json")
            }
        }
        check(expected.size == members.length())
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
                check(name in expected && name !in returned && rows.getString(2) != DIRECTORY)
                val document = DocumentsContract.buildDocumentUriUsingTree(tree, rows.getString(0))
                returned[name] = readText(document, 8192)
            }
        }
        check(returned.keys == expected)
        return mapOf("batch" to batch, "keyId" to keyId, "publicKey" to publicKey, "files" to returned)
    }

    fun readText(uri: Uri, limit: Int): String =
        checkNotNull(resolver.openInputStream(uri)).use { input ->
            val bytes = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(1024)
            while (true) {
                val size = input.read(buffer)
                if (size < 0) break
                check(bytes.size() + size <= limit)
                bytes.write(buffer, 0, size)
            }
            bytes.toString("UTF-8")
        }

    private fun freeze(origin: String): JSONObject {
        val key = "usb-batch|$origin"
        preferences.getString(key, null)?.let { return JSONObject(it) }
        val cairo = TimeZone.getTimeZone("Africa/Cairo")
        val dates = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
            timeZone = cairo
            isLenient = false
        }
        val cutoff = Calendar.getInstance(cairo).apply { add(Calendar.MONTH, -3) }
        val before = dates.format(cutoff.time)
        val candidates = receipts.approvedArchiveCandidates(origin).asSequence()
            .filter { row ->
                val date = row.getValue("receiptDate")
                date < before && DATE.matches(date) &&
                    runCatching { dates.format(checkNotNull(dates.parse(date))) == date }.getOrDefault(false)
            }
            .take(1024)
            .toList()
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
        private const val DIRECTORY = DocumentsContract.Document.MIME_TYPE_DIR
        private val DATE = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")
    }
}
