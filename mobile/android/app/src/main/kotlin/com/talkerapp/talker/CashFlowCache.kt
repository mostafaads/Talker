package com.talkerapp.talker

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import org.json.JSONObject

internal class CashFlowCache(context: Context) :
    SQLiteOpenHelper(context, "talker-cash-flow.db", null, 2) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE cash_flow_checkpoint (
                endpoint TEXT PRIMARY KEY NOT NULL,
                cursor TEXT,
                complete INTEGER NOT NULL
            )
            """.trimIndent(),
        )
        db.execSQL(
            """
            CREATE TABLE cash_flow_record (
                endpoint TEXT NOT NULL,
                transaction_id TEXT NOT NULL,
                payload TEXT NOT NULL,
                PRIMARY KEY (endpoint, transaction_id)
            )
            """.trimIndent(),
        )
        createIncomeTables(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        check(oldVersion == 1 && newVersion == 2)
        createIncomeTables(db)
    }

    private fun createIncomeTables(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE income_source (
                endpoint TEXT NOT NULL,
                source_id TEXT NOT NULL,
                label TEXT NOT NULL,
                PRIMARY KEY (endpoint, source_id)
            )
            """.trimIndent(),
        )
        db.execSQL(
            """
            CREATE TABLE pending_income (
                endpoint TEXT NOT NULL,
                event_id TEXT NOT NULL,
                source_id TEXT NOT NULL,
                payload TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'queued',
                PRIMARY KEY (endpoint, event_id)
            )
            """.trimIndent(),
        )
    }

    fun incomeSources(endpoint: String): List<Map<String, String>> =
        readableDatabase.rawQuery(
            "SELECT source_id, label FROM income_source WHERE endpoint = ? ORDER BY label, source_id",
            arrayOf(endpoint),
        ).use { rows ->
            buildList {
                while (rows.moveToNext()) add(mapOf("source_id" to rows.getString(0), "label" to rows.getString(1)))
            }
        }

    fun applyIncomeSources(endpoint: String, payload: String) {
        val rows = JSONArray(payload)
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (index in 0 until rows.length()) {
                val row = rows.getJSONObject(index)
                val values = ContentValues().apply {
                    put("endpoint", endpoint)
                    put("source_id", row.getString("source_id"))
                    put("label", row.getString("label"))
                }
                db.insertWithOnConflict("income_source", null, values, SQLiteDatabase.CONFLICT_IGNORE)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun stageIncome(endpoint: String, payload: String, newSource: String?) {
        val entry = JSONObject(payload)
        val source = entry.getString("income_source_id")
        val db = writableDatabase
        db.beginTransaction()
        try {
            if (newSource != null) {
                db.insertOrThrow("income_source", null, ContentValues().apply {
                    put("endpoint", endpoint)
                    put("source_id", source)
                    put("label", newSource)
                })
            }
            db.insertOrThrow("pending_income", null, ContentValues().apply {
                put("endpoint", endpoint)
                put("event_id", entry.getString("event_id"))
                put("source_id", source)
                put("payload", payload)
            })
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun pendingIncome(endpoint: String): List<Map<String, Any>> =
        readableDatabase.rawQuery(
            """
            SELECT pending_income.payload, pending_income.status, income_source.label
            FROM pending_income JOIN income_source USING (endpoint, source_id)
            WHERE pending_income.endpoint = ? ORDER BY pending_income.rowid
            """.trimIndent(), arrayOf(endpoint),
        ).use { rows ->
            buildList {
                while (rows.moveToNext()) add(mapOf(
                    "payload" to rows.getString(0), "status" to rows.getString(1),
                    "source_label" to rows.getString(2),
                ))
            }
        }

    fun markIncome(endpoint: String, eventId: String, status: String) {
        require(status == "blocked" || status == "sent")
        check(writableDatabase.update("pending_income", ContentValues().apply { put("status", status) },
            "endpoint = ? AND event_id = ?", arrayOf(endpoint, eventId)) == 1)
    }

    fun checkpoint(endpoint: String): Map<String, Any?> = readableDatabase.rawQuery(
        "SELECT cursor, complete FROM cash_flow_checkpoint WHERE endpoint = ?",
        arrayOf(endpoint),
    ).use { rows ->
        if (rows.moveToFirst()) {
            mapOf("cursor" to rows.getString(0), "complete" to (rows.getInt(1) == 1))
        } else {
            mapOf("cursor" to null, "complete" to false)
        }
    }

    fun statement(endpoint: String): Map<String, Any?> {
        val state = checkpoint(endpoint)
        val records = if (state["complete"] == true) {
            readableDatabase.rawQuery(
                "SELECT payload FROM cash_flow_record WHERE endpoint = ?", arrayOf(endpoint),
            ).use { rows ->
                buildList { while (rows.moveToNext()) add(rows.getString(0)) }
            }
        } else {
            emptyList()
        }
        return mapOf("complete" to state["complete"], "records" to records)
    }

    fun applyPage(endpoint: String, cursor: String?, payload: String, replace: Boolean, complete: Boolean) {
        val records = JSONArray(payload)
        val db = writableDatabase
        db.beginTransaction()
        try {
            if (replace) db.delete("cash_flow_record", "endpoint = ?", arrayOf(endpoint))
            for (index in 0 until records.length()) {
                val record = records.getJSONObject(index)
                val values = ContentValues().apply {
                    put("endpoint", endpoint)
                    put("transaction_id", record.getString("transaction_id"))
                    put("payload", record.toString())
                }
                check(db.insertWithOnConflict("cash_flow_record", null, values, SQLiteDatabase.CONFLICT_REPLACE) != -1L)
                if (record.getString("kind") == "income") {
                    db.delete("pending_income", "endpoint = ? AND event_id = ?",
                        arrayOf(endpoint, record.getString("event_id")))
                }
            }
            val checkpoint = ContentValues().apply {
                put("endpoint", endpoint)
                put("cursor", cursor)
                put("complete", if (complete) 1 else 0)
            }
            check(db.insertWithOnConflict("cash_flow_checkpoint", null, checkpoint, SQLiteDatabase.CONFLICT_REPLACE) != -1L)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }
}
