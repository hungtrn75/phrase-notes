package com.phrasenotes.android

import android.icu.text.BreakIterator
import java.text.Normalizer
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

internal val codec = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }
internal fun newId() = UUID.randomUUID().toString()
internal fun nowIso() = Instant.now().toString()
internal fun normalize(text: String) = text.replace("\r\n", "\n").replace('\r', '\n')
internal val palette = listOf("#F8DB7D", "#BFE5D3", "#CFC3F2", "#F4C3B9", "#BBDCF2")
internal val placements = mapOf("above" to "Trên", "below" to "Dưới", "right" to "Bên phải")
internal val hexColor = Regex("#[0-9a-fA-F]{6}")
internal val levels = linkedMapOf("A1" to "Mới bắt đầu", "A2" to "Sơ cấp", "B1" to "Trung cấp",
    "B2" to "Trung cấp cao", "C1" to "Nâng cao", "C2" to "Thành thạo")

@Serializable
internal data class Note(val text: String, val color: String? = null)

@Serializable
internal data class ExtraNote(val id: String, val placement: String, val text: String, val color: String? = null)

@Serializable
internal data class Review(val status: String, val feedback: String, val meaning: String)

@Serializable
internal data class Annotation(
    val id: String, val start: Int, val end: Int, val quote: String, val color: String,
    val notes: Map<String, Note>, val extraNotes: List<ExtraNote> = emptyList(), val review: Review? = null,
) {
    val meaning get() = (notes.values.map { it.text } + extraNotes.map { it.text }).filter(String::isNotBlank).joinToString(" / ")
    val currentReview get() = review?.takeIf { it.meaning == meaning }
}

@Serializable
internal data class PhraseDocument(
    val schemaVersion: Int, val id: String, val title: String, val sourceText: String,
    val translationText: String, val annotations: List<Annotation>, val spacing: String,
    val lineSpacing: Double? = null, val wordSpacing: Double? = null,
    val revision: Int, val updatedAt: String,
) {
    companion object {
        fun create(source: String, title: String) = PhraseDocument(
            1, newId(), title.trim().ifEmpty { "Tài liệu chưa đặt tên" }, normalize(source),
            "", emptyList(), "normal", revision = 0, updatedAt = nowIso(),
        )
    }

    fun validate() {
        require(schemaVersion == 1 && revision >= 0 && spacing in listOf("normal", "wide")) {
            "Cấu trúc tài liệu không hợp lệ."
        }
        require(lineSpacing == null || lineSpacing in 48.0..160.0)
        require(wordSpacing == null || wordSpacing in 0.0..0.5)
        require(sourceText == normalize(sourceText) && sourceText.length <= 30_000 && annotations.size <= 300) {
            "Văn bản hoặc vùng tô vượt giới hạn, hoặc xuống dòng không hợp lệ."
        }
        val boundaries = BreakIterator.getCharacterInstance(Locale.ROOT).apply { setText(sourceText) }
        val ids = mutableSetOf<String>()
        for (a in annotations) {
            require(ids.add(a.id) && a.start >= 0 && a.end > a.start && a.end <= sourceText.length &&
                boundaries.isBoundary(a.start) && boundaries.isBoundary(a.end) &&
                a.quote == sourceText.substring(a.start, a.end) && !Regex("\n[ \t]*\n").containsMatchIn(a.quote) &&
                hexColor.matches(a.color)) { "Vùng tô không hợp lệ. Hãy chọn cụm trong cùng một đoạn." }
            require(a.notes.all { (position, note) -> position in placements && note.text.length <= 500 } &&
                a.extraNotes.size <= 100 && a.extraNotes.all { it.placement in placements && it.text.length <= 500 }) {
                "Ghi chú không hợp lệ hoặc vượt giới hạn."
            }
            a.review?.let {
                require(it.status in listOf("correct", "incorrect", "unclear") &&
                    it.feedback.length <= 1000 && it.meaning.length <= 53000) { "Kết quả đánh giá không hợp lệ." }
            }
        }
    }
}

@Serializable
internal data class GeminiKey(val id: String, val name: String, val key: String)

@Serializable
internal data class GeminiSettings(val keys: List<GeminiKey> = emptyList(), val activeId: String = "", val englishLevel: String = "B1") {
    val activeKey get() = keys.find { it.id == activeId }?.key.orEmpty()
}

