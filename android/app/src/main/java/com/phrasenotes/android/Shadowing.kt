package com.phrasenotes.android

import android.icu.text.BreakIterator
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import java.text.Normalizer
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun ShadowingScreen(model: Workspace, document: PhraseDocument, back: () -> Unit) {
    var lessons by remember { mutableStateOf(emptyList<Lesson>()) }
    var activeId by rememberSaveable { mutableStateOf<String?>(null) }
    var log by remember { mutableStateOf(emptyList<String>()) }
    var loadError by remember { mutableStateOf("") }
    var refresh by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    val lesson = lessons.find { it.id == activeId }
    LaunchedEffect(document.id, refresh) {
        loadError = ""
        try {
            lessons = model.cloud.lessons(document.id)
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            loadError = failure.message ?: "Không tải được bài shadowing."
        }
    }
    if (lesson != null) {
        key(lesson.id) {
            LessonScreen(model, lesson, close = { activeId = null }, update = { updated ->
                lessons = lessons.map { if (it.id == updated.id) updated else it }
            }, remove = {
                val cleaned = model.cloud.removeLesson(lesson)
                activeId = null
                lessons = lessons.filterNot { it.id == lesson.id }
                if (!cleaned) model.notice = "Đã xóa bài. Một số tệp audio chưa xóa được."
            })
        }
        return
    }
    Screen {
        TextButton(enabled = !model.busy, onClick = back) { Text("Về tài liệu") }
        Heading("Shadowing")
        Text(document.title)
        Button(enabled = !model.busy, onClick = {
            model.run {
                require(document.sourceText.isNotBlank() && document.sourceText.length <= 6000) {
                    "Văn bản cần từ 1 đến 6.000 ký tự để tạo audio."
                }
                val key = model.settings.activeKey
                check(key.isNotBlank()) { "Hãy thêm Gemini API key trong Cài đặt." }
                log = listOf("Đang gửi tài liệu để dịch và tạo phiên âm…")
                val lines = model.api.shadowing(document.sourceText, key) { message ->
                    scope.launch { log = log + message }
                }
                log = log + "Đang tạo giọng đọc cho toàn bộ tài liệu…"
                val wav = model.api.audio(document.sourceText, key)
                val timed = withContext(Dispatchers.Default) { alignWav(wav, lines) }
                log = log + "Đang lưu audio và mốc câu…"
                val saved = model.cloud.createLesson(document, timed, wav)
                lessons = listOf(saved) + lessons.filterNot { it.id == saved.id }
                activeId = saved.id
            }
        }) { Text("Tạo bài shadowing") }
        log.forEach { Text(it, style = MaterialTheme.typography.bodySmall) }
        HorizontalDivider()
        Heading("Bài của tài liệu này")
        Problem(loadError)
        if (loadError.isNotEmpty()) TextButton(onClick = { refresh++ }) { Text("Tải lại bài luyện") }
        if (lessons.isEmpty() && loadError.isEmpty()) Text("Chưa có bài luyện đã lưu.")
        lessons.forEach { item ->
            OutlinedButton(modifier = Modifier.fillMaxWidth(), enabled = !model.busy, onClick = { activeId = item.id }) {
                Text(item.title + " · " + item.lines.size + " câu · " + item.createdAt.take(10))
            }
        }
    }
}

