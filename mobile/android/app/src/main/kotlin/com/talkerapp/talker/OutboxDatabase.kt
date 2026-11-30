package com.talkerapp.talker

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import org.json.JSONObject

internal class OutboxDatabase(context: Context) :
    SQLiteOpenHelper(context, "talker-outbox.db", null, 1) {

    private val path = context.getDatabasePath("talker-outbox.db")

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE outbox (
                id TEXT PRIMARY KEY NOT NULL,
                payload TEXT NOT NULL,
                captured_at INTEGER NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                retry_at INTEGER NOT NULL DEFAULT 0,
                blocked INTEGER NOT NULL DEFAULT 0,
                error TEXT
            )
            """.trimIndent(),
        )
        db.execSQL("CREATE TABLE sync_state (key TEXT PRIMARY KEY NOT NULL, value INTEGER NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        error("Unsupported outbox schema upgrade from $oldVersion to $newVersion")
    }

    fun enqueue(merchant: String, amount: Int) {
        require(merchant.isNotBlank() && merchant.codePointCount(0, merchant.length) <= 120)
        require(merchant.none { it.code < 32 } && amount in 1..999_999_999)
        val id = UUID.randomUUID().toString()
        val now = System.currentTimeMillis()
        val utc = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.ROOT).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        val payload = JSONObject()
            .put("event_id", id)
            .put("type", "manual_cash")
            .put("occurred_at", utc.format(Date(now)))
            .put("time_zone", "Africa/Cairo")
            .put("merchant", merchant)
            .put("amount_minor", amount)
            .put("currency", "EGP")
        writableDatabase.insertOrThrow("outbox", null, ContentValues().apply {
            put("id", id)
            put("payload", payload.toString())
            put("captured_at", now)
        })
    }

    fun status(): Map<String, Any?> {
        val db = readableDatabase
        val status = mutableMapOf<String, Any?>()
        db.rawQuery(
            "SELECT COUNT(*), COALESCE(SUM(blocked), 0) FROM outbox", null,
        ).use { rows ->
            rows.moveToFirst()
            status["blocked"] = rows.getInt(1)
            status["queued"] = rows.getInt(0) - rows.getInt(1)
        }
        db.rawQuery(
            "SELECT value FROM sync_state WHERE key = 'last_sync'", null,
        ).use { rows ->
            status["lastSync"] = if (rows.moveToFirst()) rows.getLong(0) else null
        }
        db.rawQuery(
            """
            SELECT error FROM outbox WHERE error IS NOT NULL
            ORDER BY blocked DESC, retry_at DESC LIMIT 1
            """.trimIndent(), null,
        ).use { rows ->
            status["error"] = if (rows.moveToFirst()) rows.getString(0) else null
        }
        status["bytes"] = listOf("", "-journal", "-wal", "-shm")
            .sumOf { File(path.path + it).length() }
        return status
    }

    fun due(): List<Map<String, Any>> = readableDatabase.rawQuery(
        """
        SELECT id, payload, attempts FROM outbox
        WHERE blocked = 0 AND retry_at <= ?
        ORDER BY captured_at, id LIMIT 50
        """.trimIndent(),
        arrayOf(System.currentTimeMillis().toString()),
    ).use { rows ->
        buildList {
            while (rows.moveToNext()) {
                add(mapOf(
                    "id" to rows.getString(0),
                    "payload" to rows.getString(1),
                    "attempts" to rows.getInt(2),
                ))
            }
        }
    }

    fun acknowledge(id: String) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            check(db.delete("outbox", "id = ?", arrayOf(id)) == 1)
            db.insertWithOnConflict("sync_state", null, ContentValues().apply {
                put("key", "last_sync")
                put("value", System.currentTimeMillis())
            }, SQLiteDatabase.CONFLICT_REPLACE).also { check(it != -1L) }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun fail(id: String, retryAt: Long, error: String, blocked: Boolean) {
        writableDatabase.execSQL(
            """
            UPDATE outbox SET attempts = MIN(attempts + 1, 6),
                retry_at = ?, error = ?, blocked = ? WHERE id = ?
            """.trimIndent(),
            arrayOf<Any>(retryAt, error, if (blocked) 1 else 0, id),
        )
    }
}
