package com.phrasenotes.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

private data class Exercise(val task: PracticeTask, val question: Question)
private val practiceModes = mapOf("mixed" to "Tự nhớ và dịch") + modes
private val verdicts = mapOf("correct" to "Dùng cụm đúng", "partial" to "Gần đúng", "retry" to "Cần ôn lại")

@Composable
internal fun ChunkPracticeScreen(model: Workspace, settings: () -> Unit) {
    var mode by rememberSaveable { mutableStateOf("mixed") }
    var batch by rememberSaveable { mutableStateOf("") }
    var exercises by remember { mutableStateOf(emptyList<Exercise>()) }
    var results by remember { mutableStateOf(emptyList<Feedback>()) }
    var level by remember { mutableStateOf(model.settings.englishLevel) }
    var editing by remember { mutableStateOf<Chunk?>(null) }
    var deleting by remember { mutableStateOf<Chunk?>(null) }
    val library = model.library
    val due = library.dueTasks()
    val today = dailyTasks(due)
    val weak = library.issues.filter { it.count >= 2 }.sortedWith(
        compareByDescending<RecurringIssue> { it.count }.thenByDescending { it.lastSeen })
    val apiKey = model.settings.activeKey

    fun start(tasks: List<PracticeTask>) {
        model.run {
            check(apiKey.isNotBlank()) { "Hãy chọn một Gemini API key trong Cài đặt." }
            val selected = model.settings.englishLevel
            val questions = model.api.questions(tasks, selected, apiKey)
            exercises = tasks.zip(questions, ::Exercise)
            results = emptyList()
            level = selected
        }
    }

    fun close() {
        if (!model.busy) {
            results = emptyList()
            exercises = emptyList()
        }
    }

    fun save(exercise: Exercise, feedback: Feedback) {
        model.saveLibrary(model.library.record(exercise.task, feedback))
    }

    BackHandler(exercises.isNotEmpty()) { close() }
    val exercise = exercises.getOrNull(results.size)
    Screen {
        Heading("Ôn cụm từ với Gemini")
        if (apiKey.isBlank()) TextButton(onClick = settings) { Text("Chọn Gemini API key") }
        when {
            exercise != null -> key(exercise.task.id, results.size) {
                Actions { TextButton(enabled = !model.busy, onClick = ::close) { Text("Về danh sách") } }
                Text("Câu " + (results.size + 1) + "/" + exercises.size + " · " + modes[exercise.task.mode] + " · " + level)
                Sources(exercise.task.chunk, model::openSource, !model.busy)
                if (exercise.task.mode == "speaking") {
                    SpokenExercise(model, exercise, level, apiKey) { feedback ->
                        save(exercise, feedback)
                        results = results + feedback
                    }
                } else {
                    WrittenExercise(model, exercise, level, apiKey, save = { save(exercise, it) }) {
                        results = results + it
                    }
                }
            }
            exercises.isNotEmpty() -> {
                val retry = exercises.zip(results).filter { it.second.verdict != "correct" }.map { it.first }
                Heading("Đã hoàn thành " + results.size + " câu")
                Text((results.size - retry.size).toString() + " dùng đúng cụm · " + retry.size + " cần ôn thêm")
                retry.forEach { Text(it.task.chunk.phrase + " · " + modes[it.task.mode]) }
                Actions {
                    if (retry.isNotEmpty()) Button(enabled = !model.busy, onClick = {
                        start(retry.map { it.task.copy(avoid = it.question.question) })
                    }) { Text("Luyện lại với đề mới") }
                    TextButton(enabled = !model.busy, onClick = ::close) { Text("Về danh sách") }
                }
            }
            else -> {
                Heading("Ôn hôm nay")
                Text(if (due.isEmpty()) "Không có lượt đến hạn." else
                    today.size.toString() + " câu trong buổi này · " + due.size + " lượt đến hạn")
                Button(enabled = !model.busy && today.isNotEmpty(), onClick = { start(today) }) { Text("Bắt đầu ôn hôm nay") }
                HorizontalDivider()
                Heading("Thêm cụm từ hoặc cấu trúc")
                Text("Mỗi dòng một cụm. Thêm nghĩa sau dấu | hoặc dùng dòng gạch đầu dòng để giải thích cấu trúc có dấu +.")
                Field(batch, { batch = it }, "Cụm từ và nghĩa", lines = 5, limit = 40_000)
                Button(enabled = batch.isNotBlank() && !model.busy, onClick = {
                    model.run {
                        val existing = model.library.chunks.map { phraseKey(it.phrase) }.toMutableSet()
                        val parsed = parseChunks(batch)
                        require(parsed.all { it.phrase.length <= 240 && it.context.length <= 500 }) {
                            "Cụm từ tối đa 240 ký tự và bối cảnh tối đa 500 ký tự."
                        }
                        val added = parsed.filter { existing.add(phraseKey(it.phrase)) }
                        require(added.isNotEmpty()) { "Không tìm thấy cụm mới để thêm." }
                        model.saveLibrary(model.library.copy(chunks = model.library.chunks + added))
                        model.notice = "Đã thêm " + added.size + " cụm từ."
                        batch = ""
                    }
                }) { Text("Thêm vào danh sách") }
                HorizontalDivider()
                Heading("Luyện thêm")
                Text("Trình độ " + model.settings.englishLevel + " · " + levels[model.settings.englishLevel])
                TextButton(onClick = settings) { Text("Đổi trình độ") }
                Choice(mode, practiceModes, "Kiểu luyện") { mode = it }
                Button(enabled = !model.busy && library.chunks.isNotEmpty(), onClick = {
                    val selected = if (mode == "mixed") listOf("recall", "translation") else listOf(mode)
                    start(selected.flatMap { skill ->
                        library.chunks.sortedBy { library.progress[PracticeTask(it, skill).id]?.reviewedAt ?: 0 }
                            .take(if (skill == "speaking") 2 else 4).map { PracticeTask(it, skill) }
                    })
                }) { Text("Bắt đầu ôn bài") }
                if (weak.isNotEmpty()) {
                    HorizontalDivider()
                    Heading("Lỗi hay lặp")
                    weak.forEach { issue ->
                        Text(library.chunks.find { it.id == issue.chunkId }?.phrase.orEmpty() + " · " + issue.count + " lần")
                        Text(issue.note)
                    }
                    Button(enabled = !model.busy, onClick = {
                        start(weak.distinctBy { it.chunkId }.mapNotNull { issue ->
                            library.chunks.find { it.id == issue.chunkId }?.let { PracticeTask(it, "translation", issue) }
                        }.take(5))
                    }) { Text("Luyện những lỗi này") }
                }
                HorizontalDivider()
                Heading("Cụm từ của bạn · " + library.chunks.size)
                if (library.chunks.isEmpty()) Text("Chưa có cụm từ.")
                library.chunks.forEach { chunk ->
                    Card(Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(12.dp)) {
                            Text(chunk.phrase, style = MaterialTheme.typography.titleMedium)
                            if (chunk.context.isNotBlank()) Text(chunk.context)
                            Sources(chunk, model::openSource, !model.busy)
                            Actions {
                                TextButton(enabled = !model.busy, onClick = { editing = chunk }) { Text("Sửa") }
                                TextButton(enabled = !model.busy, onClick = { deleting = chunk }) { Text("Xóa") }
                            }
                        }
                    }
                }
            }
        }
    }
    editing?.let { chunk ->
        var phrase by remember(chunk) { mutableStateOf(chunk.phrase) }
        var context by remember(chunk) { mutableStateOf(chunk.context) }
        AlertDialog(onDismissRequest = { editing = null }, title = { Text("Sửa cụm từ") }, text = {
            Column {
                Field(phrase, { phrase = it }, "Cụm từ", limit = 240)
                Field(context, { context = it }, "Giải thích hoặc bối cảnh", lines = 4, limit = 500)
                Problem(model.error)
            }
        }, confirmButton = {
            TextButton(enabled = phrase.isNotBlank() && !model.busy, onClick = {
                model.run {
                    val next = chunk.copy(phrase = phrase.trim(), context = context.trim())
                    require(model.library.chunks.none { it.id != chunk.id && phraseKey(it.phrase) == phraseKey(next.phrase) }) {
                        "Cụm này đã có trong danh sách."
                    }
                    val base = if (next.phrase != chunk.phrase || next.context != chunk.context)
                        model.library.remove(chunk.id) else model.library
                    model.saveLibrary(base.copy(chunks = model.library.chunks.map { if (it.id == chunk.id) next else it }))
                    editing = null
                }
            }) { Text("Lưu") }
        }, dismissButton = { TextButton(onClick = { editing = null }) { Text("Hủy") } })
    }
    deleting?.let { chunk ->
        Confirm("Xóa cụm và kết quả ôn của cụm này?", { deleting = null }) {
            deleting = null
            model.run { model.saveLibrary(model.library.remove(chunk.id)) }
        }
    }
}

