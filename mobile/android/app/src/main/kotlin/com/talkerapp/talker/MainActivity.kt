package com.talkerapp.talker

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val database by lazy { OutboxDatabase(applicationContext) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.talkerapp.talker/outbox",
        ).setMethodCallHandler(null)
        worker.execute { database.close() }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    companion object {
        private val worker = Executors.newSingleThreadExecutor()
    }
}
