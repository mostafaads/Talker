package com.talkerapp.talker

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.RemoteViews

class ReceiptHomeWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        }
        val camera = Intent(context, ReceiptWidgetEntryActivity::class.java)
        val views = RemoteViews(context.packageName, R.layout.receipt_home_widget).apply {
            setOnClickPendingIntent(R.id.receipt_widget_open, PendingIntent.getActivity(context, 0, open, flags))
            setOnClickPendingIntent(R.id.receipt_widget_camera, PendingIntent.getActivity(context, 1, camera, flags))
        }
        manager.updateAppWidget(ids, views)
    }
}

class ReceiptWidgetEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        cameraRequested = true
        startActivity(Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        })
        finish()
    }

    companion object {
        private var cameraRequested = false

        internal fun consumeCameraRequest(): Boolean =
            cameraRequested.also { cameraRequested = false }
    }
}
