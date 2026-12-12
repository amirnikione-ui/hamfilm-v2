package com.hamfilm.app.hamfilm_app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.hamfilm.app/voice_audio"
    private val eventChannelName = "com.hamfilm.app/voice_mic_stream"

    private val sampleRate = 16000
    private val isRecording = AtomicBoolean(false)
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            }
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "startPlayer" -> {
                    startPlayer()
                    result.success(true)
                }
                "stopPlayer" -> {
                    stopPlayer()
                    result.success(true)
                }
                "playPcm" -> {
                    val data = call.argument<ByteArray>("data")
                    if (data != null) {
                        writePcm(data)
                    }
                    result.success(true)
                }
                "startMic" -> {
                    val ok = startMic()
                    result.success(ok)
                }
                "stopMic" -> {
                    stopMic()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startPlayer() {
        if (audioTrack != null) return
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(3200)

        audioTrack = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(minBuf * 2)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        audioTrack?.play()
    }

    private fun writePcm(data: ByteArray) {
        if (audioTrack == null) startPlayer()
        try {
            audioTrack?.write(data, 0, data.size)
        } catch (_: Exception) {
        }
    }

    private fun stopPlayer() {
        try {
            audioTrack?.stop()
            audioTrack?.release()
        } catch (_: Exception) {
        }
        audioTrack = null
    }

    private fun startMic(): Boolean {
        if (isRecording.get()) return true
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(3200)

        return try {
            val rec = AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                minBuf * 2
            )
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                rec.release()
                return false
            }
            audioRecord = rec
            isRecording.set(true)
            rec.startRecording()

            Thread {
                // 20ms @ 16kHz 16-bit mono = 640 bytes (or 40ms = 1280 bytes)
                val frame = ByteArray(1280)
                while (isRecording.get()) {
                    val read = rec.read(frame, 0, frame.size)
                    if (read > 0) {
                        val copy = frame.copyOf(read)
                        mainHandler.post {
                            eventSink?.success(copy)
                        }
                    }
                }
            }.start()
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun stopMic() {
        isRecording.set(false)
        try {
            audioRecord?.stop()
            audioRecord?.release()
        } catch (_: Exception) {
        }
        audioRecord = null
    }

    override fun onDestroy() {
        stopMic()
        stopPlayer()
        super.onDestroy()
    }
}
