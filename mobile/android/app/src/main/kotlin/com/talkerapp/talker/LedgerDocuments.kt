package com.talkerapp.talker

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class LedgerDocuments(private val activity: Activity) {
    private val directory by lazy { File(activity.cacheDir, "ledger-downloads").canonicalFile }
    private var pending: Pair<File, MethodChannel.Result>? = null

    fun prepare(): String {
        check(directory.isDirectory || directory.mkdirs())
        val stale = System.currentTimeMillis() - 60 * 60 * 1000
        directory.listFiles().orEmpty().forEach { file ->
            if (file.name.startsWith("ledger-") && file.name.endsWith(".part") &&
                file != pending?.first && file.lastModified() < stale
            ) {
                file.delete()
            }
        }
        return File.createTempFile("ledger-", ".part", directory).path
    }

    @Suppress("DEPRECATION")
    fun chooseDestination(path: String, name: String, result: MethodChannel.Result) {
        val file = File(path).canonicalFile
        check(pending == null && file.parentFile == directory && file.isFile && file.length() > 0)
        val format = name.substringAfterLast('.')
        val type = checkNotNull(types[format])
        require(Regex("talker-ledger-[0-9-]{21}\\.(json|csv|xlsx)").matches(name))
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            setType(type)
            putExtra(Intent.EXTRA_TITLE, name)
        }
        pending = file to result
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (error: Exception) {
            pending = null
            throw error
        }
    }

    fun finish(resultCode: Int, destination: Uri?) {
        val (file, result) = pending ?: return
        pending = null
        if (resultCode != Activity.RESULT_OK || destination == null) {
            result.success(false)
            return
        }
        io.execute {
            try {
                val output = checkNotNull(activity.contentResolver.openOutputStream(destination, "wt"))
                output.use { stream -> file.inputStream().use { it.copyTo(stream) } }
                activity.runOnUiThread { result.success(true) }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("EXPORT", "Could not write to the selected location", null)
                }
            }
        }
    }

    companion object {
        const val REQUEST = 419
        private val io = Executors.newSingleThreadExecutor()
        private val types = mapOf(
            "json" to "application/json",
            "csv" to "text/csv",
            "xlsx" to "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        )
    }
}
