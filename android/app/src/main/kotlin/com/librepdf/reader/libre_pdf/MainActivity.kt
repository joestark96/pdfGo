package com.librepdf.reader.libre_pdf

import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.librepdf.reader/intent"
    private val eventChannelName = "com.librepdf.reader/intent_stream"
    private val metronomeChannelName = "com.librepdf.reader/metronome"

    private var initialPaths: List<String> = emptyList()
    private var eventSink: EventChannel.EventSink? = null
    private var accentTrack: AudioTrack? = null
    private var beatTrack: AudioTrack? = null
    @Volatile private var activeNoteTrack: AudioTrack? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialPaths = extractPdfPathsFromIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialPdfPaths" -> {
                        val paths = initialPaths
                        initialPaths = emptyList()
                        result.success(paths)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, metronomeChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "tick" -> {
                        val accent = call.argument<Boolean>("accent") ?: false
                        playMetronomeTick(accent)
                        result.success(null)
                    }
                    "playNotes" -> {
                        val freqs = call.argument<List<Double>>("frequencies") ?: emptyList()
                        val durationMs = call.argument<Int>("durationMs") ?: 300
                        playPolyphonicNotes(freqs, durationMs)
                        result.success(null)
                    }
                    "stopNotes" -> {
                        stopPolyphonicNotes()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun playMetronomeTick(accent: Boolean) {
        try {
            val track = if (accent) {
                accentTrack ?: buildClickTrack(1050.0).also { accentTrack = it }
            } else {
                beatTrack ?: buildClickTrack(760.0).also { beatTrack = it }
            }
            if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                track.stop()
            }
            track.reloadStaticData()
            track.play()
        } catch (_: Exception) {
        }
    }

    private fun buildClickTrack(freqHz: Double): AudioTrack {
        val sampleRate = 22050
        val sampleCount = (sampleRate * 0.032).toInt()
        val samples = ShortArray(sampleCount)
        for (i in 0 until sampleCount) {
            val env = exp(-i / (sampleRate * 0.007))
            val s = sin(2.0 * PI * freqHz * i / sampleRate) * env
            samples[i] = (s * Short.MAX_VALUE * 0.85).toInt().toShort()
        }
        val bufferBytes = samples.size * 2
        val track = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(bufferBytes)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
        } else {
            @Suppress("DEPRECATION")
            AudioTrack(
                AudioManager.STREAM_MUSIC,
                sampleRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferBytes,
                AudioTrack.MODE_STATIC,
            )
        }
        track.write(samples, 0, samples.size)
        return track
    }

    private fun stopPolyphonicNotes() {
        try {
            activeNoteTrack?.let {
                if (it.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    it.stop()
                }
                it.release()
            }
        } catch (_: Exception) {
        } finally {
            activeNoteTrack = null
        }
    }

    private fun playPolyphonicNotes(frequencies: List<Double>, durationMs: Int) {
        if (frequencies.isEmpty()) return
        Thread {
            try {
                val sampleRate = 22050
                val clampedMs = durationMs.coerceIn(60, 4000)
                val sampleCount = (sampleRate * clampedMs / 1000.0).toInt()
                val samples = ShortArray(sampleCount)
                val voiceCount = frequencies.size.coerceAtLeast(1)

                for (i in 0 until sampleCount) {
                    val t = i.toDouble() / sampleRate
                    val attack = (i / (sampleRate * 0.008)).coerceAtMost(1.0)
                    val decay = exp(-t * 3.5)
                    val env = attack * decay
                    var mix = 0.0
                    for (freq in frequencies) {
                        val fundamental = sin(2.0 * PI * freq * t)
                        val harmonic2 = 0.35 * sin(2.0 * PI * (freq * 2.0) * t)
                        val harmonic3 = 0.12 * sin(2.0 * PI * (freq * 3.0) * t)
                        mix += (fundamental + harmonic2 + harmonic3)
                    }
                    val normalized = (mix / (voiceCount * 1.47)) * env
                    samples[i] = (normalized * Short.MAX_VALUE * 0.75)
                        .toInt()
                        .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                        .toShort()
                }

                val bufferBytes = samples.size * 2
                val track = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    AudioTrack.Builder()
                        .setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                                .build()
                        )
                        .setAudioFormat(
                            AudioFormat.Builder()
                                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                                .setSampleRate(sampleRate)
                                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                                .build()
                        )
                        .setBufferSizeInBytes(bufferBytes)
                        .setTransferMode(AudioTrack.MODE_STATIC)
                        .build()
                } else {
                    @Suppress("DEPRECATION")
                    AudioTrack(
                        AudioManager.STREAM_MUSIC,
                        sampleRate,
                        AudioFormat.CHANNEL_OUT_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        bufferBytes,
                        AudioTrack.MODE_STATIC,
                    )
                }

                stopPolyphonicNotes()
                track.write(samples, 0, samples.size)
                activeNoteTrack = track
                track.play()
            } catch (_: Exception) {
            }
        }.start()
    }

    override fun onDestroy() {
        stopPolyphonicNotes()
        accentTrack?.release()
        beatTrack?.release()
        accentTrack = null
        beatTrack = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val paths = extractPdfPathsFromIntent(intent)
        if (paths.isNotEmpty()) {
            eventSink?.success(paths)
        }
    }

    private fun extractPdfPathsFromIntent(intent: Intent?): List<String> {
        if (intent == null) return emptyList()
        val uris = mutableListOf<Uri>()

        when (intent.action) {
            Intent.ACTION_VIEW -> {
                intent.data?.let { uris.add(it) }
            }
            Intent.ACTION_SEND -> {
                val streamUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                streamUri?.let { uris.add(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val streamUris = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                streamUris?.let { uris.addAll(it) }
            }
        }

        return uris.mapNotNull { resolveUriToLocalPath(it) }
    }

    private fun resolveUriToLocalPath(uri: Uri): String? {
        return try {
            if (uri.scheme == "file") {
                val path = uri.path
                if (path != null && File(path).canRead()) {
                    return path
                }
            }

            val displayName = queryDisplayName(uri) ?: "documento_${System.currentTimeMillis()}.pdf"
            val safeName = sanitizeFileName(displayName)
            val sharedDir = File(filesDir, "imported_pdfs").apply { mkdirs() }
            val targetFile = File(sharedDir, safeName)

            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(targetFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null

            targetFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) cursor.getString(idx) else null
                    } else {
                        null
                    }
                }
        } catch (_: Exception) {
            uri.lastPathSegment
        }
    }

    private fun sanitizeFileName(raw: String): String {
        val cleaned = raw.replace(Regex("[\\\\/:*?\"<>|]"), "_").trim()
        val base = cleaned.ifEmpty { "documento_${System.currentTimeMillis()}.pdf" }
        val lower = base.lowercase()
        return if (lower.endsWith(".pdf") ||
            lower.endsWith(".epub") ||
            lower.endsWith(".musicxml") ||
            lower.endsWith(".mxl")
        ) {
            base
        } else {
            "$base.pdf"
        }
    }
}
