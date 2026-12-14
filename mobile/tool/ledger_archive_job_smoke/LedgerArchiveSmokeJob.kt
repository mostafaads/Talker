package com.talkerapp.talker

import android.app.Activity
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

private const val TAG = "TalkerLedgerJobSmoke"
private const val JOB_ID = 165
private const val PACKAGE = "com.talkerapp.talker.ledgerjobsmoke"
private const val ORIGIN = "http://127.0.0.1:18774"
private const val TOKEN = "synthetic-ledger-job-token-aaaaaaaaaa"
private const val OS_TEST_DELAY_MS = 12_000L
private const val OS_TEST_DEADLINE_MS = 24_000L
private val fixtureWorker = Executors.newSingleThreadExecutor()

/** Staged only into the separately named emulator APK. */
class LedgerArchiveSmokeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        check(packageName == PACKAGE)
        val scenario = checkNotNull(intent.getStringExtra("scenario"))
        val network = intent.getStringExtra("network") ?: "wifi"
        val now = intent.getStringExtra("now") ?: "2026-12-14T07:30:00Z"
        val selected = if (intent.getBooleanExtra("otherDesktop", false)) "https://other.example.test" else ORIGIN
        val enabled = intent.getBooleanExtra("enabled", false)
        val noToken = intent.getBooleanExtra("noToken", false)
        val osDispatch = intent.getBooleanExtra("osDispatch", false)
        val cancelPending = intent.getBooleanExtra("cancelPending", false)
        fixtureWorker.execute {
            try {
                val context = applicationContext
                check(context.getSharedPreferences("desktop-connection", MODE_PRIVATE).edit()
                    .putString("origin", selected).commit())
                check(context.getSharedPreferences("receipt-backup", MODE_PRIVATE).edit()
                    .putBoolean("ledger-automatic|$ORIGIN", enabled)
                    .putInt("archiveStartMinute", 540).putInt("archiveEndMinute", 600).commit())
                val scheduler = getSystemService(JobScheduler::class.java)
                if (cancelPending) {
                    val pending = checkNotNull(scheduler.getPendingJob(JOB_ID))
                    scheduler.cancel(JOB_ID)
                    check(scheduler.getPendingJob(JOB_ID) == null)
                    Log.i(TAG, "CANCELED ${pending.extras.getString("scenario")} at=${SystemClock.elapsedRealtime()}")
                } else if (!intent.getBooleanExtra("policyOnly", false)) {
                    seed(context)
                    val extras = PersistableBundle().apply {
                        putString("scenario", scenario)
                        putString("network", network)
                        putString("now", now)
                        putBoolean("noToken", noToken)
                    }
                    val builder = JobInfo.Builder(JOB_ID, ComponentName(context, LedgerArchiveSmokeJob::class.java))
                        .setMinimumLatency(if (osDispatch) OS_TEST_DELAY_MS else 60_000)
                        .setExtras(extras)
                    if (osDispatch) builder.setOverrideDeadline(OS_TEST_DEADLINE_MS)
                    val scheduledAt = SystemClock.elapsedRealtime()
                    check(scheduler.schedule(builder.build()) == JobScheduler.RESULT_SUCCESS)
                    check(scheduler.getPendingJob(JOB_ID) != null)
                    if (osDispatch) {
                        Log.i(TAG, "QUEUED $scenario earliest=${scheduledAt + OS_TEST_DELAY_MS} " +
                            "deadline=${scheduledAt + OS_TEST_DEADLINE_MS}")
                    }
                }
                Log.i(TAG, "READY $scenario")
            } catch (error: Exception) {
                Log.e(TAG, "FAILED $scenario", error)
            } finally {
                runOnUiThread { finish() }
            }
        }
    }

    private fun seed(context: Context) {
        val archive = LedgerArchiveStaging(File(context.noBackupFilesDir, "ledger-archives"))
        if (archive.load(ORIGIN) != null) return
        val canonical = JSONObject()
            .put("transaction_id", "6baf8223-2476-4533-8476-8351500451bf")
            .put("event_id", "349ba190-8a84-4cb0-bd72-97d4970c2d5e")
            .put("kind", "expense").put("currency", "EGP").put("amount_minor", 2375)
            .put("cairo_date", "2026-07-24").put("evidence_ids", JSONArray())
        val row = JSONObject(canonical.toString()).put("label", "Synthetic expense")
            .put("status", "confirmed").put("time_zone", "Africa/Cairo")
            .put("occurred_at", "2026-07-24T10:00:00Z").put("category_id", "groceries")
        CashFlowCache(context).use {
            it.applyPage(ORIGIN, "synthetic", JSONArray().put(row).toString(), true, true)
        }
        archive.freeze(ORIGIN, JSONArray().put(canonical).toString(), null) { false }
    }
}

class LedgerArchiveSmokeJob : JobService() {
    private var engine: FlutterEngine? = null
    private val main = Handler(Looper.getMainLooper())

    override fun onStartJob(params: JobParameters): Boolean {
        check(packageName == PACKAGE)
        val scenario = params.extras.getString("scenario")
        Log.i(TAG, "START $scenario at=${SystemClock.elapsedRealtime()}")
        val context = applicationContext
        val started = FlutterEngine(context)
        engine = started
        val cashFlow = CashFlowCache(context)
        cache = cashFlow
        val platform = LedgerArchivePlatform(
            getSharedPreferences("desktop-connection", MODE_PRIVATE),
            getSharedPreferences("receipt-backup", MODE_PRIVATE),
            LedgerArchiveStaging(File(noBackupFilesDir, "ledger-archives")),
            cashFlow::statement,
            { origin ->
                val prefix = "$origin|"
                getSharedPreferences("category-decisions", MODE_PRIVATE).all.keys
                    .filter { it.startsWith(prefix) }.map { it.removePrefix(prefix) }
            },
            { params.extras.getString("network") ?: "offline" },
        )
        MethodChannel(started.dartExecutor.binaryMessenger, "talker/test/ledger-archive-job")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "fixture" -> result.success(mapOf(
                        "now" to params.extras.getString("now"),
                        "token" to if (params.extras.getBoolean("noToken")) null else TOKEN,
                    ))
                    "finish" -> {
                        result.success(null)
                        Log.i(TAG, "RESULT $scenario ${call.arguments}")
                        main.post {
                            if (engine === started) {
                                jobFinished(params, false)
                                release()
                            }
                        }
                    }
                    else -> fixtureWorker.execute {
                        try {
                            val value = platform.handle(call)
                            main.post { if (engine === started) result.success(value) }
                        } catch (_: Exception) {
                            main.post { if (engine === started) result.error("LEDGER_STORAGE", "Synthetic storage unavailable", null) }
                        }
                    }
                }
            }
        started.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        release()
        return false
    }

    private var cache: CashFlowCache? = null

    private fun release() {
        engine?.destroy()
        engine = null
        val openCache = cache
        cache = null
        fixtureWorker.execute { openCache?.close() }
    }
}
