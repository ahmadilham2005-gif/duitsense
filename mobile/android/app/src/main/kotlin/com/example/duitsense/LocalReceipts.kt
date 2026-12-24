package com.example.duitsense

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

internal object ReceiptCipher {
    fun transform(seal: Boolean, key: ByteArray, input: ByteArray, aad: String): ByteArray {
        require(key.size == 32)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val secret = SecretKeySpec(key, "AES")
        if (seal) cipher.init(Cipher.ENCRYPT_MODE, secret)
        else {
            require(input.size >= 28)
            cipher.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, input, 0, 12))
        }
        cipher.updateAAD(aad.toByteArray())
        if (seal) {
            require(cipher.iv.size == 12)
            return cipher.iv + cipher.doFinal(input)
        }
        return cipher.doFinal(input, 12, input.size - 12)
    }
}

internal class LocalReceipts(private val activity: Activity, messenger: BinaryMessenger) {
    private val folder get() = File(activity.getDir("flutter", 0), "phone-receipts").apply {
        require(isDirectory || mkdir())
    }
    private var pending: MethodChannel.Result? = null
    private var output: ByteArray? = null
    private val picker = 41762

    init {
        MethodChannel(messenger, "duitsense/local-receipts",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "directory" -> result.success(folder.absolutePath)
                    "free" -> result.success(folder.usableSpace)
                    "seal", "open" -> result.success(ReceiptCipher.transform(call.method == "seal",
                        call.argument<ByteArray>("key")!!, call.argument<ByteArray>("data")!!,
                        call.argument<String>("aad")!!))
                    "derive" -> {
                        require(Build.VERSION.SDK_INT >= 26)
                        val pass = Base64.encodeToString(call.argument<String>("password")!!.toByteArray(), Base64.NO_WRAP)
                        val spec = PBEKeySpec(pass.toCharArray(), call.argument<ByteArray>("salt")!!, 600000, 256)
                        try {
                            result.success(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded)
                        } finally { spec.clearPassword() }
                    }
                    "export", "import" -> activity.runOnUiThread {
                        if (pending != null) {
                            result.error("busy", "Picker already open", null)
                        } else try {
                            pending = result
                            output = call.argument<ByteArray>("data")
                            val intent = Intent(if (output == null) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                            intent.type = if (output == null) "*/*" else "application/octet-stream"
                            if (output != null) intent.putExtra(Intent.EXTRA_TITLE, "DuitSense-receipts.dsrbackup")
                            activity.startActivityForResult(intent, picker)
                        } catch (_: Exception) {
                            pending = null
                            output = null
                            result.error("picker", "Could not open local storage", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("storage", "Local receipt operation failed", null)
            }
        }
    }

    fun handle(code: Int, status: Int, data: Intent?): Boolean {
        if (code != picker) return false
        val result = pending ?: return true
        val bytes = output
        pending = null
        output = null
        val uri = data?.data
        if (status != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        Thread {
            try {
                // Some third-party document providers ignore EXTRA_LOCAL_ONLY.
                require(uri.authority in setOf("com.android.externalstorage.documents",
                    "com.android.providers.downloads.documents"))
                val resolver = activity.contentResolver
                if (bytes != null) {
                    requireNotNull(resolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    result.success(true)
                } else {
                    val buffer = ByteArrayOutputStream()
                    requireNotNull(resolver.openInputStream(uri)).use { stream ->
                        val block = ByteArray(65536)
                        while (true) {
                            val n = stream.read(block)
                            if (n < 0) break
                            require(buffer.size() + n <= 16777264)
                            buffer.write(block, 0, n)
                        }
                    }
                    result.success(buffer.toByteArray())
                }
            } catch (_: Exception) {
                result.error("backup", "Local file could not be read or written", null)
            }
        }.start()
        return true
    }
}