@Serializable
internal data class ShadowLine(
    val en: String, val vi: String, val speaker: String = "", val ipa: String? = null,
    val marked: String? = null, val pronunciationNote: String? = null, val audioPath: String? = null,
    val start: Double? = null, val end: Double? = null,
)

@Serializable
internal data class Lesson(
    val id: String, val documentId: String, val title: String, val lines: List<ShadowLine>,
    val createdAt: String, val audioPath: String? = null, val audioDuration: Double? = null,
    val timingEstimated: Boolean? = null, val topic: String? = null, val level: String? = null,
)

@Serializable
internal data class ChunkSource(
    val documentId: String, val annotationId: String, val title: String, val sentence: String,
    val start: Int, val end: Int, val meaning: String,
)

@Serializable
internal data class Chunk(val id: String, val phrase: String, val context: String, val sources: List<ChunkSource> = emptyList())

@Serializable
internal data class ReviewProgress(val verdict: String, val reviewedAt: Long, val dueAt: Long? = null, val streak: Int = 0)

@Serializable
internal data class Issue(val kind: String, val note: String)

@Serializable
internal data class RecurringIssue(val kind: String, val note: String, val chunkId: String, val count: Int, val lastSeen: Long)

@Serializable
internal data class ChunkLibrary(
    val chunks: List<Chunk> = emptyList(), val progress: Map<String, ReviewProgress> = emptyMap(),
    val issues: List<RecurringIssue> = emptyList(),
) {
    fun addNote(document: PhraseDocument, annotation: Annotation): ChunkLibrary {
        val phrase = annotation.quote.trim().replace(Regex("\\s+"), " ")
        require(phrase.isNotEmpty() && phrase.length <= 240) { "Cụm từ cần dài từ 1 đến 240 ký tự." }
        val prior = chunks.find { phraseKey(it.phrase) == phraseKey(phrase) }
        val sentences = BreakIterator.getSentenceInstance(Locale.ENGLISH).apply { setText(document.sourceText) }
        val start = sentences.preceding(annotation.start + 1).coerceAtLeast(annotation.start - 300).coerceAtLeast(0)
        val boundary = sentences.following(annotation.end - 1)
        val end = (if (boundary == BreakIterator.DONE) document.sourceText.length else boundary)
            .coerceAtMost(annotation.end + 300)
        val source = ChunkSource(document.id, annotation.id, document.title,
            document.sourceText.substring(start, end).trim(), annotation.start, annotation.end, annotation.meaning)
        val sources = prior?.sources.orEmpty()
        val sameLocation: (ChunkSource) -> Boolean = {
            it.documentId == source.documentId && it.start == source.start && it.end == source.end
        }
        val previousSource = sources.find(sameLocation)
        val context = prior?.context.orEmpty()
        val updated = Chunk(prior?.id ?: newId(), prior?.phrase ?: phrase,
            if (context.isBlank() || context == previousSource?.meaning?.take(500)) source.meaning.take(500) else context,
            listOf(source) + sources.filterNot(sameLocation))
        return copy(chunks = if (prior == null) chunks + updated else chunks.map { if (it.id == prior.id) updated else it })
    }

    fun remove(id: String) = copy(chunks = chunks.filterNot { it.id == id },
        progress = progress.filterKeys { !it.startsWith("$id:") }, issues = issues.filterNot { it.chunkId == id })

    fun record(task: PracticeTask, feedback: Feedback, now: Long = System.currentTimeMillis()): ChunkLibrary {
        val previous = progress[task.id]
        val correct = feedback.verdict == "correct"
        val repairedToday = correct && previous != null && previous.verdict != "correct" &&
            midnight(previous.reviewedAt, 1) > now
        val streak = if (correct && !repairedToday) (previous?.streak ?: 0) + 1 else 0
        val days = if (streak == 0) 1 else listOf(2, 4, 7, 14, 30)[streak.coerceAtMost(5) - 1]
        val next = if (correct && previous?.verdict == "correct" && dueAt(previous) > now) previous
            else ReviewProgress(feedback.verdict, now, midnight(now, days), streak)
        val issue = feedback.issue
        val updatedIssues = when {
            correct && task.focus != null -> issues.filterNot { it.chunkId == task.chunk.id && it.kind == task.focus.kind }
            correct || issue == null -> issues
            else -> {
                val existing = issues.find { it.chunkId == task.chunk.id && it.kind == issue.kind }
                issues.filterNot { it == existing } +
                    RecurringIssue(issue.kind, issue.note, task.chunk.id, (existing?.count ?: 0) + 1, now)
            }
        }
        return copy(progress = progress + (task.id to next), issues = updatedIssues)
    }
}