@Composable
private fun LessonScreen(model: Workspace, lesson: Lesson, close: () -> Unit,
    update: (Lesson) -> Unit, remove: suspend () -> Unit) {
    val audio = rememberAudio()
    val record = recordAction(audio, 180)
    var listening by rememberSaveable { mutableStateOf(false) }
    var vi by rememberSaveable { mutableStateOf(true) }
    var ipa by rememberSaveable { mutableStateOf(true) }
    var pronunciation by rememberSaveable { mutableStateOf(true) }
    var speed by rememberSaveable { mutableFloatStateOf(1f) }
    var repeat by rememberSaveable { mutableStateOf(false) }
    var timing by rememberSaveable { mutableStateOf<Int?>(null) }
    var deleting by remember { mutableStateOf(false) }

    fun play(index: Int? = null, start: Double? = null, end: Double? = null) {
        audio.play(speed, repeat) {
            val full = lesson.audioPath
            if (full != null) {
                val url = model.cloud.audioUrl(full)
                if (index == null) listOf(AudioSegment(url)) else {
                    val line = lesson.lines[index]
                    val from = start ?: line.start ?: error("Thiếu mốc đầu câu.")
                    val to = end ?: line.end ?: error("Thiếu mốc cuối câu.")
                    listOf(AudioSegment(url, from, to))
                }
            } else {
                val lines = if (index == null) lesson.lines else listOf(lesson.lines[index])
                lines.map { line ->
                    val path = line.audioPath ?: error("Bài này chưa có audio Gemini. Hãy tạo bài mới từ tài liệu.")
                    AudioSegment(model.cloud.audioUrl(path))
                }
            }
        }
    }

    fun goBack() {
        if (model.busy) return
        if (listening) {
            audio.stop()
            listening = false
        } else close()
    }

    BackHandler { goBack() }
    Screen {
        TextButton(enabled = !model.busy, onClick = ::goBack) {
            Text(if (listening) "Về bài shadowing" else "Về các bài luyện")
        }
        Heading(lesson.title)
        Problem(audio.error)
        Text("Tốc độ · " + String.format(Locale.US, "%.2f×", speed))
        Slider(value = speed, onValueChange = { speed = it }, valueRange = 0.6f..1.4f, steps = 15)
        FilterChip(selected = repeat, onClick = { repeat = !repeat }, label = { Text("Lặp lại") })
        if (listening) {
            Dictation(lesson.lines, { play(it) }, audio::stop)
        } else {
            Actions {
                Button(onClick = { play() }) { Text("Nghe toàn bài") }
                TextButton(enabled = audio.playing, onClick = audio::stop) { Text("Dừng") }
                OutlinedButton(enabled = lesson.lines.isNotEmpty(), onClick = {
                    audio.stop()
                    if (audio.recording) audio.finishRecording()
                    listening = true
                }) { Text("Luyện nghe chép") }
            }
            Actions {
                FilterChip(vi, { vi = !vi }, label = { Text("Tiếng Việt") })
                FilterChip(ipa, { ipa = !ipa }, label = { Text("IPA") })
                FilterChip(pronunciation, { pronunciation = !pronunciation }, label = { Text("Phát âm") })
            }
            Actions {
                OutlinedButton(onClick = record) { Text(if (audio.recording) "Dừng ghi âm" else "Ghi âm") }
                TextButton(enabled = audio.hasClip, onClick = audio::listenToClip) { Text("Nghe bản ghi") }
                TextButton(enabled = !model.busy && lesson.lines.isNotEmpty(), onClick = {
                    model.run {
                        val key = model.settings.activeKey
                        check(key.isNotBlank()) { "Hãy thêm Gemini API key trong Cài đặt." }
                        val generated = model.api.ipa(lesson.lines, key)
                        val updated = model.cloud.updateLines(lesson) { current ->
                            require(current.map { it.en } == generated.map { it.en }) { "Danh sách câu đã thay đổi." }
                            current.zip(generated) { old, new ->
                                old.copy(ipa = new.ipa, marked = new.marked, pronunciationNote = new.pronunciationNote)
                            }
                        }
                        update(updated)
                    }
                }) { Text("Tạo IPA và phân tích phát âm") }
                TextButton(enabled = !model.busy, onClick = { deleting = true }) { Text("Xóa bài") }
            }
            if (lesson.timingEstimated == true) Text("Mốc từng câu được ước lượng. Bạn có thể chỉnh bên dưới.")
            lesson.lines.forEachIndexed { index, line ->
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(line.en, style = MaterialTheme.typography.titleMedium)
                        if (vi) Text(line.vi)
                        if (ipa) line.ipa?.takeIf(String::isNotBlank)?.let { Text(it) }
                        if (pronunciation) {
                            line.marked?.takeIf(String::isNotBlank)?.let { Text(it) }
                            line.pronunciationNote?.takeIf(String::isNotBlank)?.let { Text(it) }
                        }
                        Actions {
                            TextButton(onClick = { play(index) }) { Text("Nghe câu " + (index + 1)) }
                            if (lesson.audioPath != null) TextButton(enabled = !model.busy, onClick = { timing = index }) {
                                Text("Chỉnh mốc")
                            }
                        }
                    }
                }
            }
        }
    }
    timing?.let { index ->
        val line = lesson.lines[index]
        val duration = lesson.audioDuration ?: lesson.lines.lastOrNull()?.end ?: 0.0
        TimingDialog(line, duration, model.busy, close = { timing = null },
            preview = { start, end -> play(index, start, end) },
            save = { start, end ->
                model.run {
                    val updated = model.cloud.updateLines(lesson) { current ->
                        require(current.getOrNull(index)?.en == line.en) { "Câu đã thay đổi." }
                        current.mapIndexed { i, old -> if (i == index) old.copy(start = start, end = end) else old }
                    }
                    update(updated)
                    timing = null
                }
            })
    }
    if (deleting) Confirm("Xóa bài shadowing này?", { deleting = false }) {
        deleting = false
        audio.stop()
        model.run { remove() }
    }
}

