package com.phrasenotes.android

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.speech.tts.TextToSpeech
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.*
import kotlinx.coroutines.*
import kotlinx.coroutines.withContext

internal class AudioSession(private val context: Context, private val scope: CoroutineScope) {
    private var playback: Job? = null
    private var player: MediaPlayer? = null
    private var recorder: MediaRecorder? = null
    private var recordingLimit: Job? = null
    private var file: File? = null
    @Volatile private var ready = false
    private val tts = TextToSpeech(context.applicationContext) { ready = it == TextToSpeech.SUCCESS }
    var recording by mutableStateOf(false)
        private set
    var hasClip by mutableStateOf(false)
        private set
    var playing by mutableStateOf(false)
        private set
    var error by mutableStateOf("")
        private set

    fun speak(text: String, rate: Float = 1f) {
        stop()
        if (!ready || tts.setLanguage(Locale.US) < TextToSpeech.LANG_AVAILABLE) {
            error = "Chưa có giọng đọc tiếng Anh trên thiết bị."
            return
        }
        tts.setSpeechRate(rate)
        if (tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, newId()) == TextToSpeech.ERROR) {
            error = "Không phát được giọng đọc."
        }
    }

    fun play(rate: Float = 1f, repeat: Boolean = false, segments: suspend () -> List<AudioSegment>) {
        stop()
        if (recording) finishRecording()
        playing = true
        error = ""
        playback = scope.launch {
            try {
                val items = segments()
                check(items.isNotEmpty()) { "Chưa có âm thanh." }
                do {
                    for (item in items) playSegment(item, rate)
                    if (repeat) delay(1000)
                } while (repeat)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                error = failure.message ?: "Không phát được âm thanh."
            } finally {
                if (currentCoroutineContext().isActive) playing = false
            }
        }
    }

    private suspend fun playSegment(segment: AudioSegment, rate: Float) {
        val media = MediaPlayer()
        player = media
        try {
            media.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            media.setDataSource(segment.url)
            suspendCancellableCoroutine { waiter ->
                media.setOnPreparedListener { if (waiter.isActive) waiter.resume(Unit) }
                media.setOnErrorListener { _, _, _ ->
                    if (waiter.isActive) waiter.resumeWithException(IllegalStateException("Không mở được audio."))
                    true
                }
                media.prepareAsync()
            }
            val start = ((segment.start ?: 0.0) * 1000).roundToInt()
            if (start > 0) suspendCancellableCoroutine { waiter ->
                media.setOnSeekCompleteListener { if (waiter.isActive) waiter.resume(Unit) }
                media.setOnErrorListener { _, _, _ ->
                    if (waiter.isActive) waiter.resumeWithException(IllegalStateException("Không chuyển được đến mốc audio."))
                    true
                }
                media.seekTo(start.toLong(), MediaPlayer.SEEK_CLOSEST)
            }
            var finished = false
            var failed = false
            media.setOnCompletionListener { finished = true }
            media.setOnErrorListener { _, _, _ -> failed = true; true }
            media.playbackParams = media.playbackParams.setSpeed(rate)
            media.start()
            val end = segment.end?.let { (it * 1000).roundToInt() }
            while (!finished && !failed && (end == null || media.currentPosition < end)) delay(35)
            check(!failed) { "Phát âm thanh bị gián đoạn." }
        } finally {
            if (player === media) player = null
            media.release()
        }
    }

    fun stop() {
        playback?.cancel()
        playback = null
        player?.let { runCatching { if (it.isPlaying) it.pause() } }
        playing = false
        tts.stop()
    }

    @Suppress("DEPRECATION")
    fun startRecording(limitSeconds: Int) {
        if (recording) return
        stop()
        clearClip()
        error = ""
        var output: File? = null
        var candidate: MediaRecorder? = null
        try {
            val target = File.createTempFile("phrase-", ".m4a", context.cacheDir)
            output = target
            val device = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
            candidate = device
            device.setAudioSource(MediaRecorder.AudioSource.MIC)
            device.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            device.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            device.setAudioChannels(1)
            device.setAudioSamplingRate(16000)
            device.setAudioEncodingBitRate(48000)
            device.setOutputFile(target.absolutePath)
            device.prepare()
            device.start()
            recorder = device
            file = target
            recording = true
            recordingLimit = scope.launch { delay(limitSeconds * 1000L); finishRecording() }
        } catch (_: Exception) {
            candidate?.release()
            output?.delete()
            error = "Không mở được micro."
        }
    }

    fun permissionDenied() { error = "Hãy cấp quyền micro để ghi âm." }

    fun finishRecording() {
        val device = recorder ?: return
        recorder = null
        recordingLimit?.cancel()
        recordingLimit = null
        val stopped = runCatching { device.stop() }.isSuccess
        device.release()
        recording = false
        hasClip = stopped && (file?.length() ?: 0L) > 0L
        if (!hasClip) {
            clearClip()
            error = "Bản ghi trống. Hãy ghi lại."
        }
    }

    fun listenToClip() {
        val clip = file?.takeIf { hasClip } ?: return
        play { listOf(AudioSegment(clip.absolutePath)) }
    }

    suspend fun encodeClip(): VoiceClip = withContext(Dispatchers.IO) {
        val clip = file ?: error("Hãy ghi âm câu trả lời.")
        require(clip.length() in 1L..1_200_000L) { "Bản ghi trống hoặc quá lớn." }
        VoiceClip("audio/m4a", Base64.encodeToString(clip.readBytes(), Base64.NO_WRAP))
    }

    fun clearClip() { file?.delete(); file = null; hasClip = false }

    fun close() {
        stop()
        finishRecording()
        clearClip()
        tts.shutdown()
    }
}

