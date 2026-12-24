package com.example.duitsense

import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal object ReceiptReader {
    fun register(messenger: BinaryMessenger, cache: File) {
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, "duitsense/receipts",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, queue
        ).setMethodCallHandler { call, result ->
            if (call.method != "pdf") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val bytes = call.arguments as ByteArray
                require(bytes.size in 1..2_000_000)
                val text = if (Build.VERSION.SDK_INT >= 35) pdf(bytes, cache) else ""
                require(text.length <= 64000)
                result.success(text)
            } catch (_: Exception) {
                result.error("unreadable", "Unable to read receipt attachment", null)
            }
        }
    }

    @android.annotation.TargetApi(35)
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
                            page.textContents.joinToString("\n") { it.text }
                        }
                    }
                }
            }
        } finally {
            file.delete()
        }
    }
}