internal val modes = linkedMapOf("recall" to "Tự nhớ cụm từ", "translation" to "Dịch Việt → Anh", "speaking" to "Luyện nói")
internal fun phraseKey(text: String) = Normalizer.normalize(text, Normalizer.Form.NFC).trim()
    .replace(Regex("\\s+"), " ").replace('’', '\'').replace('‘', '\'').lowercase(Locale.ROOT)

internal fun parseChunks(input: String): List<Chunk> {
    val chunks = mutableListOf<Chunk>()
    val bullet = Regex("^[*•-]\\s+")
    for (raw in input.split(Regex("\\r\\n|[\\n\\r\\u2028\\u2029]"))) {
        val line = raw.trim()
        if (line.isEmpty()) continue
        val previous = chunks.lastOrNull()
        val body = line.replaceFirst(bullet, "").trim()
        if (previous != null && '+' in previous.phrase && bullet.containsMatchIn(line)) {
            chunks[chunks.lastIndex] = previous.copy(context = listOf(previous.context, body).filter(String::isNotBlank).joinToString("\n"))
        } else {
            val phrase = body.substringBefore('|').trim()
            if (phrase.isNotEmpty()) chunks += Chunk(newId(), phrase, body.substringAfter('|', "").trim())
        }
    }
    return chunks
}

private fun midnight(time: Long, days: Int): Long {
    val zone = ZoneId.systemDefault()
    return Instant.ofEpochMilli(time).atZone(zone).toLocalDate().plusDays(days.toLong()).atStartOfDay(zone).toInstant().toEpochMilli()
}

private fun dueAt(progress: ReviewProgress?) = progress?.let { it.dueAt ?: midnight(it.reviewedAt, 1) } ?: 0L

internal fun ChunkLibrary.dueTasks(now: Long = System.currentTimeMillis()) =
    chunks.flatMap { chunk -> modes.keys.map { PracticeTask(chunk, it) } }
        .filter { dueAt(progress[it.id]) <= now }
        .sortedWith(compareBy({ when (progress[it.id]?.verdict) { "correct" -> 1; null -> 2; else -> 0 } }, { dueAt(progress[it.id]) }))

internal fun dailyTasks(due: List<PracticeTask>): List<PracticeTask> {
    val chosen = mutableListOf<PracticeTask>()
    fun take(mode: String? = null, distinct: Boolean = false): Boolean {
        val task = due.firstOrNull { candidate ->
            (mode == null || mode == candidate.mode) && candidate !in chosen &&
                (!distinct || chosen.none { it.chunk.id == candidate.chunk.id })
        } ?: return false
        chosen += task
        return true
    }
    for (mode in listOf("recall", "recall", "recall", "translation", "translation", "speaking")) {
        if (!take(mode, true)) take(mode)
    }
    while (chosen.size < 6 && (take(distinct = true) || take())) Unit
    return chosen
}

internal data class PracticeTask(val chunk: Chunk, val mode: String, val focus: RecurringIssue? = null, val avoid: String? = null) {
    val id get() = "${chunk.id}:$mode"
    fun payload(question: String? = null) = TaskPayload(id, chunk.phrase, chunk.context, mode,
        chunk.sources.firstOrNull()?.sentence?.take(900)?.takeIf(String::isNotBlank), focus?.note, avoid, question)
}

@Serializable
internal data class TaskPayload(val id: String, val phrase: String, val context: String, val mode: String,
    val sourceExample: String? = null, val focus: String? = null, val avoid: String? = null, val question: String? = null)

@Serializable
internal data class Question(val id: String, val question: String, val example: String,
    val hints: List<String> = emptyList(), val glossary: List<Vocabulary> = emptyList())

@Serializable
internal data class Vocabulary(val term: String, val meaning: String)

@Serializable
internal data class Feedback(val verdict: String, val feedback: String, val natural: String,
    val glossary: List<Vocabulary> = emptyList(), val issue: Issue? = null,
    val transcript: String = "", val followUp: String = "")

@Serializable
internal data class VoiceClip(val mimeType: String, val data: String)

@Serializable
internal data class SpokenTurn(val question: String, val answer: String)
