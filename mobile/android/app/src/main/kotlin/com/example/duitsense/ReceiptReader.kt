package com.example.duitsense

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.ParcelFileDescriptor
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal object ReceiptReader {
    fun register(messenger: BinaryMessenger, cache: File) {
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, "duitsense/receipts",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, queue
        ).setMethodCallHandler { call, result ->
            if (call.method != "pdf" && call.method != "image") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val bytes = call.arguments as ByteArray
                require(bytes.size in 1..2_000_000)
                val text = if (call.method == "pdf") pdf(bytes, cache) else image(bytes)
                // Blank inline logos should not suppress the email body.
                require(text.length <= 64000)
                result.success(text)
            } catch (_: Exception) {
                result.error("unreadable", "Unable to read receipt attachment", null)
            }
        }
    }

    private fun recognize(bitmap: Bitmap): String {
        try {
            val client = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            try {
                return Tasks.await(client.process(InputImage.fromBitmap(bitmap, 0))).text
            } finally {
                client.close()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun image(bytes: ByteArray): String {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        require(options.outWidth in 1..16384 && options.outHeight in 1..16384)
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 2048) {
            options.inSampleSize *= 2
        }
        return recognize(requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)))
    }

    private fun pdf(bytes: ByteArray, cache: File): String {
        val file = File.createTempFile("receipt", ".pdf", cache)
        try {
            file.writeBytes(bytes)
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                file.delete()
                PdfRenderer(fd).use { document ->
                    // Never treat a truncated multi-page receipt as complete.
                    require(document.pageCount in 1..5)
                    return (0 until document.pageCount).joinToString("\n") { index ->
                        document.openPage(index).use { page ->
                            val embedded = if (Build.VERSION.SDK_INT >= 35) {
                                page.textContents.joinToString("\n") { it.text }
                            } else ""
                            if (embedded.isNotBlank() && Regex("""(?i)\b(?:RM|MYR|USD|SGD|GBP|EUR)\s*\d""").containsMatchIn(embedded)) {
                                embedded
                            } else {
                                require(page.width > 0 && page.height > 0)
                                val scale = minOf(4.0, 2048.0 / maxOf(page.width, page.height))
                                val bitmap = Bitmap.createBitmap(
                                    (page.width * scale).toInt().coerceAtLeast(1),
                                    (page.height * scale).toInt().coerceAtLeast(1),
                                    Bitmap.Config.ARGB_8888
                                )
                                bitmap.eraseColor(Color.WHITE)
                                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                recognize(bitmap).ifBlank { embedded }
                            }
                        }
                    }
                }
            }
        } finally {
            file.delete()
        }
    }
}
