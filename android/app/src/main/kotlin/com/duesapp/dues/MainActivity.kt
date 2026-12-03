package com.duesapp.dues

import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.net.Uri
import android.media.AudioAttributes
import android.media.SoundPool
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var printSoundPool: SoundPool? = null
    private var printSoundId = 0
    private var printStreamId = 0
    private var printSoundLoaded = false
    private var playPrintWhenLoaded = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duesapp.dues/notifications")
            .setMethodCallHandler { call, result ->
                if (call.method == "openSettings") {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null))
                        }
                        startActivity(intent)
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("SETTINGS_UNAVAILABLE", error.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.duesapp.dues/receipt_audio")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        playPrintSound()
                        result.success(null)
                    }
                    "stop" -> {
                        stopPrintSound()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun playPrintSound() {
        if (printSoundPool == null) {
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            printSoundPool = SoundPool.Builder()
                .setMaxStreams(1)
                .setAudioAttributes(attributes)
                .build()
                .also { pool ->
                    pool.setOnLoadCompleteListener { loadedPool, sampleId, status ->
                        printSoundLoaded = status == 0 && sampleId == printSoundId
                        if (printSoundLoaded && playPrintWhenLoaded) {
                            playPrintWhenLoaded = false
                            printStreamId = loadedPool.play(sampleId, 1f, 1f, 1, 0, 1f)
                        }
                    }
                    printSoundId = pool.load(this, R.raw.receipt_print, 1)
                }
        }
        stopPrintSound()
        if (printSoundLoaded) {
            printStreamId = printSoundPool?.play(printSoundId, 1f, 1f, 1, 0, 1f) ?: 0
        } else {
            playPrintWhenLoaded = true
        }
    }

    private fun stopPrintSound() {
        playPrintWhenLoaded = false
        if (printStreamId != 0) {
            printSoundPool?.stop(printStreamId)
            printStreamId = 0
        }
    }

    override fun onStop() {
        stopPrintSound()
        super.onStop()
    }

    override fun onDestroy() {
        stopPrintSound()
        printSoundPool?.release()
        printSoundPool = null
        super.onDestroy()
    }
}
