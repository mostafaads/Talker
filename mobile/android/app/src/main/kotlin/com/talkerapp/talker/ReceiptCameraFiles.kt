package com.talkerapp.talker

import android.content.Context
import androidx.core.content.FileProvider
import java.io.File

internal class ReceiptCameraFiles(private val context: Context) {
    private val folder = File(context.filesDir, "receipt-camera")
    private val preferences = context.getSharedPreferences("receipt-capture", Context.MODE_PRIVATE)
    private val ready = File(folder, "ready.jpg")
    private val legacy = File(folder, "capture.jpg")
    val pendingSession get() = preferences.getString("pending-session", null)
    val hasPendingPhoto get() = ready.isFile || legacy.length() > 0L

    fun prepare(): File {
        check(!hasPendingPhoto)
        return File.createTempFile("receipt-preview-", ".part", context.cacheDir)
    }

    fun saveCapture(partial: File, session: String, inbox: ReceiptInbox): Boolean = synchronized(lock) {
        check(!hasPendingPhoto && partial.length() > 0L)
        check(folder.isDirectory || folder.mkdirs())
        check(preferences.edit().putString("pending-session", session).commit())
        check(partial.renameTo(ready))
        importReady(inbox)
    }

    fun save(inbox: ReceiptInbox): Boolean = synchronized(lock) { importReady(inbox) }

    private fun importReady(inbox: ReceiptInbox): Boolean {
        if (!ready.isFile) check(legacy.length() > 0L && legacy.renameTo(ready))
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.receipt_camera", ready)
        val saved = inbox.receive(uri, "camera_photo", pendingSession)
        check(ready.delete())
        preferences.edit().remove("pending-session").apply()
        return saved
    }

    private companion object {
        val lock = Any()
    }
}
