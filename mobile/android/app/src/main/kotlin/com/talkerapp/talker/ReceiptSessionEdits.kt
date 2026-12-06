package com.talkerapp.talker

import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException

internal class ReceiptSessionEdits(folder: File) {
    data class Photo(
        val group: String,
        val view: String? = null,
        val excluded: Boolean = false,
    )

    private val file = AtomicFile(File(folder, "review.json"))

    fun read(): MutableMap<String, Photo> {
        val record = try {
            file.openRead().use { JSONObject(it.bufferedReader().readText()) }
        } catch (_: FileNotFoundException) {
            return mutableMapOf()
        }
        return record.keys().asSequence().associateWith { id ->
            val row = record.getJSONObject(id)
            Photo(row.getString("group"), row.optString("view").ifEmpty { null }, row.getBoolean("excluded"))
        }.toMutableMap()
    }

    fun save(edits: Map<String, Photo>) {
        val document = JSONObject()
        for ((id, photo) in edits) {
            document.put(id, JSONObject()
                .put("group", photo.group)
                .put("view", photo.view ?: "")
                .put("excluded", photo.excluded))
        }
        val output = file.startWrite()
        try {
            output.write(document.toString().toByteArray(Charsets.UTF_8))
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
    }
}
