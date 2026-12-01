package com.talkerapp.talker

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray

internal class CashFlowCache(context: Context) :
    SQLiteOpenHelper(context, "talker-cash-flow.db", null, 1) {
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
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        error("Unsupported cash flow cache migration $oldVersion to $newVersion")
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