@Composable
private fun Sources(chunk: Chunk, open: (ChunkSource) -> Unit, enabled: Boolean) {
    if (chunk.sources.isEmpty()) return
    var show by remember(chunk.id) { mutableStateOf(false) }
    TextButton(onClick = { show = !show }) { Text(if (show) "Ẩn ngữ cảnh gốc" else "Ngữ cảnh gốc") }
    if (show) chunk.sources.forEach { source ->
        Text(source.sentence)
        if (source.meaning.isNotBlank()) Text(source.meaning)
        TextButton(enabled = enabled, onClick = { open(source) }) { Text("Về đoạn gốc · " + source.title) }
    }
}

@Composable
private fun Hints(hints: List<String>) {
    var showing by remember { mutableStateOf(false) }
    if (hints.isNotEmpty()) {
        TextButton(onClick = { showing = !showing }) { Text(if (showing) "Ẩn gợi ý" else "Gợi ý") }
        if (showing) hints.forEach { Text(it) }
    }
}

@Composable
private fun FeedbackCard(feedback: Feedback, phrase: String) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(verdicts[feedback.verdict].orEmpty() + " · " + phrase, style = MaterialTheme.typography.titleMedium)
            if (feedback.transcript.isNotBlank()) Text("Bạn nói · " + feedback.transcript)
            Text(feedback.feedback)
            Text(feedback.natural)
            feedback.glossary.forEach { Text(it.term + " · " + it.meaning) }
        }
    }
}

