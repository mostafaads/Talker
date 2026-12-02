package com.talkerapp.talker

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import com.googlecode.tesseract.android.TessBaseAPI
import java.io.File

internal class ReceiptTextReader(private val context: Context) {
    fun read(file: File, language: String): String {
        val modelsToUse = when (language) {
            "mixed" -> "eng+ara"
            "arabic" -> "ara"
            "english" -> "eng"
            else -> error("Unsupported receipt language")
        }
        val models = prepareModels()
        val bitmap = decode(file)
        try {
            val engine = TessBaseAPI()
            try {
                check(engine.init(models.path + File.separator, modelsToUse, TessBaseAPI.OEM_LSTM_ONLY))
                engine.setPageSegMode(
                    if (language == "arabic") TessBaseAPI.PageSegMode.PSM_SPARSE_TEXT
                    else TessBaseAPI.PageSegMode.PSM_AUTO,
                )
                engine.setImage(bitmap)
                return engine.getUTF8Text().orEmpty().trim().take(MAX_TEXT_LENGTH)
            } finally {
                engine.recycle()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun prepareModels(): File {
        val root = File(context.noBackupFilesDir, "receipt-ocr-8741641")
        val tessdata = File(root, "tessdata")
        check(tessdata.isDirectory || tessdata.mkdirs())
        for (name in listOf("eng.traineddata", "ara.traineddata")) {
            val stored = File(tessdata, name)
            if (stored.isFile) continue
            val pending = File.createTempFile("model-", ".part", tessdata)
            try {
                context.assets.open("talker-ocr/$name").use { input ->
                    pending.outputStream().use { output ->
                        input.copyTo(output)
                        output.fd.sync()
                    }
                }
                check(pending.renameTo(stored))
            } finally {
                pending.delete()
            }
        }
        return root
    }

    private fun decode(file: File): Bitmap {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE)
                val size = info.size
                val maxSide = maxOf(size.width, size.height)
                if (maxSide > MAX_IMAGE_SIDE) {
                    decoder.setTargetSize(
                        maxOf(1, size.width * MAX_IMAGE_SIDE / maxSide),
                        maxOf(1, size.height * MAX_IMAGE_SIDE / maxSide),
                    )
                }
            }
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        val maxSide = maxOf(bounds.outWidth, bounds.outHeight)
        check(maxSide > 0)
        val options = BitmapFactory.Options().apply {
            inSampleSize = 1
            while (maxSide / inSampleSize > MAX_IMAGE_SIDE) inSampleSize *= 2
        }
        val image = checkNotNull(BitmapFactory.decodeFile(file.path, options))
        val orientation = runCatching {
            ExifInterface(file.path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        val transform = Matrix().apply {
            when (orientation) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
                ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> {
                    setRotate(90f)
                    postScale(-1f, 1f)
                }
                ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
                ExifInterface.ORIENTATION_TRANSVERSE -> {
                    setRotate(-90f)
                    postScale(-1f, 1f)
                }
                ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(-90f)
            }
        }
        if (transform.isIdentity) return image
        try {
            return Bitmap.createBitmap(image, 0, 0, image.width, image.height, transform, true)
        } finally {
            image.recycle()
        }
    }

    companion object {
        private const val MAX_IMAGE_SIDE = 2800
        private const val MAX_TEXT_LENGTH = 40_000
    }
}
