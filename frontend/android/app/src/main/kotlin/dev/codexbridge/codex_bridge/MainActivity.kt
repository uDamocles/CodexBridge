package dev.codexbridge.codex_bridge

import android.app.Activity
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterFragmentActivity() {
    private var pendingImageResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            IMAGE_CHANNEL,
        ).setMethodCallHandler(::handleImageMethod)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            LIFECYCLE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method != "finishAndRemoveTask") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            result.success(null)
            finishAndRemoveTask()
        }
    }

    private fun handleImageMethod(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pickImages") {
            result.notImplemented()
            return
        }
        if (pendingImageResult != null) {
            result.error("picker_busy", "Le sélecteur d’image est déjà ouvert.", null)
            return
        }
        pendingImageResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startActivityForResult(intent, IMAGE_REQUEST_CODE)
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != IMAGE_REQUEST_CODE) return
        val result = pendingImageResult ?: return
        pendingImageResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(null)
            return
        }
        val clip = data.clipData
        val uris = if (clip == null) listOfNotNull(data.data)
            else (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        Thread {
            try {
                if (uris.size > MAX_IMAGES) throw ImageTooLargeException()
                var remaining = MAX_IMAGE_BYTES
                val payload = uris.map { uri ->
                    val bytes = readImage(uri, remaining)
                    remaining -= bytes.size
                    mapOf(
                        "bytes" to bytes,
                        "name" to displayName(uri),
                        "mimeType" to (contentResolver.getType(uri) ?: "application/octet-stream"),
                    )
                }
                runOnUiThread { result.success(payload) }
            } catch (error: ImageTooLargeException) {
                runOnUiThread {
                    result.error(
                        "image_too_large",
                        "Limite de 8 images et 8 Mo au total par message.",
                        null,
                    )
                }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error(
                        "image_read_failed",
                        "Impossible de lire cette image.",
                        error.message,
                    )
                }
            }
        }.start()
    }

    private fun readImage(uri: Uri, remaining: Int): ByteArray {
        val output = ByteArrayOutputStream()
        contentResolver.openInputStream(uri).use { input ->
            requireNotNull(input) { "Image inaccessible" }
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            var total = 0
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                total += count
                if (total > remaining) throw ImageTooLargeException()
                output.write(buffer, 0, count)
            }
        }
        return output.toByteArray()
    }

    private fun displayName(uri: Uri): String {
        var cursor: Cursor? = null
        return try {
            cursor = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            if (cursor != null && cursor.moveToFirst()) {
                cursor.getString(0) ?: "image"
            } else {
                "image"
            }
        } finally {
            cursor?.close()
        }
    }

    private class ImageTooLargeException : Exception()

    companion object {
        private const val IMAGE_CHANNEL = "dev.codexbridge/image_picker"
        private const val LIFECYCLE_CHANNEL = "dev.codexbridge/lifecycle"
        private const val IMAGE_REQUEST_CODE = 4102
        private const val MAX_IMAGES = 8
        private const val MAX_IMAGE_BYTES = 8 * 1024 * 1024
    }
}
