package com.talkerapp.talker

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Parcelable
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val ledgerDocuments by lazy { LedgerDocuments(this) }
    private val ledgerArchive by lazy { LedgerArchiveStaging(File(noBackupFilesDir, "ledger-archives")) }
    private val database by lazy { OutboxDatabase(applicationContext) }
    private val cashFlow by lazy { CashFlowCache(applicationContext) }
    private val bankPreferences by lazy { getSharedPreferences("bank-review", MODE_PRIVATE) }
    private val desktopPreferences by lazy { getSharedPreferences("desktop-connection", MODE_PRIVATE) }
    private val categoryPreferences by lazy { getSharedPreferences("category-decisions", MODE_PRIVATE) }
    private val backupPreferences by lazy { getSharedPreferences("receipt-backup", MODE_PRIVATE) }
    private val receipts by lazy { ReceiptInbox(applicationContext) }
    private val receiptReader by lazy { ReceiptTextReader(applicationContext) }
    private val analysisRetries by lazy { ReceiptAnalysisRetries(noBackupFilesDir) }
    private val safetyNet by lazy { SafetyNetDatabase(applicationContext) }
    private var reviewChannel: MethodChannel? = null
    private val usbArchive by lazy {
        UsbArchiveDocuments(contentResolver, backupPreferences, receipts, File(noBackupFilesDir, "usb-confirmations"))
    }
    private var pendingUsbArchive: Triple<String, Boolean, MethodChannel.Result>? = null
    private var pendingUsbIdentity: MethodChannel.Result? = null
    private var pendingUsbReturn: Pair<String, MethodChannel.Result>? = null
    private var pendingLedgerReturn: Pair<String, MethodChannel.Result>? = null
    private var takingPhoto = false
    private var captureSession: String? = null
    private var screenshotSession = false
    private var captureDeadline = 0L
    private var captureOffUntil = 0L
    private var reviewFromWidget = false
    private val cameraFiles by lazy { ReceiptCameraFiles(applicationContext) }
    private var galleryCaptureKind: String? = null
    private var gallerySession: String? = null
    private var importingPhoto = false

    private fun categoryCorrectionKey(origin: String, transaction: String) = "$origin|$transaction"

    private fun pendingCategoryCorrections(origin: String): List<String> {
        val prefix = categoryCorrectionKey(origin, "")
        return categoryPreferences.all.keys.filter { it.startsWith(prefix) }.map { it.removePrefix(prefix) }
    }

    private fun backupNetwork(): String {
        val manager = getSystemService(ConnectivityManager::class.java)
        val caps = manager.getNetworkCapabilities(manager.activeNetwork)
        val wifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        val cellular = caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true
        val vpn = caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        return when {
            wifi && !cellular && !vpn -> "wifi"
            wifi || cellular -> "mobileData"
            else -> "offline"
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        takingPhoto = savedInstanceState?.getBoolean(CAMERA_ACTIVE) ?: false
        captureSession = savedInstanceState?.getString(CAPTURE_SESSION)
        screenshotSession = savedInstanceState?.getBoolean(SCREENSHOT_SESSION) ?: false
        captureDeadline = savedInstanceState?.getLong(CAPTURE_DEADLINE) ?: 0L
        captureOffUntil = savedInstanceState?.getLong(CAPTURE_OFF_UNTIL) ?: 0L
        galleryCaptureKind = savedInstanceState?.getString(GALLERY_KIND)
        gallerySession = savedInstanceState?.getString(GALLERY_SESSION)
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) receiveImage(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean(CAMERA_ACTIVE, takingPhoto)
        outState.putString(CAPTURE_SESSION, captureSession)
        outState.putBoolean(SCREENSHOT_SESSION, screenshotSession)
        outState.putLong(CAPTURE_DEADLINE, captureDeadline)
        outState.putLong(CAPTURE_OFF_UNTIL, captureOffUntil)
        outState.putString(GALLERY_KIND, galleryCaptureKind)
        outState.putString(GALLERY_SESSION, gallerySession)
        super.onSaveInstanceState(outState)
    }

    override fun onPostResume() {
        super.onPostResume()
        if (!ReceiptWidgetEntryActivity.consumeCameraRequest()) return
        reviewFromWidget = true
        reviewChannel?.invokeMethod("inboxChanged", null)
        if (takingPhoto || importingPhoto) return
        if (cameraFiles.hasPendingPhoto) {
            notifyReview("Retry the saved photo before taking another")
            return
        }
        try {
            takePhoto()
        } catch (_: Exception) {
            notifyReview("Could not open the receipt camera")
        }
    }

    @Suppress("DEPRECATION")
    private fun takePhoto() {
        check(!takingPhoto && !importingPhoto && !cameraFiles.hasPendingPhoto && galleryCaptureKind == null)
        expireCaptureSession()
        if (screenshotSession) stopCaptureSession(showOff = false)
        screenshotSession = false
        captureOffUntil = 0L
        val capture = Intent(this, ReceiptCameraActivity::class.java).apply {
            putExtra(ReceiptCameraActivity.SESSION, captureSession)
            putExtra(ReceiptCameraActivity.DEADLINE, captureDeadline)
        }
        try {
            takingPhoto = true
            startActivityForResult(capture, CAMERA_REQUEST)
        } catch (error: Exception) {
            takingPhoto = false
            throw error
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == LedgerDocuments.REQUEST) {
            ledgerDocuments.finish(resultCode, data?.data)
            return
        }
        if (requestCode == USB_IDENTITY_REQUEST) {
            val result = pendingUsbIdentity ?: return
            pendingUsbIdentity = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            receiptWorker.execute {
                try {
                    val text = usbArchive.readText(uri, 4096)
                    runOnUiThread { result.success(text) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("USB_IDENTITY", "Could not read the desktop identity", null) }
                }
            }
            return
        }
        if (requestCode == USB_LEDGER_RETURN_REQUEST) {
            val (origin, result) = pendingLedgerReturn ?: return
            pendingLedgerReturn = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            receiptWorker.execute {
                try {
                    val columns = arrayOf(OpenableColumns.DISPLAY_NAME)
                    checkNotNull(contentResolver.query(uri, columns, null, null, null)).use { row ->
                        check(row.moveToFirst() && row.getString(0) == LedgerArchiveReturn.FILENAME)
                    }
                    val text = usbArchive.readText(uri, LedgerArchiveReturn.MAX_ENVELOPE)
                    val verified = ledgerArchive.verifyReturn(origin, text) { usbSigner(origin, it) }
                    runOnUiThread { result.success(verified) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("USB_LEDGER_RETURN", "Could not verify the ledger confirmation", null) }
                }
            }
            return
        }
        if (requestCode == USB_RETURN_REQUEST) {
            val (origin, result) = pendingUsbReturn ?: return
            pendingUsbReturn = null
            val tree = data?.data
            if (resultCode != Activity.RESULT_OK || tree == null) {
                result.success(null)
                return
            }
            receiptWorker.execute {
                try {
                    val returned = usbArchive.readReturn(tree, origin)
                    runOnUiThread { result.success(returned) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("USB_RETURN", "Could not read a complete return folder", null) }
                }
            }
            return
        }
        if (requestCode == USB_ARCHIVE_REQUEST) {
            val (origin, ledger, result) = pendingUsbArchive ?: return
            pendingUsbArchive = null
            val tree = data?.data
            if (resultCode != Activity.RESULT_OK || tree == null) {
                result.success(null)
                return
            }
            receiptWorker.execute {
                try {
                    val name = if (ledger) {
                        activeUsbSigner(origin)?.let { ledgerArchive.bindSigner(origin, it) }
                        usbArchive.exportLedger(tree, checkNotNull(ledgerArchive.load(origin)))
                    } else {
                        usbArchive.export(tree, origin)
                    }
                    runOnUiThread { result.success(name) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("USB_ARCHIVE", "Could not prepare the USB folder", null) }
                }
            }
            return
        }
        if (requestCode == GALLERY_REQUEST) {
            val kind = galleryCaptureKind
            val session = gallerySession
            galleryCaptureKind = null
            gallerySession = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && kind != null && uri != null) {
                expireCaptureSession()
                if (session == null || session == captureSession) {
                    importReceipt(uri, kind, session)
                } else {
                    notifyReview("The screenshot session ended. Start a session to add the screenshot.")
                }
            }
            return
        }
        if (requestCode != CAMERA_REQUEST) return
        takingPhoto = false
        if (resultCode == Activity.RESULT_OK && data != null) {
            captureSession = data.getStringExtra(ReceiptCameraActivity.SESSION)
            captureDeadline = data.getLongExtra(ReceiptCameraActivity.DEADLINE, 0L)
            if (data.getBooleanExtra(ReceiptCameraActivity.STOPPED, false)) stopCaptureSession(showOff = true)
        }
        expireCaptureSession()
        val message = data?.getStringExtra(ReceiptCameraActivity.MESSAGE)
        if (message == null) reviewChannel?.invokeMethod("inboxChanged", null) else notifyReview(message)
    }

    @Suppress("DEPRECATION")
    private fun chooseReceiptImage(kind: String, session: String? = null) {
        require(kind == "camera_photo" || kind == "screenshot")
        check(galleryCaptureKind == null && !takingPhoto)
        galleryCaptureKind = kind
        gallerySession = session
        try {
            if (session == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                try {
                    startActivityForResult(Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*"), GALLERY_REQUEST)
                    return
                } catch (_: ActivityNotFoundException) {
                    // Use the system document picker on devices without the photo picker.
                }
            }
            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png"))
                if (session != null) putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivityForResult(picker, GALLERY_REQUEST)
        } catch (error: Exception) {
            galleryCaptureKind = null
            gallerySession = null
            throw error
        }
    }

    private fun retryCameraPhoto() {
        if (takingPhoto || importingPhoto || !cameraFiles.hasPendingPhoto) return
        importingPhoto = true
        val session = cameraFiles.pendingSession
        receiptWorker.execute {
            var saved = false
            val message = try {
                saved = cameraFiles.save(receipts)
                if (saved) "Photo added to Talker review" else "This photo is already in review"
            } catch (_: Exception) {
                "Could not add the photo. Its local copy is available for retry."
            }
            runOnUiThread {
                importingPhoto = false
                expireCaptureSession()
                if (saved && session != null && session == captureSession) {
                    captureDeadline = SystemClock.elapsedRealtime() + ReceiptCameraActivity.IDLE_MS
                }
                notifyReview(message)
            }
        }
    }

    private fun expireCaptureSession() {
        val now = SystemClock.elapsedRealtime()
        if (captureDeadline != 0L && (captureDeadline <= now || captureDeadline > now + ReceiptCameraActivity.IDLE_MS)) {
            stopCaptureSession(showOff = true)
        }
    }

    private fun stopCaptureSession(showOff: Boolean) {
        captureSession = null
        captureDeadline = 0L
        captureOffUntil = if (showOff) SystemClock.elapsedRealtime() + CAPTURE_OFF_MS else 0L
    }

    private fun activeCaptureStatus(): Map<String, Any?>? {
        expireCaptureSession()
        val now = SystemClock.elapsedRealtime()
        if (captureSession != null) {
            return mapOf(
                "active" to true,
                "screenshot" to screenshotSession,
                "remainingMs" to captureDeadline.takeIf { it > now }?.minus(now),
            )
        }
        return if (captureOffUntil in (now + 1)..(now + CAPTURE_OFF_MS)) {
            mapOf("active" to false, "screenshot" to screenshotSession, "remainingMs" to captureOffUntil - now)
        } else null
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receiveImage(intent)
    }

    @Suppress("DEPRECATION")
    private fun receiveImage(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND) return
        val uri = intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri
        if (uri == null) {
            Toast.makeText(this, "Choose a PNG or JPEG to share with Talker", Toast.LENGTH_SHORT).show()
            return
        }
        importReceipt(uri, "manual_share")
    }

    private fun importReceipt(uri: Uri, captureKind: String, session: String? = null) {
        receiptWorker.execute {
            var saved = false
            val message = try {
                saved = receipts.receive(uri, captureKind, session)
                if (saved) "Image added to Talker review"
                else "This image is already in Talker review"
            } catch (_: ReceiptInbox.ImageTooLarge) {
                "Share an image under 15 MB"
            } catch (_: ReceiptInbox.InvalidImage) {
                "Share a valid PNG or JPEG"
            } catch (_: Exception) {
                "Could not open the shared image"
            }
            runOnUiThread {
                expireCaptureSession()
                if (saved && session != null && session == captureSession) {
                    captureDeadline = SystemClock.elapsedRealtime() + ReceiptCameraActivity.IDLE_MS
                }
                notifyReview(message)
            }
        }
    }

    private fun notifyReview(message: String) = runOnUiThread {
        if (isDestroyed) return@runOnUiThread
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        reviewChannel?.invokeMethod("inboxChanged", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        reviewChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, REVIEW_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "openedFromShare" -> {
                        result.success(intent.action == Intent.ACTION_SEND || reviewFromWidget)
                        reviewFromWidget = false
                    }
                    "captureSessionStatus" -> result.success(activeCaptureStatus())
                    "startScreenshotSession", "addSessionScreenshot" -> {
                        try {
                            expireCaptureSession()
                            if (call.method == "startScreenshotSession") {
                                check(!takingPhoto && galleryCaptureKind == null)
                                captureSession = receipts.startCaptureSession("screenshot")
                                screenshotSession = true
                                captureDeadline = 0L
                                captureOffUntil = 0L
                            } else {
                                check(screenshotSession)
                                chooseReceiptImage("screenshot", checkNotNull(captureSession))
                            }
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("SCREENSHOT_SESSION", "Could not open the screenshot session", null)
                        }
                    }
                    "stopCaptureSession" -> {
                        stopCaptureSession(showOff = call.argument<Boolean>("showOff") == true)
                        result.success(null)
                    }
                    "pendingPhoto" -> result.success(
                        !takingPhoto && cameraFiles.hasPendingPhoto,
                    )
                    "takePhoto" -> {
                        try {
                            takePhoto()
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("CAMERA", "Could not open the camera", null)
                        }
                    }
                    "pickReceiptImage" -> {
                        try {
                            chooseReceiptImage(checkNotNull(call.argument<String>("captureKind")))
                            result.success(null)
                        } catch (_: Exception) {
                            result.error("GALLERY", "Could not open the image picker", null)
                        }
                    }
                    "retryPhoto" -> {
                        if (!takingPhoto) retryCameraPhoto()
                        result.success(null)
                    }
                    "readReceiptText" -> {
                        val id = call.argument<String>("id")
                        if (id == null) {
                            result.error("RECEIPT_TEXT", "Receipt is unavailable", null)
                        } else {
                            readReceiptText(id, call.argument<String>("language") ?: "mixed", result)
                        }
                    }

                    "readValuPlanDraft", "saveValuPlanDraft" -> receiptWorker.execute {
                        try {
                            val id = checkNotNull(call.argument<String>("id"))
                            val value = if (call.method == "readValuPlanDraft") {
                                receipts.readValuPlanDraft(id)
                            } else {
                                receipts.saveValuPlanDraft(id, checkNotNull(call.argument<String>("draft")))
                                null
                            }
                            runOnUiThread { result.success(value) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("RECEIPTS", "Could not access the private schedule draft", null) }
                        }
                    }

                    "readAnalysisRetry", "writeAnalysisRetry" -> receiptWorker.execute {
                        try {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val session = checkNotNull(call.argument<String>("session"))
                            val value = if (call.method == "readAnalysisRetry") {
                                analysisRetries.read(origin, session)
                            } else {
                                analysisRetries.write(
                                    origin, session, checkNotNull(call.argument<String>("payload")),
                                    call.argument<Boolean>("clear") == true,
                                )
                                null
                            }
                            runOnUiThread { result.success(value) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("RECEIPTS", "Could not access receipt analysis retry", null) }
                        }
                    }
                    "approveEvidence", "approvalState", "approvalDetails", "dueApprovals", "updateApproval" -> receiptWorker.execute {
                        try {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val id = call.argument<String>("id")
                            val value = when (call.method) {
                                "approveEvidence" -> receipts.approve(
                                    checkNotNull(id),
                                    origin,
                                    call.argument<String>("merchant"),
                                    call.argument<String>("date"),
                                    call.argument<String>("currency"),
                                    call.argument<Number>("amount")?.toLong(),
                                    call.argument<String>("transactionId"),
                                )
                                "approvalState" -> receipts.approvalState(checkNotNull(id), origin)
                                "approvalDetails" -> receipts.approvalDetails(checkNotNull(id), origin)
                                "dueApprovals" -> receipts.dueApprovals(origin)
                                else -> receipts.updateApproval(
                                    checkNotNull(id), origin,
                                    call.argument<Boolean>("candidateSent") == true,
                                    checkNotNull(call.argument<String>("state")),
                                    call.argument<Boolean>("postpone") == true,
                                )
                            }
                            runOnUiThread { result.success(if (value is Unit) null else value) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("RECEIPTS", "Could not access receipt approval", null) }
                        }
                    }
                    "list" -> receiptWorker.execute {
                        try {
                            val pending = receipts.list()
                            runOnUiThread { result.success(pending) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("RECEIPTS", "Could not read the inbox", null) }
                        }
                    }
                    "editReceiptSessionPhoto" -> {
                        if (takingPhoto || importingPhoto) {
                            result.error("RECEIPTS", "Wait for the current photo to finish saving", null)
                        } else receiptWorker.execute {
                            try {
                                val session = receipts.editSessionPhoto(
                                    checkNotNull(call.argument<String>("id")),
                                    checkNotNull(call.argument<String>("action")),
                                )
                                runOnUiThread {
                                    if (captureSession == session) stopCaptureSession(showOff = true)
                                    result.success(null)
                                }
                            } catch (_: Exception) {
                                runOnUiThread { result.error("RECEIPTS", "Could not save the session edit", null) }
                            }
                        }
                    }
                    "chooseUsbDesktopIdentity" -> {
                        try {
                            check(pendingUsbIdentity == null)
                            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/json"
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivityForResult(picker, USB_IDENTITY_REQUEST)
                            pendingUsbIdentity = result
                        } catch (_: Exception) {
                            result.error("USB_IDENTITY", "Could not choose the desktop identity", null)
                        }
                    }
                    "usbDesktopFingerprint" -> result.success(
                        backupPreferences.getString("usb-active-key|${call.argument<String>("origin")}", null),
                    )
                    "validateUsbDesktopIdentity", "confirmUsbDesktopIdentity" -> receiptWorker.execute {
                        try {
                            val key = checkNotNull(call.argument<ByteArray>("publicKey"))
                            val id = checkNotNull(call.argument<String>("keyId"))
                            val valid = UsbArchiveSignature.isIdentity(key, id)
                            val accepted = if (!valid || call.method == "validateUsbDesktopIdentity") valid else {
                                val origin = checkNotNull(call.argument<String>("origin"))
                                val edit = backupPreferences.edit()
                                    .putString("usb-key|$origin|$id", android.util.Base64.encodeToString(key, android.util.Base64.NO_WRAP))
                                    .putString("usb-active-key|$origin", id)
                                if (backupPreferences.contains("usb-batch|$origin") &&
                                    !backupPreferences.contains("usb-batch-key|$origin")
                                ) edit.putString("usb-batch-key|$origin", id)
                                edit.commit().also { saved ->
                                    if (saved) ledgerArchive.bindSigner(origin, id)
                                }
                            }
                            runOnUiThread { result.success(accepted) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("USB_IDENTITY", "Could not verify the desktop identity", null) }
                        }
                    }
                    "verifyUsbArchiveSignature" -> {
                        val key = call.argument<ByteArray>("publicKey")
                        val fingerprint = call.argument<String>("keyId")
                        val payload = call.argument<ByteArray>("payload")
                        val signature = call.argument<ByteArray>("signature")
                        result.success(key != null && fingerprint != null && payload != null &&
                            signature != null && UsbArchiveSignature.verify(key, fingerprint, payload, signature))
                    }
                    "loadUsbSavedReturn", "saveUsbVerifiedReturn" -> receiptWorker.execute {
                        try {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val value = if (call.method == "loadUsbSavedReturn") usbArchive.savedReturn(origin) else {
                                usbArchive.saveVerifiedReturn(
                                    origin,
                                    checkNotNull(call.argument<String>("batchId")),
                                    checkNotNull(call.argument<String>("keyId")),
                                    checkNotNull(call.argument<Map<String, String>>("files")),
                                )
                                true
                            }
                            runOnUiThread { result.success(value) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("USB_RETURN", "Could not access saved verification", null) }
                        }
                    }
                    "chooseUsbReturn" -> {
                        try {
                            check(pendingUsbReturn == null)
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivityForResult(picker, USB_RETURN_REQUEST)
                            pendingUsbReturn = origin to result
                        } catch (_: Exception) {
                            result.error("USB_RETURN", "Could not open the folder picker", null)
                        }
                    }
                    "chooseUsbLedgerReturn" -> {
                        try {
                            check(pendingLedgerReturn == null)
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                type = "*/*"
                                addCategory(Intent.CATEGORY_OPENABLE)
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivityForResult(picker, USB_LEDGER_RETURN_REQUEST)
                            pendingLedgerReturn = origin to result
                        } catch (_: Exception) {
                            result.error("USB_LEDGER_RETURN", "Could not open the confirmation picker", null)
                        }
                    }
                    "prepareUsbArchive", "copyStagedLedgerArchive" -> {
                        try {
                            check(pendingUsbArchive == null)
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                            }
                            startActivityForResult(picker, USB_ARCHIVE_REQUEST)
                            pendingUsbArchive = Triple(origin, call.method == "copyStagedLedgerArchive", result)
                        } catch (_: Exception) {
                            result.error("USB_ARCHIVE", "Could not open the folder picker", null)
                        }
                    }
                    "approvedArchiveCandidates" -> receiptWorker.execute {
                        try {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val candidates = receipts.approvedArchiveCandidates(origin)
                            runOnUiThread { result.success(candidates) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("ARCHIVE_CANDIDATES", "Could not read eligible receipts", null) }
                        }
                    }
                    "stagedLedgerArchive", "freezeLedgerArchive", "verifiedLedgerReturn" -> {
                        // Freeze on the category queue's worker so a correction cannot be staged mid-freeze.
                        val executor = if (call.method == "freezeLedgerArchive") worker else receiptWorker
                        executor.execute {
                            try {
                                val origin = checkNotNull(call.argument<String>("origin"))
                                val value = when (call.method) {
                                    "stagedLedgerArchive" -> ledgerArchive.load(origin)?.count
                                    "verifiedLedgerReturn" -> ledgerArchive.verifiedReturn(origin) { usbSigner(origin, it) }
                                    else -> ledgerArchive.freeze(
                                        origin,
                                        checkNotNull(call.argument<String>("records")),
                                        activeUsbSigner(origin),
                                    ) { transaction ->
                                        categoryPreferences.contains(categoryCorrectionKey(origin, transaction))
                                    }
                                }
                                runOnUiThread { result.success(value) }
                            } catch (_: Exception) {
                                runOnUiThread { result.error("LEDGER_ARCHIVE", "Could not prepare the ledger archive", null) }
                            }
                        }
                    }
                    "archivePreferences" -> result.success(mapOf(
                        "mobileData" to backupPreferences.getBoolean("mobileData", false),
                        "startMinute" to backupPreferences.getInt("archiveStartMinute", -1),
                        "endMinute" to backupPreferences.getInt("archiveEndMinute", -1),
                    ))
                    "saveArchiveWindow" -> {
                        val start = call.argument<Int>("startMinute")
                        val end = call.argument<Int>("endMinute")
                        if (start == null || end == null || start !in 0..1439 || end !in 0..1439 || start == end) {
                            result.error("ARCHIVE_WINDOW", "Choose two different times", null)
                        } else {
                            result.success(backupPreferences.edit()
                                .putInt("archiveStartMinute", start)
                                .putInt("archiveEndMinute", end)
                                .commit())
                        }
                    }
                    "backupSettings" -> result.success(backupPreferences.getBoolean("mobileData", false))
                    "backupAllowData" -> result.success(
                        backupPreferences.edit().putBoolean("mobileData", call.argument<Boolean>("allow") == true).commit(),
                    )
                    "backupNetworkAllowed" -> {
                        val network = backupNetwork()
                        result.success(network == "wifi" ||
                            (network == "mobileData" && backupPreferences.getBoolean("mobileData", false)))
                    }
                    "backupStatus", "backupPrepare", "backupVerified" -> receiptWorker.execute {
                        try {
                            val id = checkNotNull(call.argument<String>("id"))
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val prefix = "$id|$origin"
                            val transferKey = "$prefix|transfer"
                            val verifiedKey = "$prefix|verified"
                            val value: Any? = when (call.method) {
                                "backupStatus" -> mapOf(
                                    "verified" to backupPreferences.getString(verifiedKey, null),
                                    "pending" to backupPreferences.contains(transferKey),
                                )
                                "backupPrepare" -> {
                                    val source = checkNotNull(receipts.backupSource(id))
                                    val transferId = backupPreferences.getString(transferKey, null)
                                        ?: UUID.randomUUID().toString().also {
                                            check(backupPreferences.edit().putString(transferKey, it).commit())
                                        }
                                    source + ("transferId" to transferId)
                                }
                                else -> {
                                    check(backupPreferences.contains(transferKey))
                                    val verified = checkNotNull(call.argument<String>("verified"))
                                    check(backupPreferences.edit().putString(verifiedKey, verified).commit())
                                    null
                                }
                            }
                            runOnUiThread { result.success(value) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("BACKUP", "Could not access the local backup record", null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.talkerapp.talker/export")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "prepare" -> result.success(ledgerDocuments.prepare())
                        "save" -> ledgerDocuments.chooseDestination(
                            checkNotNull(call.argument<String>("path")),
                            checkNotNull(call.argument<String>("name")),
                            result,
                        )
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("EXPORT", "Could not open the export destination", null)
                }
            }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.talkerapp.talker/outbox",
        ).setMethodCallHandler { call, result ->
            worker.execute {
                try {
                    val value: Any? = when (call.method) {
                        "enqueue" -> database.enqueue(
                            checkNotNull(call.argument<String>("merchant")),
                            checkNotNull(call.argument<Number>("amount")).toInt(),
                            checkNotNull(call.argument<String>("category")),
                            call.argument<String>("node"),
                            call.argument<String>("destination"),
                        )
                        "status" -> database.status()


                        "desktopOrigin" -> desktopPreferences.getString("origin", null)
                        "saveDesktopOrigin" -> {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            check(desktopPreferences.edit().putString("origin", origin).commit())
                        }
                        "ledgerArchiveExecutionState", "ledgerArchiveAutomatic", "setLedgerArchiveAutomatic",
                        "pendingLedgerWirelessUpload", "saveLedgerWirelessReceipt" -> {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            if (desktopPreferences.getString("origin", null) != origin) {
                                null
                            } else {
                                val key = "ledger-automatic|$origin"
                                val prefs = backupPreferences.all
                                val automatic = prefs[key] == true
                                when (call.method) {
                                    "ledgerArchiveAutomatic" -> automatic
                                    "ledgerArchiveExecutionState" -> mapOf(
                                        "automatic" to automatic,
                                        "startMinute" to prefs["archiveStartMinute"],
                                        "endMinute" to prefs["archiveEndMinute"],
                                        "mobileData" to (prefs["mobileData"] == true),
                                        "network" to backupNetwork(),
                                        "statement" to if (automatic) cashFlow.statement(origin) else null,
                                        "pendingCorrections" to if (automatic) pendingCategoryCorrections(origin) else null,
                                    )
                                    "setLedgerArchiveAutomatic" -> backupPreferences.edit()
                                        .putBoolean(key, checkNotNull(call.argument<Boolean>("enabled"))).commit()
                                    "pendingLedgerWirelessUpload" -> ledgerArchive.pendingWirelessUpload(origin)
                                    else -> {
                                        if (!automatic) false else {
                                            ledgerArchive.saveWirelessReceipt(
                                                origin,
                                                checkNotNull(call.argument<String>("manifest")),
                                                checkNotNull(call.argument<String>("verifiedAt")),
                                            )
                                            true
                                        }
                                    }
                                }
                            }
                        }
                        "expenseCategoryTree" -> {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val key = "expense-category-tree|$origin"
                            val value = call.argument<String>("value")
                            if (value == null) desktopPreferences.getString(key, null)
                            else {
                                require(value.length <= 240_000)
                                check(desktopPreferences.edit().putString(key, value).commit())
                            }
                        }
                        "bankId" -> UUID.randomUUID().toString()
                        "bankList" -> {
                            val prefix = checkNotNull(call.argument<String>("origin")) + "|"
                            bankPreferences.all.filterKeys { it.startsWith(prefix) }.values.filterIsInstance<String>()
                        }
                        "bankSave" -> {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val id = checkNotNull(call.argument<String>("id"))
                            val row = checkNotNull(call.argument<String>("row"))
                            require(row.length <= 8192)
                            check(bankPreferences.edit().putString("$origin|$id", row).commit())
                        }
                        "pendingCategoryCorrections" -> pendingCategoryCorrections(checkNotNull(call.argument<String>("origin")))
                        "categoryPending", "categoryStage", "categoryClear" -> {
                            val origin = checkNotNull(call.argument<String>("origin"))
                            val transaction = checkNotNull(call.argument<String>("transactionId"))
                            val key = when {
                                call.argument<Boolean>("receiptMatch") == true -> "receipt-match|$origin|$transaction"
                                call.argument<Boolean>("cardPosting") == true -> "card-posting|$origin|$transaction"
                                call.argument<Boolean>("receiptSplit") == true -> "receipt-split|$origin|$transaction"
                                else -> categoryCorrectionKey(origin, transaction)
                            }
                            val saved = categoryPreferences.getString(key, null)
                            when (call.method) {
                                "categoryPending" -> saved
                                "categoryStage" -> {
                                    val payload = checkNotNull(call.argument<String>("payload"))
                                    val entry = saved ?: org.json.JSONObject()
                                        .put("id", UUID.randomUUID().toString())
                                        .put("payload", payload)
                                        .put("version", call.argument<Int>("version") ?: 1)
                                        .toString().also {
                                            check(categoryPreferences.edit().putString(key, it).commit())
                                        }
                                    entry
                                }
                                else -> {
                                    val expected = checkNotNull(call.argument<String>("decisionId"))
                                    if (saved != null && org.json.JSONObject(saved).getString("id") == expected) {
                                        check(categoryPreferences.edit().remove(key).commit())
                                    }
                                    null
                                }
                            }
                        }
                        "incomeSources" -> cashFlow.incomeSources(checkNotNull(call.argument<String>("endpoint")))
                        "applyIncomeSources" -> cashFlow.applyIncomeSources(
                            checkNotNull(call.argument<String>("endpoint")),
                            checkNotNull(call.argument<String>("payload")),
                        )
                        "stageIncome" -> cashFlow.stageIncome(
                            checkNotNull(call.argument<String>("endpoint")),
                            checkNotNull(call.argument<String>("payload")),
                            call.argument<String>("newSource"),
                        )
                        "pendingIncome" -> cashFlow.pendingIncome(checkNotNull(call.argument<String>("endpoint")))
                        "markIncome" -> cashFlow.markIncome(
                            checkNotNull(call.argument<String>("endpoint")),
                            checkNotNull(call.argument<String>("eventId")),
                            checkNotNull(call.argument<String>("status")),
                        )
                        "cashFlowCheckpoint" -> cashFlow.checkpoint(
                            checkNotNull(call.argument<String>("endpoint")),
                        )
                        "cashFlowStatement" -> cashFlow.statement(
                            checkNotNull(call.argument<String>("endpoint")),
                        )
                        "applyCashFlowPage" -> cashFlow.applyPage(
                            checkNotNull(call.argument<String>("endpoint")),
                            call.argument<String>("cursor"),
                            checkNotNull(call.argument<String>("records")),
                            checkNotNull(call.argument<Boolean>("replace")),
                            checkNotNull(call.argument<Boolean>("complete")),
                        )
                        "safetyNet" -> safetyNet.overview()
                        "addAsset" -> safetyNet.addAsset(
                            checkNotNull(call.argument<String>("label")),
                            checkNotNull(call.argument<String>("assetType")),
                            call.argument<String>("availability"),
                        )
                        "assetValuations" -> safetyNet.valuations(
                            checkNotNull(call.argument<String>("assetId")),
                        )
                        "addAssetValuation" -> safetyNet.addValuation(
                            checkNotNull(call.argument<String>("assetId")),
                            checkNotNull(call.argument<String>("date")),
                            checkNotNull(call.argument<Number>("amount")).toLong(),
                            checkNotNull(call.argument<String>("currency")),
                        )
                        "due" -> database.due(
                            call.argument<Boolean>("includeCategorized") ?: true,
                            call.argument<String>("origin"),
                            call.argument<Boolean>("includeCustom") ?: false,
                        )
                        "ledger" -> database.ledger(call.argument<String>("endpoint"))
                        "ledgerCursor" -> database.ledgerCursor(
                            checkNotNull(call.argument<String>("endpoint")),
                            call.argument<Int>("version") ?: 1,
                        )
                        "applyLedgerPage" -> database.applyLedgerPage(
                            checkNotNull(call.argument<String>("endpoint")),
                            call.argument<String>("cursor"),
                            checkNotNull(call.argument<String>("records")),
                            call.argument<Boolean>("replace") ?: false,
                            call.argument<Int>("version") ?: 1,
                        )
                        "acknowledge" -> database.acknowledge(
                            checkNotNull(call.argument<String>("id")),
                            checkNotNull(call.argument<String>("transactionId")),
                        )
                        "fail" -> database.fail(
                            checkNotNull(call.argument<String>("id")),
                            checkNotNull(call.argument<Number>("retryAt")).toLong(),
                            checkNotNull(call.argument<String>("error")),
                            checkNotNull(call.argument<Boolean>("blocked")),
                        )
                        else -> {
                            runOnUiThread { result.notImplemented() }
                            return@execute
                        }
                    }
                    runOnUiThread { result.success(if (value is Unit) null else value) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("OUTBOX", "Local queue operation failed", null) }
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.talkerapp.talker/export")
            .setMethodCallHandler(null)
        reviewChannel?.setMethodCallHandler(null)
        reviewChannel = null
        receiptWorker.execute { receipts.close() }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.talkerapp.talker/outbox",
        ).setMethodCallHandler(null)
        worker.execute {
            database.close()
            cashFlow.close()
            safetyNet.close()
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun readReceiptText(id: String, language: String, result: MethodChannel.Result) {
        receiptWorker.execute {
            val image = runCatching { receipts.imageFor(id) }.getOrNull()
            if (image == null) {
                runOnUiThread { result.error("RECEIPT_TEXT", "Receipt is unavailable", null) }
                return@execute
            }
            ocrWorker.execute {
                try {
                    val text = receiptReader.read(image, language)
                    runOnUiThread { result.success(text) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("RECEIPT_TEXT", "Could not read receipt text", null) }
                } catch (_: LinkageError) {
                    runOnUiThread { result.error("RECEIPT_TEXT", "Receipt reader unavailable", null) }
                }
            }
        }
    }

    private fun activeUsbSigner(origin: String): String? =
        backupPreferences.getString("usb-active-key|$origin", null)

    private fun usbSigner(origin: String, id: String): String? =
        backupPreferences.getString("usb-key|$origin|$id", null)

    companion object {
        private const val REVIEW_CHANNEL = "com.talkerapp.talker/receipts"
        private const val CAMERA_ACTIVE = "talker.camera.active"
        private const val CAMERA_REQUEST = 418
        private const val CAPTURE_SESSION = "receipt-capture-session"
        private const val SCREENSHOT_SESSION = "receipt-screenshot-session"
        private const val CAPTURE_DEADLINE = "receipt-capture-deadline"
        private const val CAPTURE_OFF_UNTIL = "receipt-capture-off-until"
        private const val CAPTURE_OFF_MS = 60_000L
        private const val GALLERY_REQUEST = 420
        private const val USB_ARCHIVE_REQUEST = 421
        private const val USB_IDENTITY_REQUEST = 422
        private const val USB_RETURN_REQUEST = 423
        private const val USB_LEDGER_RETURN_REQUEST = 424
        private const val GALLERY_KIND = "talker.gallery.kind"
        private const val GALLERY_SESSION = "talker.gallery.session"
        private val worker = Executors.newSingleThreadExecutor()
        private val receiptWorker = Executors.newSingleThreadExecutor()
        private val ocrWorker = Executors.newSingleThreadExecutor()
    }
}
