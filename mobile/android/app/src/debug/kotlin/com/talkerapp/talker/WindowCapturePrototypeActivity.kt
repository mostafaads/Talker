package com.talkerapp.talker

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.FileProvider

internal const val PROTOTYPE_PACKAGE = "com.talkerapp.talker.windowprototype"
internal const val FIXTURE_PACKAGE = "com.talkerapp.receiptfixture"

internal fun isWindowCaptureEmulator() =
    Build.VERSION.SDK_INT == 36 && Build.HARDWARE == "ranchu"

class WindowCaptureFileProvider : FileProvider()

class WindowCapturePrototypeActivity : Activity() {
    private lateinit var status: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!isWindowCaptureEmulator() || packageName != PROTOTYPE_PACKAGE) {
            finish()
            return
        }
        val controls = prototypeControls()
        status = TextView(this)
        controls.addView(status)
        controls.addButton("Accessibility settings") {
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
        }
        controls.addButton("Start synthetic window session") {
            val service = WindowCapturePrototypeService.connected
            if (service?.startSession() != true) {
                status.text = "Enable Talker synthetic window capture and install the test app."
            } else {
                startActivity(Intent().setClassName(FIXTURE_PACKAGE, WindowCaptureFixtureActivity::class.java.name))
            }
        }
        controls.addButton("Stop synthetic window session") {
            WindowCapturePrototypeService.connected?.stopSession()
            status.text = "Session stopped"
        }
        setContentView(controls)
    }

    override fun onResume() {
        super.onResume()
        if (!::status.isInitialized) return
        status.text = if (WindowCapturePrototypeService.connected == null) {
            "Synthetic window capture is disabled"
        } else {
            "Synthetic window capture is available"
        }
    }
}

class WindowCaptureFixtureActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!isWindowCaptureEmulator() || packageName != FIXTURE_PACKAGE) {
            finish()
            return
        }
        val controls = prototypeControls()
        val receipt = TextView(this).apply { textSize = 24f }
        controls.addView(receipt)
        fun showReceipt(second: Boolean) {
            receipt.text = if (second) {
                "SYNTHETIC RECEIPT\nChocolate EUR 5.00\nSoap EUR 3.00\nTotal EUR 18.00"
            } else {
                "SYNTHETIC RECEIPT\nTissues EUR 10.00\nChocolate EUR 5.00"
            }
        }
        showReceipt(false)
        controls.addButton("Next receipt view") { showReceipt(true) }
        controls.addButton("Protect synthetic window") {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            receipt.text = "SECURE SYNTHETIC CONTROL"
        }
        setContentView(controls)
    }
}

private fun Context.prototypeControls() = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    setPadding(32, 96, 32, 48)
    setBackgroundColor(android.graphics.Color.WHITE)
}

private fun LinearLayout.addButton(title: String, action: () -> Unit) {
    addView(Button(context).apply {
        text = title
        isAllCaps = false
        setOnClickListener { action() }
    })
}