@Composable
private fun WrittenExercise(model: Workspace, exercise: Exercise, level: String, key: String,
    save: (Feedback) -> Unit, advance: (Feedback) -> Unit) {
    var answer by rememberSaveable { mutableStateOf("") }
    var feedback by remember { mutableStateOf<Feedback?>(null) }
    Heading(exercise.question.question)
    Text(if (exercise.task.mode == "recall") "Dùng cụm phù hợp để viết một câu tiếng Anh." else "Dịch câu trên sang tiếng Anh.")
    val result = feedback
    if (result == null) {
        Hints(exercise.question.hints)
        Field(answer, { answer = it }, "Câu trả lời tiếng Anh", lines = 3, limit = 1500, enabled = !model.busy)
        Actions {
            Button(enabled = answer.isNotBlank() && !model.busy, onClick = {
                model.run {
                    val grade = model.api.grade(exercise.task, exercise.question.question, level, key, answer = answer.trim())
                    save(grade)
                    feedback = grade
                }
            }) { Text("Kiểm tra câu trả lời") }
            TextButton(enabled = !model.busy, onClick = {
                model.run {
                    val example = Feedback("retry", "Hãy thử đặt một câu khác với cụm này khi ôn lại.",
                        exercise.question.example, exercise.question.glossary)
                    save(example)
                    feedback = example
                }
            }) { Text("Xem câu mẫu") }
        }
    } else {
        FeedbackCard(result, exercise.task.chunk.phrase)
        Button(onClick = { advance(result) }) { Text("Tiếp tục") }
    }
}

@Composable
private fun SpokenExercise(model: Workspace, exercise: Exercise, level: String, key: String, complete: (Feedback) -> Unit) {
    val audio = rememberAudio()
    val record = recordAction(audio, 45)
    var first by remember { mutableStateOf<Feedback?>(null) }
    var reply by remember { mutableStateOf<Feedback?>(null) }
    var following by remember { mutableStateOf(false) }
    val opening = exercise.question.question
    val prompt = if (following) first?.followUp.orEmpty() else opening
    val feedback = if (following) reply else first
    if (following) {
        Text(opening)
        Text("Bạn nói · " + first?.transcript.orEmpty())
    }
    Heading(prompt)
    TextButton(onClick = { audio.speak(prompt) }, enabled = !audio.recording) { Text("Nghe câu hỏi") }
    Problem(audio.error)
    if (feedback == null) {
        if (!following) Hints(exercise.question.hints)
        Actions {
            Button(enabled = !model.busy, onClick = record) { Text(if (audio.recording) "Dừng ghi âm" else "Ghi âm") }
            TextButton(enabled = audio.hasClip && !model.busy, onClick = audio::listenToClip) { Text("Nghe bản ghi") }
            TextButton(enabled = audio.hasClip && !audio.recording && !model.busy, onClick = {
                model.run {
                    val prior = if (following) SpokenTurn(opening, first!!.transcript) else null
                    val result = model.api.grade(exercise.task, prompt, level, key, audio = audio.encodeClip(), prior = prior)
                    audio.stop()
                    audio.clearClip()
                    if (following) reply = result else first = result
                }
            }) { Text("Gửi Gemini") }
        }
    } else {
        FeedbackCard(feedback, exercise.task.chunk.phrase)
        Actions {
            if (!following && feedback.followUp.isNotBlank()) {
                Button(onClick = { audio.stop(); following = true }) { Text("Trả lời câu hỏi tiếp") }
            }
            TextButton(enabled = !model.busy, onClick = {
                model.run {
                    val openingResult = first
                    val outcome = if (following && openingResult?.issue != null &&
                        openingResult.verdict != "correct" && feedback.issue == null) {
                        feedback.copy(verdict = if (feedback.verdict == "correct") openingResult.verdict else feedback.verdict,
                            issue = openingResult.issue)
                    } else feedback
                    complete(outcome)
                }
            }) { Text("Hoàn thành câu") }
        }
    }
}
