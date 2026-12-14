package com.talkerapp.talker

import android.content.SharedPreferences
import io.flutter.plugin.common.MethodCall

/** Shared archive operations for the UI and a headless Flutter engine. */
internal class LedgerArchivePlatform(
    private val desktopPreferences: SharedPreferences,
    private val backupPreferences: SharedPreferences,
    private val archive: LedgerArchiveStaging,
    private val readStatement: (String) -> Map<String, Any?>,
    private val pendingCorrections: (String) -> List<String>,
    private val readNetwork: () -> String,
) {
    // Run on the same executor as desktop switching and category decisions.
    fun handle(call: MethodCall): Any? {
        val origin = checkNotNull(call.argument<String>("origin"))
        if (desktopPreferences.getString("origin", null) != origin) return null

        val key = "ledger-automatic|$origin"
        val prefs = backupPreferences.all
        val automatic = prefs[key] == true
        return when (call.method) {
            "ledgerArchiveAutomatic" -> automatic
            "ledgerArchiveExecutionState" -> mapOf(
                "automatic" to automatic,
                "startMinute" to prefs["archiveStartMinute"],
                "endMinute" to prefs["archiveEndMinute"],
                "mobileData" to (prefs["mobileData"] == true),
                "network" to readNetwork(),
                "statement" to if (automatic) readStatement(origin) else null,
                "pendingCorrections" to if (automatic) pendingCorrections(origin) else null,
            )
            "setLedgerArchiveAutomatic" -> backupPreferences.edit()
                .putBoolean(key, checkNotNull(call.argument<Boolean>("enabled"))).commit()
            "pendingLedgerWirelessUpload" -> archive.pendingWirelessUpload(origin)
            "saveLedgerWirelessReceipt" -> {
                if (!automatic) return false
                archive.saveWirelessReceipt(
                    origin,
                    checkNotNull(call.argument<String>("manifest")),
                    checkNotNull(call.argument<String>("verifiedAt")),
                )
                true
            }
            else -> error("Unknown ledger archive operation")
        }
    }
}
