package com.talkerapp.talker

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Parcelable
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val database by lazy { OutboxDatabase(applicationContext) }
    private val receipts by lazy { ReceiptInbox(applicationContext) }
    private var reviewChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) receiveImage(intent)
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
        receiptWorker.execute {
            val message = try {
                if (receipts.receive(uri)) "Image added to Talker review"
                else "This image is already in Talker review"
            } catch (_: ReceiptInbox.ImageTooLarge) {
                "Share an image under 15 MB"
            } catch (_: ReceiptInbox.InvalidImage) {
                "Share a valid PNG or JPEG"
            } catch (_: Exception) {
                "Could not open the shared image"
            }
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
                reviewChannel?.invokeMethod("inboxChanged", null)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        reviewChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, REVIEW_CHANNEL,
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "openedFromShare" -> result.success(intent.action == Intent.ACTION_SEND)
                    "list" -> receiptWorker.execute {
                        try {
                            val pending = receipts.list()
                            runOnUiThread { result.success(pending) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("RECEIPTS", "Could not read the inbox", null) }
                        }
                    }
                    else -> result.notImplemented()
                }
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
                        )
                        "status" -> database.status()
                        "due" -> database.due(call.argument<Boolean>("includeCategorized") ?: true)
                        "ledger" -> database.ledger()
                        "ledgerCursor" -> database.ledgerCursor(
                            checkNotNull(call.argument<String>("endpoint")),
                        )
                        "applyLedgerPage" -> database.applyLedgerPage(
                            checkNotNull(call.argument<String>("endpoint")),
                            call.argument<String>("cursor"),
                            checkNotNull(call.argument<String>("records")),
                            call.argument<Boolean>("replace") ?: false,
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
        reviewChannel?.setMethodCallHandler(null)
        reviewChannel = null
        receiptWorker.execute { receipts.close() }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.talkerapp.talker/outbox",
        ).setMethodCallHandler(null)
        worker.execute { database.close() }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    companion object {
        private const val REVIEW_CHANNEL = "com.talkerapp.talker/receipts"
        private val worker = Executors.newSingleThreadExecutor()
        private val receiptWorker = Executors.newSingleThreadExecutor()
    }
}