internal data class AudioSegment(val url: String, val start: Double? = null, val end: Double? = null)

@Composable
internal fun rememberAudio(): AudioSession {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val audio = remember(context, scope) { AudioSession(context, scope) }
    DisposableEffect(audio, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                audio.stop()
                audio.finishRecording()
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    DisposableEffect(audio) { onDispose { audio.close() } }
    return audio
}

@Composable
internal fun recordAction(audio: AudioSession, seconds: Int): () -> Unit {
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) audio.startRecording(seconds) else audio.permissionDenied()
    }
    return {
        when {
            audio.recording -> audio.finishRecording()
            context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED ->
                audio.startRecording(seconds)
            else -> permission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }
}

internal fun alignWav(bytes: ByteArray, lines: List<ShadowLine>): List<ShadowLine> {
    val wav = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
    fun tag(at: Int) = String(bytes, at, 4, Charsets.US_ASCII)
    require(bytes.size >= 44 && tag(0) == "RIFF" && tag(8) == "WAVE") { "Âm thanh WAV không hợp lệ." }
    var cursor = 12
    var rate = 0
    var frameBytes = 0
    var bits = 0
    var format = 0
    var offset = 0
    var length = 0
    while (cursor <= bytes.size - 8) {
        val size = wav.getInt(cursor + 4)
        val start = cursor + 8
        require(size in 0..(bytes.size - start)) { "Dữ liệu WAV bị thiếu." }
        when (tag(cursor)) {
            "fmt " -> {
                require(size >= 16)
                format = wav.getShort(start).toInt()
                rate = wav.getInt(start + 4)
                frameBytes = wav.getShort(start + 12).toInt()
                bits = wav.getShort(start + 14).toInt()
                if (format == 65534.toShort().toInt() && size >= 40) format = wav.getShort(start + 24).toInt()
            }
            "data" -> { offset = start; length = size }
        }
        cursor = start + size + (size % 2)
    }
    require(rate in 8000..192000 && frameBytes >= bits / 8 && bits in listOf(8, 16, 24, 32) &&
        (format == 1 || (format == 3 && bits == 32))) { "Định dạng PCM của WAV không được hỗ trợ." }
    val frames = length / frameBytes
    val duration = frames.toDouble() / rate
    require(lines.isNotEmpty() && duration >= lines.size * 0.05) { "Không thể ước lượng mốc câu." }
    val window = rate / 50
    val energy = (0 until frames step window).map { first ->
        val last = min(first + window, frames)
        var squares = 0.0
        for (frame in first until last) {
            val at = offset + frame * frameBytes
            val sample = when {
                format == 3 -> wav.getFloat(at).toDouble()
                bits == 8 -> ((bytes[at].toInt() and 255) - 128) / 128.0
                bits == 16 -> wav.getShort(at) / 32768.0
                bits == 24 -> (((bytes[at].toInt() and 255) or ((bytes[at + 1].toInt() and 255) shl 8) or
                    (bytes[at + 2].toInt() shl 16))) / 8388608.0
                else -> wav.getInt(at) / 2147483648.0
            }
            squares += sample * sample
        }
        sqrt(squares / (last - first))
    }
    val weights = lines.map { max(1, it.en.codePointCount(0, it.en.length)) }
    val total = weights.sum()
    var covered = 0
    val boundaries = mutableListOf(0.0)
    for (i in 0 until lines.lastIndex) {
        covered += weights[i]
        val ideal = duration * covered / total
        val low = boundaries.last() + 0.05
        val high = max(low, duration - (lines.lastIndex - i) * 0.05)
        val first = ceil(max(low, ideal - 1.5) * rate / window).toInt()
        val last = floor(min(high, ideal + 1.5) * rate / window).toInt().coerceAtMost(energy.lastIndex)
        val best = (first..last).minByOrNull { energy[it] + abs(it.toDouble() * window / rate - ideal) * 0.008 }
        boundaries += best?.let { it.toDouble() * window / rate } ?: ideal.coerceIn(low, high)
    }
    boundaries += duration
    return lines.mapIndexed { i, line ->
        line.copy(start = round(boundaries[i] * 1000) / 1000, end = round(boundaries[i + 1] * 1000) / 1000)
    }
}
