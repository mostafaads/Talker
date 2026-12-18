package com.talkerapp.talker

import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.graphics.BitmapFactory
import android.net.Uri
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

internal class ReceiptInbox(private val context: Context) :
    SQLiteOpenHelper(context, "receipt-inbox.db", null, 4) {

    private val directory by lazy {
        File(context.noBackupFilesDir, "receipt-inbox").apply {
            check(isDirectory || mkdirs())
        }
    }
    private val sessions get() = File(directory, "sessions")

    fun startCaptureSession(kind: String = "camera_photo"): String {
        require(kind == "camera_photo" || kind == "screenshot")
        val id = UUID.randomUUID().toString()
        val folder = File(sessions, id)
        check(folder.mkdirs())
        if (kind == "screenshot") check(File(folder, SCREENSHOT_SESSION).createNewFile())
        return id
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE receipt (
                id TEXT PRIMARY KEY NOT NULL,
                sha256 TEXT UNIQUE NOT NULL,
                filename TEXT NOT NULL,
                received_at INTEGER NOT NULL,
                size_bytes INTEGER NOT NULL,
                capture_kind TEXT NOT NULL DEFAULT 'manual_share'
            )
            """.trimIndent(),
        )
        createApprovals(db)
        createValuPlanDrafts(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL("ALTER TABLE receipt ADD COLUMN capture_kind TEXT NOT NULL DEFAULT 'manual_share'")
        }
        if (oldVersion < 3) createApprovals(db)
        if (oldVersion < 4) createValuPlanDrafts(db)
    }

    private fun createValuPlanDrafts(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE valu_plan_draft (id TEXT PRIMARY KEY NOT NULL, draft TEXT NOT NULL)")
    }

    fun readValuPlanDraft(id: String): String? = readableDatabase.rawQuery(
        """
        SELECT draft FROM valu_plan_draft JOIN receipt USING (id)
        WHERE id = ? AND capture_kind IN ('manual_share', 'screenshot')
        """.trimIndent(), arrayOf(id),
    ).use { rows -> if (rows.moveToFirst()) rows.getString(0) else null }

    fun saveValuPlanDraft(id: String, draft: String) {
        require(draft.toByteArray(Charsets.UTF_8).size <= 128 * 1024)
        writableDatabase.compileStatement(
            """
            INSERT OR REPLACE INTO valu_plan_draft (id, draft)
            SELECT id, ? FROM receipt WHERE id = ? AND capture_kind IN ('manual_share', 'screenshot')
            """.trimIndent(),
        ).use { statement ->
            statement.bindString(1, draft)
            statement.bindString(2, id)
            check(statement.executeInsert() != -1L)
        }
    }

    private fun createApprovals(db: SQLiteDatabase) {
        db.execSQL(
                        """
            CREATE TABLE receipt_approval (
                id TEXT NOT NULL,
                origin TEXT NOT NULL,
                candidate TEXT NOT NULL,
                decision TEXT,
                candidate_sent INTEGER NOT NULL DEFAULT 0,
                state TEXT NOT NULL DEFAULT 'queued',
                retry_at INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (id, origin)
            )
            """.trimIndent(),
        )
    }

    fun approve(
        id: String, origin: String, merchant: String?, date: String?,
        currency: String?, amount: Long?, transactionId: String?,
    ) {
        writableDatabase.rawQuery(
            "SELECT sha256, received_at, capture_kind FROM receipt WHERE id = ?", arrayOf(id),
        ).use { row ->
            check(row.moveToFirst())
            val source = row.getString(2)
            require(source in setOf("manual_share", "camera_photo", "screenshot"))
            val details = JSONObject()
            for (key in listOf("tax_minor", "discount_minor", "fees_minor", "line_items", "payment_hint")) {
                details.put(key, JSONObject.NULL)
            }
            details.put("merchant", merchant ?: JSONObject.NULL)
            details.put("receipt_date", date ?: JSONObject.NULL)
            details.put("currency", currency ?: JSONObject.NULL)
            details.put("total_minor", amount ?: JSONObject.NULL)
            val candidate = JSONObject()
                .put("schema_version", 1)
                .put("evidence_id", id)
                .put("sha256", row.getString(0))
                .put("source", source)
                .put("captured_at", JSONObject.NULL)
                .put("staged_at", utc(row.getLong(1)))
                .put("assessment", JSONObject().put("classification", "needs_review")
                    .put("confidence", JSONObject.NULL).put("quality_flags", JSONArray()))
                .put("extraction", details)
            val approved = JSONObject().put("approved", true).put("candidate", candidate)
            val decision = transactionId?.let {
                JSONObject()
                    .put("decision_id", UUID.randomUUID().toString())
                    .put("action", "link_existing")
                    .put("evidence_id", id)
                    .put("transaction_id", it)
                    .put("decided_at", utc(System.currentTimeMillis()))
            }
            val insert = writableDatabase.insertWithOnConflict("receipt_approval", null, ContentValues().apply {
                put("id", id)
                put("origin", origin)
                put("candidate", approved.toString())
                put("decision", decision?.toString())
            }, SQLiteDatabase.CONFLICT_IGNORE)
            check(insert != -1L || approvalState(id, origin) != null)
        }
    }

    fun approvalState(id: String, origin: String): String? = readableDatabase.rawQuery(
        "SELECT state FROM receipt_approval WHERE id = ? AND origin = ?", arrayOf(id, origin),
    ).use { rows -> if (rows.moveToFirst()) rows.getString(0) else null }

    fun approvalDetails(id: String, origin: String): Map<String, String?>? = readableDatabase.rawQuery(
        "SELECT state, candidate, decision FROM receipt_approval WHERE id = ? AND origin = ?",
        arrayOf(id, origin),
    ).use { rows ->
        if (!rows.moveToFirst()) null else mapOf(
            "state" to rows.getString(0), "candidate" to rows.getString(1), "decision" to rows.getString(2),
        )
    }

    fun dueApprovals(origin: String): List<Map<String, Any?>> = readableDatabase.rawQuery(
        "SELECT id, candidate, decision, candidate_sent FROM receipt_approval " +
            "WHERE origin = ? AND state = 'queued' AND retry_at <= ? ORDER BY retry_at, id LIMIT 10",
        arrayOf(origin, System.currentTimeMillis().toString()),
    ).use { rows ->
        buildList {
            while (rows.moveToNext()) {
                add(mapOf(
                    "id" to rows.getString(0),
                    "candidate" to rows.getString(1),
                    "decision" to rows.getString(2),
                    "candidateSent" to (rows.getInt(3) == 1),
                ))
            }
        }
    }

    fun updateApproval(id: String, origin: String, candidateSent: Boolean, state: String, postpone: Boolean) {
        require(state in setOf("queued", "sent", "blocked"))
        check(writableDatabase.update("receipt_approval", ContentValues().apply {
            put("candidate_sent", if (candidateSent) 1 else 0)
            put("state", state)
            put("retry_at", if (postpone) System.currentTimeMillis() + 30000 else 0L)
        }, "id = ? AND origin = ?", arrayOf(id, origin)) == 1)
    }

    private fun utc(millis: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.ROOT).apply {
        timeZone = TimeZone.getTimeZone("UTC")
    }.format(Date(millis))

    fun receive(uri: Uri, captureKind: String = "manual_share", captureSession: String? = null): Boolean {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT)
        val pendingFile = File.createTempFile("incoming-", ".part", directory)
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            val input = context.contentResolver.openInputStream(uri)
                ?: throw IOException("Shared image is unavailable")
            input.use { stream ->
                FileOutputStream(pendingFile).use { output ->
                    val buffer = ByteArray(32768)
                    var size = 0L
                    while (true) {
                        val length = stream.read(buffer)
                        if (length < 0) break
                        size += length
                        if (size > MAX_BYTES) throw ImageTooLarge()
                        digest.update(buffer, 0, length)
                        output.write(buffer, 0, length)
                    }
                    output.fd.sync()
                }
            }
            val extension = imageExtension(pendingFile)
            val hash = digest.digest().joinToString("") {
                (it.toInt() and 255).toString(16).padStart(2, '0')
            }
            val db = writableDatabase
            val existing = db.rawQuery("SELECT filename FROM receipt WHERE sha256 = ?", arrayOf(hash)).use {
                if (it.moveToFirst()) it.getString(0) else null
            }
            val file = when {
                existing != null -> receiptPath(existing)
                captureSession == null -> File(directory, "$hash.$extension")
                else -> sessionDestination(captureSession, captureKind, hash, extension)
            }
            if (!file.exists() && !pendingFile.renameTo(file)) {
                throw IOException("Could not finish staging shared image")
            }
            return existing == null && addRecord(db, file, hash, captureKind)
        } finally {
            pendingFile.delete()
        }
    }

    private fun sessionKind(folder: File): String =
        if (File(folder, SCREENSHOT_SESSION).isFile) "screenshot" else "camera_photo"

    private fun sessionDestination(id: String, kind: String, hash: String, extension: String): File {
        require(SESSION_ID.matches(id))
        val folder = File(sessions, id)
        check(folder.isDirectory && sessionKind(folder) == kind)
        val parts = folder.listFiles().orEmpty().mapNotNull { file ->
            val group = SESSION_SEGMENT.matchEntire(file.name)?.groupValues ?: return@mapNotNull null
            val order = group[1].toIntOrNull() ?: return@mapNotNull null
            order to group[2]
        }
        val prior = parts.firstOrNull { it.second == hash }?.first
        val order = prior ?: ((parts.maxOfOrNull { it.first } ?: 0) + 1)
        return File(folder, "$order-$hash.$extension")
    }

    private fun receiptPath(relative: String): File {
        check(RECEIPT_FILE.matches(relative) || SESSION_PATH.matches(relative))
        val file = File(directory, relative)
        check(file.canonicalFile == File(directory.canonicalFile, relative))
        return file
    }

    private fun imageExtension(file: File): String {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        val extension = when (options.outMimeType) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            else -> throw InvalidImage()
        }
        val maxSide = maxOf(options.outWidth, options.outHeight)
        if (minOf(options.outWidth, options.outHeight) <= 0 || maxSide > 12_000) {
            throw InvalidImage()
        }
        val sampled = BitmapFactory.Options()
        while (maxSide / sampled.inSampleSize.coerceAtLeast(1) > 768) {
            sampled.inSampleSize = sampled.inSampleSize.coerceAtLeast(1) * 2
        }
        val bitmap = BitmapFactory.decodeFile(file.path, sampled) ?: throw InvalidImage()
        bitmap.recycle()
        return extension
    }

    private fun addRecord(db: SQLiteDatabase, file: File, hash: String, captureKind: String): Boolean =
        db.insertWithOnConflict(
            "receipt", null, ContentValues().apply {
                put("id", UUID.randomUUID().toString())
                put("sha256", hash)
                put("filename", file.relativeTo(directory).invariantSeparatorsPath)
                put("received_at", file.lastModified())
                put("size_bytes", file.length())
                put("capture_kind", captureKind)
            }, SQLiteDatabase.CONFLICT_IGNORE,
        ) != -1L

    fun approvedArchiveCandidates(origin: String): List<Map<String, String>> = readableDatabase.rawQuery(
        """
        SELECT receipt.id, receipt.filename, receipt_approval.candidate
        FROM receipt_approval JOIN receipt USING (id)
        WHERE receipt_approval.origin = ? AND receipt_approval.state = 'sent'
            AND receipt_approval.candidate_sent = 1
        ORDER BY receipt.id
        """.trimIndent(),
        arrayOf(origin),
    ).use { rows ->
        buildList {
            while (rows.moveToNext()) {
                if (!receiptPath(rows.getString(1)).isFile) continue
                val extraction = JSONObject(rows.getString(2))
                    .optJSONObject("candidate")?.optJSONObject("extraction")
                val date = extraction?.opt("receipt_date") as? String ?: continue
                add(mapOf("id" to rows.getString(0), "receiptDate" to date))
            }
        }
    }

    fun imageFor(id: String): File? = readableDatabase.rawQuery(
        "SELECT filename FROM receipt WHERE id = ?", arrayOf(id),
    ).use { rows ->
        if (rows.moveToFirst()) receiptPath(rows.getString(0)).takeIf(File::isFile) else null
    }

    fun backupSource(id: String): Map<String, Any>? = readableDatabase.rawQuery(
        "SELECT filename, size_bytes, sha256 FROM receipt WHERE id = ?", arrayOf(id),
    ).use { rows ->
        if (!rows.moveToFirst()) return@use null
        val file = receiptPath(rows.getString(0))
        if (!file.isFile) return@use null
        mapOf("path" to file.absolutePath, "bytes" to rows.getLong(1), "sha256" to rows.getString(2))
    }

    fun editSessionPhoto(id: String, action: String): String {
        val db = readableDatabase
        val filename = db.rawQuery("SELECT filename FROM receipt WHERE id = ?", arrayOf(id)).use {
            check(it.moveToFirst())
            it.getString(0)
        }
        val origin = checkNotNull(SESSION_PATH.matchEntire(filename)).groupValues[1]
        val sidecar = ReceiptSessionEdits(File(sessions, origin))
        val edits = sidecar.read()
        val original = ReceiptSessionEdits.Photo(origin)
        val selected = edits[id] ?: original
        when (action) {
            "wide", "close" -> edits[id] = selected.copy(view = action)
            "exclude", "include" -> edits[id] = selected.copy(excluded = action == "exclude")
            "split" -> {
                val group = db.rawQuery(
                    "SELECT id, filename FROM receipt WHERE filename LIKE ?",
                    arrayOf("sessions/$origin/%"),
                ).use { rows ->
                    buildList {
                        while (rows.moveToNext()) {
                            val evidence = rows.getString(0)
                            if ((edits[evidence] ?: original).group != selected.group) continue
                            val position = checkNotNull(SESSION_PATH.matchEntire(rows.getString(1)))
                                .groupValues[2].toInt()
                            add(position to evidence)
                        }
                    }.sortedBy { it.first }
                }
                val start = group.indexOfFirst { it.second == id }
                check(start > 0)
                val nextGroup = UUID.randomUUID().toString()
                for ((_, evidence) in group.drop(start)) {
                    edits[evidence] = (edits[evidence] ?: original).copy(group = nextGroup)
                }
            }
            else -> error("Unsupported session edit")
        }
        sidecar.save(edits)
        return origin
    }

    fun list(): List<Map<String, Any?>> {
        // A complete file may exist if Android stopped before the SQLite insert.
        val db = writableDatabase
        val indexed = db.rawQuery("SELECT sha256 FROM receipt", null).use { rows ->
            mutableSetOf<String>().apply { while (rows.moveToNext()) add(rows.getString(0)) }
        }
        for (file in directory.listFiles().orEmpty()) {
            val hash = RECEIPT_FILE.matchEntire(file.name)?.groupValues?.get(1) ?: continue
            if (file.isFile && indexed.add(hash)) addRecord(db, file, hash, "recovered")
        }
        for (folder in sessions.listFiles().orEmpty()) {
            if (!folder.isDirectory || !SESSION_ID.matches(folder.name)) continue
            val kind = sessionKind(folder)
            for (file in folder.listFiles().orEmpty()) {
                val hash = SESSION_SEGMENT.matchEntire(file.name)?.groupValues?.get(2) ?: continue
                if (file.isFile && indexed.add(hash)) addRecord(db, file, hash, kind)
            }
        }
        val review = mutableMapOf<String, Map<String, ReceiptSessionEdits.Photo>>()
        return db.rawQuery(
            "SELECT id, filename, received_at, size_bytes, capture_kind FROM receipt ORDER BY received_at DESC, id",
            null,
        ).use { rows ->
            buildList {
                while (rows.moveToNext()) {
                    val relative = rows.getString(1)
                    val file = receiptPath(relative)
                    val segment = SESSION_PATH.matchEntire(relative)?.groupValues
                    val origin = segment?.get(1)
                    val id = rows.getString(0)
                    val edit = origin?.let {
                        review.getOrPut(it) { ReceiptSessionEdits(File(sessions, it)).read() }[id]
                    }
                    add(mapOf(
                        "id" to id,
                        "path" to file.takeIf(File::isFile)?.absolutePath,
                        "receivedAt" to rows.getLong(2),
                        "bytes" to rows.getLong(3),
                        "captureKind" to rows.getString(4),
                        "sessionId" to (edit?.group ?: origin),
                        "segmentNumber" to segment?.get(2)?.toIntOrNull(),
                        "receiptView" to edit?.view,
                        "receiptExcluded" to (edit?.excluded == true),
                    ))
                }
            }
        }
    }

    class InvalidImage : IOException()
    class ImageTooLarge : IOException()

    companion object {
        private const val SCREENSHOT_SESSION = ".screenshot"
        private const val MAX_BYTES = 15L * 1024 * 1024
        private val RECEIPT_FILE = Regex("([0-9a-f]{64})\\.(jpg|png)")
        private val SESSION_ID = Regex("[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")
        private val SESSION_SEGMENT = Regex("([1-9][0-9]*)-([0-9a-f]{64})\\.(jpg|png)")
        private val SESSION_PATH = Regex("sessions/(" + SESSION_ID.pattern + ")/" + SESSION_SEGMENT.pattern)
    }
}
