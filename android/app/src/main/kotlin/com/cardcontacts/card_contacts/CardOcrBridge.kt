package com.cardcontacts.card_contacts

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.os.Handler
import android.os.Looper
import androidx.exifinterface.media.ExifInterface
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.NotFoundException
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.QRCodeMultiReader
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * On-device card scanner. Text (including handwriting) is read with the small
 * PP-OCRv5 mobile model through ONNX Runtime. ZXing reads QR codes.
 * No network is needed.
 */
object CardOcrBridge {
    private const val CHANNEL = "card_contacts/ocr"
    private const val MAX_SIDE = 2400

    private val executor = Executors.newSingleThreadExecutor()
    private val qrExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var paddle: PaddleOcr? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "warmUp") {
                // Load the models before the first photo is ready.
                executor.execute { runCatching { paddleEngine(appContext) } }
                result.success(null)
                return@setMethodCallHandler
            }
            if (call.method != "scanImage") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            if (path == null) {
                result.error("BAD_ARGS", "Missing image path.", null)
                return@setMethodCallHandler
            }
            executor.execute {
                val bitmap = try {
                    loadUprightBitmap(path)
                } catch (e: Exception) {
                    null
                }
                val payload = if (bitmap == null) null else scan(bitmap, appContext)
                mainHandler.post {
                    if (payload == null) {
                        result.error("SCAN_FAILED", "Could not read the image.", null)
                    } else {
                        result.success(payload)
                    }
                }
            }
        }
    }

    /** Decodes the photo, applies EXIF rotation and scales it down. */
    private fun loadUprightBitmap(path: String): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val maxDimension = maxOf(bounds.outWidth, bounds.outHeight)
        var sampleSize = 1
        while (maxDimension / sampleSize > MAX_SIDE) {
            sampleSize *= 2
        }
        val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val raw = BitmapFactory.decodeFile(path, options) ?: return null

        val orientation = try {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
        } catch (e: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            else -> return raw
        }
        return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
    }

    private fun paddleEngine(context: Context): PaddleOcr {
        return paddle ?: synchronized(this) {
            paddle ?: PaddleOcr(context).also { paddle = it }
        }
    }

    /** Returns null when the text reader itself failed. */
    private fun scan(bitmap: Bitmap, context: Context): Map<String, Any>? {
        // QR codes are read on a second thread while the text is read.
        val qr = qrExecutor.submit<List<String>> { qrCodes(bitmap) }
        val results = try {
            paddleEngine(context).recognize(bitmap)
        } catch (e: Throwable) {
            null
        }
        val codes = try {
            qr.get(15, TimeUnit.SECONDS)
        } catch (e: Exception) {
            emptyList<String>()
        }
        if (results == null) return null
        val lines = results.map { line ->
            mapOf<String, Any>(
                "text" to line.text,
                "left" to line.left.toDouble(),
                "top" to line.top.toDouble(),
                "right" to line.right.toDouble(),
                "bottom" to line.bottom.toDouble(),
                "confidence" to line.confidence.toDouble()
            )
        }
        return mapOf("lines" to lines, "barcodes" to codes)
    }

    /**
     * Reads QR codes with ZXing. A second try at a smaller size catches codes
     * that are blurred or very large in the photo.
     */
    private fun qrCodes(source: Bitmap): List<String> {
        val hints = mapOf(DecodeHintType.TRY_HARDER to true)
        for (side in intArrayOf(1600, 1000, 600)) {
            val scale = minOf(1f, side.toFloat() / maxOf(source.width, source.height))
            val width = (source.width * scale).toInt()
            val height = (source.height * scale).toInt()
            if (width < 32 || height < 32) continue
            val scaled = Bitmap.createScaledBitmap(source, width, height, true)
            val pixels = IntArray(width * height)
            scaled.getPixels(pixels, 0, width, 0, 0, width, height)
            val image = BinaryBitmap(
                HybridBinarizer(RGBLuminanceSource(width, height, pixels))
            )
            try {
                return QRCodeMultiReader().decodeMultiple(image, hints)
                    .mapNotNull { it.text }
                    .filter { it.isNotBlank() }
            } catch (e: NotFoundException) {
                // Try the next size.
            }
        }
        return emptyList()
    }
}
