package com.talkerapp.talker

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Display
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.ContextCompat
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class WindowCapturePrototypeService : AccessibilityService() {
    private val inbox by lazy { ReceiptInbox(applicationContext) }
    private val windowManager by lazy { getSystemService(WindowManager::class.java) }
    private val main = Handler(Looper.getMainLooper())
    private var session: String? = null
    private var windowId: Int? = null
    private var generation = 0L
    private var lastSaveDeadline = 0L
    private var busy = false
    private var overlay: LinearLayout? = null
    private var shutter: Button? = null
    private var status: TextView? = null
    private val expire = Runnable { stopSession() }
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = stopSession()
    }

    override fun onServiceConnected() {
        if (!isWindowCaptureEmulator() || packageName != PROTOTYPE_PACKAGE) {
            disableSelf()
            return
        }
        connected = this
        encoder.execute {
            inbox.clearAbandonedWindowImports()
            File(cacheDir, "window-capture").listFiles()
                ?.filter { it.name.startsWith("synthetic-") && it.name.endsWith(".png") }
                ?.forEach { it.delete() }
        }
        ContextCompat.registerReceiver(
            this, screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
    }

    internal fun startSession(): Boolean {
        if (connected !== this || !fixtureHasSameSigner()) return false
        if (session != null) return true
        session = try {
            inbox.startCaptureSession("screenshot")
        } catch (_: Exception) {
            return false
        }
        refreshOverlay()
        return true
    }

    internal fun stopSession() {
        session = null
        generation++
        windowId = null
        lastSaveDeadline = 0L
        main.removeCallbacks(expire)
        hideOverlay()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) = refreshOverlay()

    override fun onInterrupt() = stopSession()

    override fun onUnbind(intent: Intent): Boolean {
        disconnect()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        disconnect()
        super.onDestroy()
    }

    private fun disconnect() {
        if (connected === this) {
            connected = null
            unregisterReceiver(screenOff)
        }
        stopSession()
    }

    private fun fixtureHasSameSigner() =
        packageManager.checkSignatures(packageName, FIXTURE_PACKAGE) == PackageManager.SIGNATURE_MATCH

    private fun eligibleWindow(): Int? {
        if (connected !== this || session == null ||
            !getSystemService(PowerManager::class.java).isInteractive ||
            getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            return null
        }
        if (lastSaveDeadline != 0L && SystemClock.elapsedRealtime() >= lastSaveDeadline) return null
        val active = windows.singleOrNull {
            it.type == AccessibilityWindowInfo.TYPE_APPLICATION && it.isActive && it.displayId == Display.DEFAULT_DISPLAY
        } ?: return null
        return active.id.takeIf { active.root?.packageName == FIXTURE_PACKAGE && fixtureHasSameSigner() }
    }

    private fun refreshOverlay() {
        val target = eligibleWindow()
        if (windowId != target) {
            windowId = target
            generation++
        }
        if (target == null) hideOverlay() else if (overlay == null) showOverlay()
    }

    private fun showOverlay() {
        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setBackgroundColor(Color.rgb(25, 41, 37))
        }
        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            text = "Synthetic window session active"
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            controls.addView(this)
        }
        val buttons = LinearLayout(this)
        shutter = Button(this).apply {
            text = "Capture window"
            isAllCaps = false
            isEnabled = !busy
            setOnClickListener { captureWindow() }
            buttons.addView(this)
        }
        buttons.addView(Button(this).apply {
            text = "Stop window session"
            isAllCaps = false
            setOnClickListener { stopSession() }
        })
        controls.addView(buttons)
        val placement = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = (64 * resources.displayMetrics.density).toInt()
        }
        windowManager.addView(controls, placement)
        overlay = controls
    }

    private fun hideOverlay() {
        overlay?.let(windowManager::removeViewImmediate)
        overlay = null
        shutter = null
        status = null
    }

    private fun captureWindow() {
        if (busy) return
        val expectedWindow = eligibleWindow() ?: return
        val group = session ?: return
        val ticket = generation
        busy = true
        shutter?.isEnabled = false
        status?.text = "Capturing synthetic window"
        takeScreenshotOfWindow(expectedWindow, mainExecutor, object : TakeScreenshotCallback {
            override fun onSuccess(result: ScreenshotResult) {
                if (!matches(group, ticket, expectedWindow)) {
                    result.hardwareBuffer.close()
                    completeCapture(null)
                    return
                }
                encoder.execute {
                    val image = encode(result)
                    main.post {
                        when {
                            !matches(group, ticket, expectedWindow) -> completeCapture(null)
                            image == null -> completeCapture("Could not encode the synthetic screenshot")
                            else -> prepareImport(image, group, ticket, expectedWindow)
                        }
                    }
                }
            }

            override fun onFailure(errorCode: Int) {
                val message = when {
                    !matches(group, ticket, expectedWindow) -> null
                    errorCode == ERROR_TAKE_SCREENSHOT_SECURE_WINDOW -> "Android blocked this protected window"
                    else -> "Android could not capture this window"
                }
                completeCapture(message)
            }
        })
    }

    private fun prepareImport(image: ByteArray, group: String, ticket: Long, expectedWindow: Int) {
        encoder.execute {
            val pending = try {
                inbox.prepareWindowScreenshot(image)
            } catch (_: Exception) {
                null
            }
            main.post {
                pending.use {
                    val message = try {
                        when {
                            !matches(group, ticket, expectedWindow) -> null
                            pending == null -> "Could not save the synthetic screenshot"
                            inbox.publishWindowScreenshot(pending, group) -> {
                                lastSaveDeadline = SystemClock.elapsedRealtime() + ReceiptCameraActivity.IDLE_MS
                                main.removeCallbacks(expire)
                                main.postDelayed(expire, ReceiptCameraActivity.IDLE_MS)
                                "Synthetic screenshot saved"
                            }
                            else -> "Screenshot already in Review"
                        }
                    } catch (_: Exception) {
                        "Could not save the synthetic screenshot"
                    }
                    completeCapture(message)
                }
            }
        }
    }

    private fun matches(group: String, ticket: Long, expectedWindow: Int) =
        session == group && generation == ticket && eligibleWindow() == expectedWindow

    private fun encode(result: ScreenshotResult): ByteArray? =
        try {
            result.hardwareBuffer.use { buffer ->
                val hardware = checkNotNull(Bitmap.wrapHardwareBuffer(buffer, result.colorSpace))
                val image = try {
                    checkNotNull(hardware.copy(Bitmap.Config.ARGB_8888, false))
                } finally {
                    hardware.recycle()
                }
                try {
                    val output = ByteArrayOutputStream()
                    check(image.compress(Bitmap.CompressFormat.PNG, 100, output))
                    output.toByteArray()
                } finally {
                    image.recycle()
                }
            }
        } catch (_: Exception) {
            null
        }

    private fun completeCapture(message: String?) {
        busy = false
        if (message != null) status?.text = message
        shutter?.isEnabled = true
    }

    companion object {
        internal var connected: WindowCapturePrototypeService? = null
            private set
        private val encoder = Executors.newSingleThreadExecutor()
    }
}
