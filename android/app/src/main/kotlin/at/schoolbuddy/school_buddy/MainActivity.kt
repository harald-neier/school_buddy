package at.schoolbuddy.school_buddy

import android.app.Activity
import android.content.Intent
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private val requestCode = 4812

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "at.schoolbuddy/document_scanner")
            .setMethodCallHandler { call, result ->
                if (call.method != "scan") {
                    result.notImplemented()
                } else if (pending != null) {
                    result.error("BUSY", "Scanner ist bereits geöffnet", null)
                } else {
                    pending = result
                    try {
                    val options = GmsDocumentScannerOptions.Builder()
                        .setGalleryImportAllowed(true)
                        .setPageLimit(10)
                        .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_JPEG)
                        .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
                        .build()
                    GmsDocumentScanning.getClient(options).getStartScanIntent(this)
                        .addOnSuccessListener { sender ->
                            try {
                                startIntentSenderForResult(sender, requestCode, null, 0, 0, 0)
                            } catch (e: Exception) {
                                fail(e)
                            }
                        }
                        .addOnFailureListener { fail(it) }
                    } catch (e: Exception) {
                        fail(e)
                    } catch (e: LinkageError) {
                        fail(e)
                    }
                }
            }
    }

    private fun fail(e: Throwable) {
        val result = pending
        pending = null
        android.util.Log.e("SchoolBuddyScanner", "Scanner failed", e)
        result?.error("SCAN_FAILED", "Dokumentenscanner konnte nicht gestartet oder verarbeitet werden.", null)
    }

    @Deprecated("Activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != this.requestCode) return
        val result = pending ?: return
        if (resultCode != Activity.RESULT_OK) {
            pending = null
            result.success(null)
            return
        }
        Thread {
        try {
            val pages = GmsDocumentScanningResult.fromActivityResultIntent(data)?.pages
                ?: throw IllegalStateException("Keine Scan-Seiten erhalten")
            var batchBytes = 0L
            val images = pages.map { page ->
                contentResolver.openInputStream(page.imageUri)?.use { stream ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val count = stream.read(buffer)
                        if (count < 0) break
                        total += count
                        require(total <= 20 * 1024 * 1024) { "Scan-Seite zu groß (max. 20 MB)" }
                        batchBytes += count
                        require(batchBytes <= 50L * 1024 * 1024) { "Scan insgesamt zu groß" }
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                } ?: throw IllegalStateException("Scan-Seite nicht lesbar")
            }
            runOnUiThread {
                pending = null
                result.success(images)
            }
        } catch (e: Exception) {
            runOnUiThread { fail(e) }
        }
        }.start()
    }
}
