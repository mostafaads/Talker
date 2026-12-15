package com.talkerapp.talker

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.UUID

internal class SafetyNetDatabase(context: Context) :
    SQLiteOpenHelper(context, "talker-safety-net.db", null, 1) {
    override fun onConfigure(db: SQLiteDatabase) {
        db.setForeignKeyConstraintsEnabled(true)
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE asset (
                asset_id TEXT PRIMARY KEY NOT NULL,
                label TEXT NOT NULL,
                asset_type TEXT NOT NULL,
                availability TEXT
            )
            """.trimIndent(),
        )
        db.execSQL(
            """
            CREATE TABLE valuation (
                snapshot_id TEXT PRIMARY KEY NOT NULL,
                asset_id TEXT NOT NULL REFERENCES asset(asset_id),
                valuation_date TEXT NOT NULL,
                amount_minor INTEGER NOT NULL CHECK (amount_minor >= 0),
                currency TEXT NOT NULL
            )
            """.trimIndent(),
        )
        db.execSQL("CREATE INDEX valuation_history ON valuation(asset_id, valuation_date)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        error("Unsupported safety-net database migration $oldVersion to $newVersion")
    }

    fun addAsset(label: String, type: String, availability: String?) {
        require(label.isNotBlank() && label.codePointCount(0, label.length) <= 120)
        require(label.none { it.code < 32 })
        require(type in setOf("savings", "investment", "property", "other"))
        require(availability == null || availability in setOf("readily_available", "less_liquid"))
        writableDatabase.insertOrThrow("asset", null, ContentValues().apply {
            put("asset_id", UUID.randomUUID().toString())
            put("label", label)
            put("asset_type", type)
            put("availability", availability)
        })
    }

    fun addValuation(assetId: String, date: String, amount: Long, currency: String) {
        require(Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}").matches(date))
        SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { isLenient = false }.parse(date)
        require(amount in 0..99_999_999_999_999 && currency in setOf("EGP", "USD"))
        writableDatabase.insertOrThrow("valuation", null, ContentValues().apply {
            put("snapshot_id", UUID.randomUUID().toString())
            put("asset_id", assetId)
            put("valuation_date", date)
            put("amount_minor", amount)
            put("currency", currency)
        })
    }

    fun assets(): List<Map<String, Any?>> = readableDatabase.rawQuery(
        "SELECT asset_id, label, asset_type, availability FROM asset ORDER BY label COLLATE NOCASE, rowid",
        null,
    ).use { rows ->
        buildList {
            while (rows.moveToNext()) {
                add(mapOf(
                    "asset_id" to rows.getString(0),
                    "label" to rows.getString(1),
                    "asset_type" to rows.getString(2),
                    "availability" to rows.getString(3),
                ))
            }
        }
    }

    fun valuations(assetId: String? = null): List<Map<String, Any>> {
        val selection = if (assetId == null) {
            "WHERE rowid = (SELECT previous.rowid FROM valuation previous " +
                "WHERE previous.asset_id = valuation.asset_id " +
                "ORDER BY previous.valuation_date DESC, previous.rowid DESC LIMIT 1)"
        } else {
            "WHERE asset_id = ?"
        }
        return readableDatabase.rawQuery(
            "SELECT snapshot_id, asset_id, valuation_date, amount_minor, currency FROM valuation " +
                "$selection ORDER BY valuation_date DESC, rowid DESC",
            assetId?.let { arrayOf(it) },
        ).use { rows ->
            buildList {
                while (rows.moveToNext()) {
                    add(mapOf(
                        "snapshot_id" to rows.getString(0),
                        "asset_id" to rows.getString(1),
                        "valuation_date" to rows.getString(2),
                        "amount_minor" to rows.getLong(3),
                        "currency" to rows.getString(4),
                    ))
                }
            }
        }
    }

    fun overview(): Map<String, Any> = mapOf("assets" to assets(), "valuations" to valuations())
}
