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
import org.json.JSONArray
import org.json.JSONObject

internal class OutboxDatabase(context: Context) :
    SQLiteOpenHelper(context, "talker-outbox.db", null, 3) {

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
                destination TEXT,
                error TEXT
            )
            """.trimIndent(),
        )
        db.execSQL("CREATE TABLE sync_state (key TEXT PRIMARY KEY NOT NULL, value INTEGER NOT NULL)")
        createLedger(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        check(oldVersion in 1..2 && newVersion == 3)
        if (oldVersion == 1) {
            createLedger(db)
            db.rawQuery("SELECT payload FROM outbox", null).use { rows ->
                while (rows.moveToNext()) {
                    val values = ledgerValues(JSONObject(rows.getString(0)))
                    values.put("phone_authored", 1)
                    db.insertOrThrow("ledger", null, values)
                }
            }
        } else {
            db.execSQL("ALTER TABLE ledger ADD COLUMN category_node_id TEXT")
            db.execSQL("ALTER TABLE ledger_cursor ADD COLUMN version INTEGER NOT NULL DEFAULT 1")
        }
        db.execSQL("ALTER TABLE outbox ADD COLUMN destination TEXT")
    }

    private fun createLedger(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE ledger (
                event_id TEXT PRIMARY KEY NOT NULL,
                transaction_id TEXT UNIQUE,
                occurred_at TEXT NOT NULL,
                time_zone TEXT NOT NULL,
                merchant TEXT NOT NULL,
                amount_minor INTEGER NOT NULL,
                currency TEXT NOT NULL,
                category_id TEXT NOT NULL,
                category_node_id TEXT,
                source TEXT NOT NULL,
                status TEXT NOT NULL,
                phone_authored INTEGER NOT NULL DEFAULT 0,
                desktop_endpoint TEXT
            )
            """.trimIndent(),
        )
        db.execSQL("CREATE TABLE ledger_cursor (endpoint TEXT PRIMARY KEY NOT NULL, value TEXT, version INTEGER NOT NULL DEFAULT 1)")
    }

    private fun ledgerValues(json: JSONObject) = ContentValues().apply {
        put("event_id", json.getString("event_id"))
        if (json.isNull("transaction_id")) putNull("transaction_id")
        else put("transaction_id", json.getString("transaction_id"))
        put("occurred_at", json.getString("occurred_at"))
        put("time_zone", json.getString("time_zone"))
        put("merchant", json.getString("merchant"))
        put("amount_minor", json.getLong("amount_minor"))
        put("currency", json.getString("currency"))
        put("category_id", json.optString("category_id", "uncategorized"))
        if (json.isNull("category_node_id")) putNull("category_node_id")
        else put("category_node_id", json.getString("category_node_id"))
        put("source", json.optString("source", "manual_cash"))
        put("status", json.optString("status", "queued"))
    }

    fun enqueue(merchant: String, amount: Int, category: String, node: String?, destination: String?) {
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
        if (node != null) {
            require(destination != null && destination.isNotBlank())
            val identifier = UUID.fromString(node)
            require(identifier.version() == 4 && identifier.toString() == node)
            payload.put("category_id", category)
            payload.put("category_node_id", node)
        } else if (category != "uncategorized") {
            payload.put("category_id", category)
        }
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.insertOrThrow("outbox", null, ContentValues().apply {
                put("id", id)
                put("payload", payload.toString())
                put("captured_at", now)
                if (node != null) put("destination", destination)
            })
            val entry = ledgerValues(payload)
            entry.put("phone_authored", 1)
            if (node != null) entry.put("desktop_endpoint", destination)
            db.insertOrThrow("ledger", null, entry)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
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

    fun due(includeCategorized: Boolean, origin: String?, includeCustom: Boolean): List<Map<String, Any>> = readableDatabase.rawQuery(
        """
        SELECT id, payload, attempts FROM outbox
        JOIN ledger ON ledger.event_id = outbox.id
        WHERE blocked = 0 AND retry_at <= ? AND (? = '1' OR category_id = 'uncategorized')
          AND (destination IS NULL OR (? = '1' AND destination = ?))
        ORDER BY captured_at, id LIMIT 50
        """.trimIndent(),
        arrayOf(System.currentTimeMillis().toString(), if (includeCategorized) "1" else "0",
            if (includeCustom) "1" else "0", origin ?: ""),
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

    fun ledger(endpoint: String? = null): List<Map<String, Any?>> = readableDatabase.rawQuery(
        """
        SELECT ledger.event_id, transaction_id, occurred_at, time_zone, merchant, amount_minor,
            currency, category_id, source,
            CASE WHEN outbox.blocked = 1 THEN 'blocked'
                 WHEN outbox.id IS NOT NULL THEN 'queued'
                 ELSE ledger.status END, category_node_id
        FROM ledger LEFT JOIN outbox ON outbox.id = ledger.event_id
        WHERE ${if (endpoint == null) "1" else "ledger.desktop_endpoint = ?"}
        """.trimIndent(), endpoint?.let { arrayOf(it) },
    ).use { rows ->
        buildList {
            while (rows.moveToNext()) {
                add(mapOf(
                    "event_id" to rows.getString(0),
                    "transaction_id" to rows.getString(1),
                    "occurred_at" to rows.getString(2),
                    "time_zone" to rows.getString(3),
                    "merchant" to rows.getString(4),
                    "amount_minor" to rows.getLong(5),
                    "currency" to rows.getString(6),
                    "category_id" to rows.getString(7),
                    "source" to rows.getString(8),
                    "status" to rows.getString(9),
                    "category_node_id" to rows.getString(10),
                ))
            }
        }
    }

    fun ledgerCursor(endpoint: String, version: Int): String? = readableDatabase.rawQuery(
        "SELECT value FROM ledger_cursor WHERE endpoint = ? AND version = ?", arrayOf(endpoint, version.toString()),
    ).use { rows -> if (rows.moveToFirst()) rows.getString(0) else null }

    fun applyLedgerPage(endpoint: String, cursor: String?, payload: String, replace: Boolean, version: Int) {
        require(version == 1 || version == 3)
        val records = JSONArray(payload)
        val db = writableDatabase
        db.beginTransaction()
        try {
            val previousVersion = db.rawQuery("SELECT version FROM ledger_cursor WHERE endpoint = ?", arrayOf(endpoint)).use {
                if (it.moveToFirst()) it.getInt(0) else null
            }
            if (replace || (previousVersion != null && previousVersion != version)) {
                db.delete("ledger", "desktop_endpoint = ? AND phone_authored = 0", arrayOf(endpoint))
            }
            for (index in 0 until records.length()) {
                val record = records.getJSONObject(index)
                val values = ledgerValues(record)
                values.put("desktop_endpoint", endpoint)
                val id = record.getString("event_id")
                val transactionId = record.getString("transaction_id")
                if (db.update("ledger", values, "transaction_id = ?", arrayOf(transactionId)) == 0 &&
                    db.update("ledger", values, "event_id = ?", arrayOf(id)) == 0
                ) {
                    db.insertOrThrow("ledger", null, values)
                }
            }
            val checkpoint = ContentValues().apply {
                put("endpoint", endpoint)
                put("value", cursor)
                put("version", version)
            }
            check(db.insertWithOnConflict("ledger_cursor", null, checkpoint, SQLiteDatabase.CONFLICT_REPLACE) != -1L)
            recordSync(db)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun acknowledge(id: String, transactionId: String) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val confirmed = ContentValues().apply {
                put("transaction_id", transactionId)
                put("status", "confirmed")
            }
            check(db.update("ledger", confirmed, "event_id = ?", arrayOf(id)) == 1)
            check(db.delete("outbox", "id = ?", arrayOf(id)) == 1)
            recordSync(db)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private fun recordSync(db: SQLiteDatabase) {
        val state = ContentValues().apply {
            put("key", "last_sync")
            put("value", System.currentTimeMillis())
        }
        check(db.insertWithOnConflict("sync_state", null, state, SQLiteDatabase.CONFLICT_REPLACE) != -1L)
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
