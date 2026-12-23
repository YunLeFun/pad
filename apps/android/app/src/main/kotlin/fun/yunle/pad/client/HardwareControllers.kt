package `fun`.yunle.pad.client

import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import `fun`.yunle.pad.input.PadAirMouseMapper
import `fun`.yunle.pad.input.Vec3
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Tactile haptic feedback engine using Android VibrationEffect.Composition on API 30+.
 */
class HapticEngine(context: Context) {
    enum class Style { CLICK, RIGHT_CLICK, CARET_TICK, BOUNDARY, SUCCESS, ERROR }

    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }

    fun play(style: Style) {
        val v = vibrator ?: return
        if (!v.hasVibrator()) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val composition = VibrationEffect.startComposition()
                when (style) {
                    Style.CLICK -> composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.7f)
                    Style.RIGHT_CLICK -> composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 1.0f)
                    Style.CARET_TICK -> composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.55f)
                    Style.BOUNDARY -> composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, 0.9f)
                    Style.SUCCESS -> {
                        composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.6f)
                        composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.85f, 55)
                    }
                    Style.ERROR -> {
                        composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.8f)
                        composition.addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.8f, 70)
                    }
                }
                v.vibrate(composition.compose())
            } else {
                val ms = when (style) {
                    Style.CLICK -> 12L
                    Style.RIGHT_CLICK -> 20L
                    Style.CARET_TICK -> 6L
                    Style.BOUNDARY -> 16L
                    Style.SUCCESS -> 18L
                    Style.ERROR -> 32L
                }
                val amp = when (style) {
                    Style.CARET_TICK -> 90
                    Style.CLICK -> 160
                    else -> 220
                }
                v.vibrate(VibrationEffect.createOneShot(ms, amp))
            }
        } catch (_: Throwable) {
        }
    }
}

/**
 * Air-mouse gyroscope controller. Negates Android TYPE_GRAVITY to match iOS convention (gravity DOWN).
 */
class AirMouseController(
    context: Context,
    private val onDelta: (Double, Double) -> Unit
) : SensorEventListener {
    private val sensorManager = context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val gyro = sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    private val gravity = sensorManager.getDefaultSensor(Sensor.TYPE_GRAVITY)
    private val mapper = PadAirMouseMapper()

    private var lastGravity = Vec3(0.0, -9.81, 0.0)
    private var lastGyroNanos = 0L
    private var running = false

    var speedMultiplier: Float = 1.0f
        set(value) {
            field = value.coerceIn(0.5f, 2.0f)
            mapper.sensitivity = 520.0 * field
        }

    fun start(): Boolean {
        if (running) return true
        if (gyro == null) return false
        lastGyroNanos = 0L
        running = true
        gravity?.let { sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME) }
        sensorManager.registerListener(this, gyro, SensorManager.SENSOR_DELAY_GAME)
        return true
    }

    fun stop() {
        if (!running) return
        running = false
        sensorManager.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null || !running) return
        when (event.sensor.type) {
            Sensor.TYPE_GRAVITY -> {
                // Negate Android's upward gravity vector to match iOS CMDeviceMotion (downward).
                lastGravity = Vec3(-event.values[0].toDouble(), -event.values[1].toDouble(), -event.values[2].toDouble())
            }
            Sensor.TYPE_GYROSCOPE -> {
                val now = event.timestamp
                if (lastGyroNanos != 0L) {
                    val dt = (now - lastGyroNanos) / 1_000_000_000.0
                    val rot = Vec3(event.values[0].toDouble(), event.values[1].toDouble(), event.values[2].toDouble())
                    mapper.delta(rot, lastGravity, dt)?.let { (dx, dy) ->
                        onDelta(dx, dy)
                    }
                }
                lastGyroNanos = now
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
}

/**
 * 48 kHz mono PCM16 AudioRecord streamer for Mac-side dictation using the Android microphone.
 */
class PhoneMicCapture(
    private val scope: CoroutineScope,
    private val onPcmFrame: (ByteArray) -> Boolean,
    private val onError: (String) -> Unit
) {
    private var audioRecord: AudioRecord? = null
    private var recordJob: Job? = null
    @Volatile private var running = false

    fun start(): Boolean {
        if (running) return true
        val sampleRate = 48_000
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuf <= 0) {
            onError("此设备不支持 48kHz 录音")
            return false
        }
        val frameBytes = 960 * 2 // 20ms @ 48kHz mono PCM16
        return try {
            @Suppress("MissingPermission")
            val record = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBuf, frameBytes * 4)
            )
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                onError("麦克风初始化失败")
                return false
            }
            record.startRecording()
            audioRecord = record
            running = true
            recordJob = scope.launch(Dispatchers.IO) {
                val buf = ByteArray(frameBytes)
                while (isActive && running) {
                    val read = record.read(buf, 0, buf.size)
                    if (read > 0) {
                        val copy = if (read == buf.size) buf.copyOf() else buf.copyOf(read)
                        if (!onPcmFrame(copy)) {
                            break
                        }
                    } else if (read < 0) {
                        onError("录音中断 ($read)")
                        break
                    }
                }
            }
            true
        } catch (e: SecurityException) {
            onError("未授予麦克风权限")
            false
        } catch (e: Throwable) {
            onError("无法启动录音：${e.message}")
            false
        }
    }

    fun stop() {
        running = false
        recordJob?.cancel()
        recordJob = null
        audioRecord?.let {
            try {
                it.stop()
            } catch (_: Throwable) {
            }
            try {
                it.release()
            } catch (_: Throwable) {
            }
        }
        audioRecord = null
    }
}
