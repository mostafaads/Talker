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
import java.util.UUID

internal class ReceiptInbox(private val context: Context) :
    SQLiteOpenHelper(context, "receipt-inbox.db", null, 2) {

    private val directory by lazy {
        File(context.noBackupFilesDir, "receipt-inbox").apply {
            check(isDirectory || mkdirs())
        }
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
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        check(oldVersion == 1 && newVersion == 2)
        db.execSQL("ALTER TABLE receipt ADD COLUMN capture_kind TEXT NOT NULL DEFAULT 'manual_share'")
    }

    fun receive(uri: Uri, captureKind: String = "manual_share"): Boolean {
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
            val file = File(directory, "$hash.$extension")
            if (!file.exists() && !pendingFile.renameTo(file)) {
                throw IOException("Could not finish staging shared image")
            }
            return addRecord(writableDatabase, file, hash, captureKind)
        } finally {
            pendingFile.delete()
        }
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
                put("filename", file.name)
                put("received_at", file.lastModified())
                put("size_bytes", file.length())
                put("capture_kind", captureKind)
            }, SQLiteDatabase.CONFLICT_IGNORE,
        ) != -1L

    fun imageFor(id: String): File? = readableDatabase.rawQuery(
        "SELECT filename FROM receipt WHERE id = ?", arrayOf(id),
    ).use { rows ->
        if (rows.moveToFirst()) File(directory, rows.getString(0)).takeIf(File::isFile) else null
    }

    fun backupSource(id: String): Map<String, Any>? = readableDatabase.rawQuery(
        "SELECT filename, size_bytes, sha256 FROM receipt WHERE id = ?", arrayOf(id),
    ).use { rows ->
        if (!rows.moveToFirst()) return@use null
        val file = File(directory, rows.getString(0))
        if (!file.isFile) return@use null
        mapOf("path" to file.absolutePath, "bytes" to rows.getLong(1), "sha256" to rows.getString(2))
    }

    fun list(): List<Map<String, Any?>> {
        // A complete file may exist if Android stopped before the SQLite insert.
        val db = writableDatabase
        val indexed = db.rawQuery("SELECT sha256 FROM receipt", null).use { rows ->
            buildSet { while (rows.moveToNext()) add(rows.getString(0)) }
        }
        for (file in directory.listFiles().orEmpty()) {
            val hash = RECEIPT_FILE.matchEntire(file.name)?.groupValues?.get(1) ?: continue
            if (file.isFile && hash !in indexed) addRecord(db, file, hash, "recovered")
        }
        return db.rawQuery(
            "SELECT id, filename, received_at, size_bytes, capture_kind FROM receipt ORDER BY received_at DESC, id",
            null,
        ).use { rows ->
            buildList {
                while (rows.moveToNext()) {
                    val file = File(directory, rows.getString(1))
                    add(mapOf(
                        "id" to rows.getString(0),
                        "path" to file.takeIf(File::isFile)?.absolutePath,
                        "receivedAt" to rows.getLong(2),
                        "bytes" to rows.getLong(3),
                        "captureKind" to rows.getString(4),
                    ))
                }
            }
        }
    }

    class InvalidImage : IOException()
    class ImageTooLarge : IOException()

    companion object {
        private const val MAX_BYTES = 15L * 1024 * 1024
        private val RECEIPT_FILE = Regex("([0-9a-f]{64})\\.(jpg|png)")
    }
}