@Composable
private fun TimingDialog(line: ShadowLine, duration: Double, busy: Boolean, close: () -> Unit,
    preview: (Double, Double) -> Unit, save: (Double, Double) -> Unit) {
    var start by remember { mutableStateOf(line.start?.toString().orEmpty()) }
    var end by remember { mutableStateOf(line.end?.toString().orEmpty()) }
    val pattern = Regex("""\d+(?:[.,]\d{1,3})?""")
    val first = start.trim().takeIf(pattern::matches)?.replace(',', '.')?.toDoubleOrNull()
    val last = end.trim().takeIf(pattern::matches)?.replace(',', '.')?.toDoubleOrNull()
    val valid = first != null && last != null && first < last && last <= duration
    AlertDialog(onDismissRequest = { if (!busy) close() }, title = { Text("Chỉnh mốc câu") }, text = {
        Column {
            Field(start, { start = it }, "Mốc đầu (giây)", enabled = !busy)
            Field(end, { end = it }, "Mốc cuối (giây)", enabled = !busy)
            if (!valid) Problem("Nhập hai mốc theo thứ tự trong khoảng 0–" + duration + " giây.")
            TextButton(enabled = valid && !busy, onClick = { preview(first!!, last!!) }) { Text("Nghe thử") }
        }
    }, confirmButton = {
        TextButton(enabled = valid && !busy, onClick = { save(first!!, last!!) }) { Text("Lưu mốc") }
    }, dismissButton = { TextButton(enabled = !busy, onClick = close) { Text("Hủy") } })
}

private fun graphemes(text: String): List<String> {
    val iterator = BreakIterator.getCharacterInstance(Locale.ENGLISH).apply { setText(text) }
    val result = mutableListOf<String>()
    var first = iterator.first()
    var last = iterator.next()
    while (last != BreakIterator.DONE) {
        result += text.substring(first, last)
        first = last
        last = iterator.next()
    }
    return result
}

private fun answerChar(grapheme: String) = grapheme.codePoints().anyMatch { Character.isLetterOrDigit(it) }

private fun comparisonKey(grapheme: String) = Normalizer.normalize(grapheme, Normalizer.Form.NFC).lowercase(Locale.ENGLISH)

@Composable
private fun Dictation(lines: List<ShadowLine>, play: (Int) -> Unit, stop: () -> Unit) {
    if (lines.isEmpty()) return
    var index by rememberSaveable { mutableIntStateOf(0) }
    var revealed by rememberSaveable { mutableStateOf(false) }
    var input by rememberSaveable { mutableStateOf("") }
    val current = index.coerceIn(lines.indices)
    val chars = remember(lines[current].en) { graphemes(lines[current].en) }
    val answer = remember(chars) { chars.filter(::answerChar) }
    val typed = remember(input) { graphemes(input).filter(::answerChar) }
    val correct = typed.zip(answer).takeWhile { comparisonKey(it.first) == comparisonKey(it.second) }.size
    val wrong = correct < typed.size
    fun change(next: Int) {
        stop()
        index = next
        revealed = false
        input = ""
    }
    Heading("Nghe và điền từng chữ")
    Text((current + 1).toString() + " / " + lines.size)
    Actions {
        Button(onClick = { play(current) }) { Text("Nghe câu này") }
        TextButton(onClick = stop) { Text("Dừng") }
        TextButton(onClick = { change(current) }) { Text("Làm lại") }
    }
    var seen = 0
    val mask = chars.joinToString("") { ch -> if (!answerChar(ch) || seen++ < correct || revealed) ch else "*" }
    Text(mask, style = MaterialTheme.typography.headlineSmall)
    OutlinedTextField(input, { if (it.length <= maxOf(6000, lines[current].en.length)) input = it },
        Modifier.fillMaxWidth(), singleLine = true, enabled = !revealed,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false),
        label = { Text("Gõ câu bạn nghe được") })
    Text(when {
        revealed -> "Đã hiện đáp án."
        wrong -> "Có ký tự chưa đúng."
        correct == answer.size && answer.isNotEmpty() -> "Chính xác!"
        else -> "Đã đúng " + correct + " / " + answer.size + " ký tự."
    })
    Actions {
        TextButton(enabled = current > 0, onClick = { change(current - 1) }) { Text("Câu trước") }
        TextButton(enabled = !revealed && (correct != answer.size || wrong), onClick = { revealed = true }) { Text("Hiện đáp án") }
        TextButton(enabled = current < lines.lastIndex, onClick = { change(current + 1) }) { Text("Câu tiếp") }
    }
}
