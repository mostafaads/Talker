package com.talkerapp.talker

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import android.widget.Button
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import java.util.concurrent.Executors

class ReceiptCameraActivity : ComponentActivity() {
    private val files by lazy { ReceiptCameraFiles(applicationContext) }
    private val inbox by lazy { ReceiptInbox(applicationContext) }
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var viewfinder: PreviewView
    private lateinit var shutter: Button
    private lateinit var status: TextView
    private var camera: ImageCapture? = null
    private var session: String? = null
    private var deadline = 0L
    private var busy = false
    private var leaving = false
    private var stopSession = false
    private var resultMessage: String? = null
    private val expire = Runnable { leave(stop = true) }
    private val cameraPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) bindCamera() else unavailable(R.string.receipt_camera_denied)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.receipt_camera_preview)
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.receipt_camera_root)) { view, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsetsCompat.CONSUMED
        }
        viewfinder = findViewById(R.id.receipt_camera_viewfinder)
        viewfinder.scaleType = PreviewView.ScaleType.FIT_CENTER
        viewfinder.implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        viewfinder.scaleType = PreviewView.ScaleType.FIT_CENTER
        shutter = findViewById(R.id.receipt_camera_shutter)
        status = findViewById(R.id.receipt_camera_status)
        shutter.setOnClickListener { capture() }
        findViewById<Button>(R.id.receipt_camera_done).setOnClickListener { leave(stop = true) }
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() = leave(stop = false)
        })
        session = (savedInstanceState ?: intent.extras)?.getString(SESSION)
        deadline = (savedInstanceState ?: intent.extras)?.getLong(DEADLINE) ?: 0L
        scheduleExpiry()
        if (files.hasPendingPhoto) {
            unavailable(R.string.receipt_camera_pending)
        } else if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            bindCamera()
        } else if (savedInstanceState == null) {
            cameraPermission.launch(Manifest.permission.CAMERA)
        }
    }

    override fun onStart() {
        super.onStart()
        if (!leaving) scheduleExpiry()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString(SESSION, session)
        outState.putLong(DEADLINE, deadline)
        super.onSaveInstanceState(outState)
    }

    private fun bindCamera() {
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener({
            if (leaving || isDestroyed) return@addListener
            try {
                val preview = Preview.Builder().build().apply { setSurfaceProvider(viewfinder.surfaceProvider) }
                val imageCapture = ImageCapture.Builder().build()
                providerFuture.get().bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, preview, imageCapture)
                camera = imageCapture
                viewfinder.previewStreamState.observe(this) { stream ->
                    shutter.isEnabled = !busy && !leaving && stream == PreviewView.StreamState.STREAMING
                    if (shutter.isEnabled && status.text == getString(R.string.receipt_camera_starting)) {
                        status.setText(R.string.receipt_camera_ready)
                    }
                }
            } catch (_: Exception) {
                unavailable(R.string.receipt_camera_unavailable)
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun capture() {
        val imageCapture = camera ?: return
        if (busy || leaving || viewfinder.previewStreamState.value != PreviewView.StreamState.STREAMING) return
        if (deadline != 0L && deadline <= SystemClock.elapsedRealtime()) {
            leave(stop = true)
            return
        }
        try {
            val id = session ?: inbox.startCaptureSession().also { session = it }
            val partial = files.prepare()
            busy = true
            shutter.isEnabled = false
            status.setText(R.string.receipt_camera_saving)
            imageCapture.targetRotation = viewfinder.display?.rotation ?: Surface.ROTATION_0
            try {
                imageCapture.takePicture(
                    ImageCapture.OutputFileOptions.Builder(partial).build(), worker,
                    object : ImageCapture.OnImageSavedCallback {
                        override fun onImageSaved(result: ImageCapture.OutputFileResults) {
                            val message = try {
                                if (files.saveCapture(partial, id, inbox)) R.string.receipt_camera_saved
                                else R.string.receipt_camera_duplicate
                            } catch (_: Exception) {
                                if (files.hasPendingPhoto) R.string.receipt_camera_pending else R.string.receipt_camera_failed
                            } finally {
                                partial.delete()
                            }
                            runOnUiThread { captureFinished(message) }
                        }

                        override fun onError(exception: ImageCaptureException) {
                            partial.delete()
                            runOnUiThread { captureFinished(R.string.receipt_camera_failed) }
                        }
                    },
                )
            } catch (error: Exception) {
                partial.delete()
                throw error
            }
        } catch (_: Exception) {
            captureFinished(if (files.hasPendingPhoto) R.string.receipt_camera_pending else R.string.receipt_camera_failed)
        }
    }

    private fun captureFinished(message: Int) {
        if (isDestroyed) return
        busy = false
        if (message == R.string.receipt_camera_pending) {
            unavailable(message)
            return
        }
        if (message == R.string.receipt_camera_saved) {
            deadline = SystemClock.elapsedRealtime() + IDLE_MS
            scheduleExpiry()
        }
        if (leaving) {
            returnResult()
            return
        }
        status.setText(message)
        shutter.isEnabled = viewfinder.previewStreamState.value == PreviewView.StreamState.STREAMING
    }

    private fun scheduleExpiry() {
        handler.removeCallbacks(expire)
        if (deadline != 0L) handler.postDelayed(expire, (deadline - SystemClock.elapsedRealtime()).coerceAtLeast(0L))
    }

    private fun unavailable(message: Int) {
        resultMessage = getString(message)
        leave(stop = false)
    }

    private fun leave(stop: Boolean) {
        leaving = true
        stopSession = stopSession || stop
        shutter.isEnabled = false
        if (!busy) returnResult()
    }

    private fun returnResult() {
        val stopped = stopSession && session != null
        val result = Intent()
            .putExtra(SESSION, session.takeUnless { stopped || deadline == 0L })
            .putExtra(DEADLINE, if (stopped) 0L else deadline)
            .putExtra(STOPPED, stopped)
            .putExtra(MESSAGE, resultMessage)
        setResult(RESULT_OK, result)
        finish()
    }

    override fun onDestroy() {
        handler.removeCallbacks(expire)
        super.onDestroy()
    }

    companion object {
        const val SESSION = "receipt-capture-session"
        const val DEADLINE = "receipt-capture-deadline"
        const val STOPPED = "receipt-capture-stopped"
        const val MESSAGE = "receipt-capture-message"
        const val IDLE_MS = 120_000L
        private val worker = Executors.newSingleThreadExecutor()
    }
}
