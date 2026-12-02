package com.phrasenotes.android

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog

@Composable
internal fun DocumentLibrary(model: Workspace) {
    var title by rememberSaveable { mutableStateOf("") }
    var draft by rememberSaveable { mutableStateOf("") }
    var deleting by remember { mutableStateOf<PhraseDocument?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { it?.let(model::importDocument) }
    Screen {
        Heading("Tài liệu mới")
        Field(title, { title = it }, "Tên tài liệu")
        Field(draft, { draft = it }, "Văn bản tiếng Anh", lines = 5, limit = 30_000)
        Text(draft.length.toString() + " / 30.000 ký tự")
        Button(enabled = draft.isNotBlank() && !model.busy, onClick = { model.create(draft, title) }) {
            Text("Bắt đầu ghi chú")
        }
        HorizontalDivider()
        Heading("Tài liệu của bạn")
        Actions {
            OutlinedButton(enabled = !model.busy, onClick = { picker.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) }) {
                Text("Nhập JSON")
            }
            TextButton(enabled = !model.busy, onClick = model::refresh) { Text("Làm mới") }
        }
        if (model.documents.isEmpty()) Text("Chưa có tài liệu.")
        model.documents.forEach { item ->
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    TextButton(enabled = !model.busy, onClick = { model.run { model.navigate("documents", item) } }) {
                        Text(item.title)
                    }
                    Text(item.annotations.size.toString() + " vùng tô · " + item.updatedAt.take(10))
                    TextButton(enabled = !model.busy, onClick = { deleting = item }) { Text("Xóa") }
                }
            }
        }
    }
    deleting?.let { item ->
        Confirm("Xóa tài liệu “" + item.title + "”?", { deleting = null }) {
            deleting = null
            model.delete(item)
        }
    }
}

private data class SourceRange(val start: Int, val end: Int)
private data class SourceParagraph(val start: Int, val text: String)

private fun paragraphs(text: String): List<SourceParagraph> {
    val result = mutableListOf<SourceParagraph>()
    var start = 0
    for (gap in Regex("\n(?:[\t ]*\n)+").findAll(text)) {
        result += SourceParagraph(start, text.substring(start, gap.range.first))
        start = gap.range.last + 1
    }
    result += SourceParagraph(start, text.substring(start))
    return result
}

private fun color(value: String?, fallback: Color = Color.Transparent): Color =
    value?.takeIf(hexColor::matches)?.let { Color(android.graphics.Color.parseColor(it)) } ?: fallback

@Composable
internal fun DocumentScreen(model: Workspace, item: PhraseDocument) {
    var selection by remember { mutableStateOf<SourceRange?>(null) }
    var activeColor by remember { mutableStateOf(palette.first()) }
    var editing by remember { mutableStateOf<String?>(null) }
    var hidden by rememberSaveable { mutableStateOf(false) }
    var flash by rememberSaveable { mutableStateOf(false) }
    var choose by remember { mutableStateOf(false) }
    var copy by remember { mutableStateOf(false) }
    var translation by rememberSaveable { mutableStateOf(false) }
    var filter by rememberSaveable { mutableStateOf("all") }
    var query by rememberSaveable { mutableStateOf("") }
    var focus by remember(model.target) { mutableStateOf(model.target?.let { SourceRange(it.start, it.end) }) }
    var undo by remember { mutableStateOf<Annotation?>(null) }
    val audio = rememberAudio()
    val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) {
        it?.let { uri -> model.exportDocument(uri, item) }
    }
    fun add(edit: Boolean, shade: String) {
        val range = selection ?: return
        val existing = item.annotations.find { it.start == range.start && it.end == range.end }
        if (existing != null) {
            editing = existing.id
            if (!edit && existing.color != shade) {
                model.edit { it.copy(annotations = it.annotations.map { a -> if (a.id == existing.id) a.copy(color = shade) else a }) }
            }
        } else {
            val a = Annotation(newId(), range.start, range.end, item.sourceText.substring(range.start, range.end), shade, emptyMap())
            model.edit { it.copy(annotations = it.annotations + a) }
            if (edit) editing = a.id
        }
        selection = null
    }

    LaunchedEffect(undo) { if (undo != null) { kotlinx.coroutines.delay(5000); undo = null } }
    if (flash) {
        BackHandler { flash = false }
        Flashcards(item.annotations.filter { it.meaning.isNotBlank() }.sortedBy { it.start }, audio) { flash = false }
        return
    }

    Screen {
        Field(item.title, { title -> model.edit { it.copy(title = title) } }, "Tên tài liệu")
        Text(when {
            model.saveError is Conflict -> "Xung đột"
            model.saveError != null -> "Lỗi lưu"
            model.dirty -> "Đang lưu…"
            else -> "Đã lưu"
        })
        if (model.saveError != null) {
            Problem(model.saveError?.message.orEmpty())
            Actions {
                if (model.saveError is Conflict) TextButton(enabled = !model.busy, onClick = model::copyDraft) { Text("Lưu thành bản sao") }
                else TextButton(enabled = !model.busy, onClick = { model.run { model.flush() } }) { Text("Thử lưu lại") }
                TextButton(enabled = !model.busy, onClick = model::reloadDocument) { Text("Tải bản đã lưu") }
            }
        }
        Actions {
            OutlinedButton(enabled = !model.busy, onClick = { model.run { model.navigate("shadowing") } }) { Text("Luyện shadowing") }
            OutlinedButton(onClick = { flash = true }) { Text("Flashcard") }
            TextButton(enabled = !model.busy, onClick = { copy = true }) { Text("Sao chép để sửa văn bản") }
            TextButton(enabled = !model.busy, onClick = { exporter.launch("phrase-notes.json") }) { Text("Xuất JSON") }
            TextButton(enabled = !model.busy, onClick = model::review) { Text("Đánh giá với Gemini") }
        }
        Actions {
            TextButton(onClick = { choose = true }) { Text("Tìm và chọn cụm") }
            TextButton(onClick = { hidden = !hidden }) { Text(if (hidden) "Hiện ghi chú" else "Ẩn ghi chú") }
            TextButton(onClick = {
                val wide = item.spacing != "wide"
                model.edit { it.copy(spacing = if (wide) "wide" else "normal", lineSpacing = if (wide) 112.0 else 68.0,
                    wordSpacing = if (wide) 0.14 else 0.08) }
            }) { Text(if (item.spacing == "wide") "Khoảng cách rộng" else "Khoảng cách thường") }
        }
        val lineSpacing = item.lineSpacing ?: if (item.spacing == "wide") 112.0 else 68.0
        val wordSpacing = item.wordSpacing ?: if (item.spacing == "wide") 0.14 else 0.08
        Text("Khoảng cách dòng")
        Slider(lineSpacing.toFloat(), { v -> model.edit { it.copy(lineSpacing = v.toDouble()) } }, valueRange = 48f..160f, steps = 27)
        Text("Khoảng cách từ")
        Slider(wordSpacing.toFloat(), { v -> model.edit { it.copy(wordSpacing = v.toDouble()) } }, valueRange = 0f..0.5f, steps = 24)
        ShadePicker(activeColor) { activeColor = it }
        val selected = selection
        if (selected != null) {
            Text("“" + item.sourceText.substring(selected.start, selected.end) + "”")
            Actions {
                Button(onClick = { add(true, activeColor) }) { Text("Thêm ghi chú") }
                TextButton(onClick = { add(false, activeColor) }) { Text("Tô màu") }
                TextButton(onClick = { audio.speak(item.sourceText.substring(selected.start, selected.end)) }) { Text("Nghe") }
            }
        }
        Problem(audio.error)
        Heading("Văn bản gốc")
        val parts = remember(item.sourceText) { paragraphs(item.sourceText) }
        parts.forEach { paragraph ->
            key(paragraph.start) {
                ReadingParagraph(paragraph, item.annotations, lineSpacing, wordSpacing, hidden,
                    selection ?: focus, select = { selection = it; if (it != null) focus = null }, open = { editing = it })
            }
        }
        HorizontalDivider()
        Actions {
            FilterChip(!translation, { translation = false }, label = { Text("Ghi chú") })
            FilterChip(translation, { translation = true }, label = { Text("Bản dịch") })
        }
        if (translation) {
            Field(item.translationText, { value -> model.edit { it.copy(translationText = value) } }, "Bản dịch tiếng Việt", lines = 5)
        } else if (!hidden) {
            Field(query, { query = it }, "Tìm ghi chú")
            Choice(filter, mapOf("all" to "Tất cả", "empty" to "Chưa có nghĩa", "review" to "Cần xem lại"), "Lọc") { filter = it }
            val notes = item.annotations.sortedBy { it.start }.filter { a ->
                (query.isBlank() || a.quote.contains(query, true) || a.meaning.contains(query, true)) && when (filter) {
                    "empty" -> a.meaning.isBlank()
                    "review" -> a.currentReview?.let { it.status != "correct" } == true
                    else -> true
                }
            }
            if (notes.isEmpty()) Text("Không có ghi chú phù hợp.")
            notes.forEach { a ->
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(12.dp)) {
                        Text(a.quote, style = MaterialTheme.typography.titleMedium)
                        a.notes.forEach { (position, note) -> Text(placements[position].orEmpty() + " · " + note.text) }
                        a.extraNotes.forEach { note -> Text(placements[note.placement].orEmpty() + " · " + note.text) }
                        a.currentReview?.let { Text("Gemini · " + it.feedback) }
                        Actions {
                            TextButton(onClick = { selection = null; focus = SourceRange(a.start, a.end) }) { Text("Về đoạn gốc") }
                            TextButton(onClick = { editing = a.id }) { Text("Sửa") }
                            TextButton(enabled = !model.busy, onClick = { model.addAnnotation(item, a) }) { Text("Thêm vào ôn") }
                        }
                    }
                }
            }
        } else Text("Ghi chú đang được ẩn.")
        undo?.let { removed ->
            TextButton(onClick = {
                model.edit { it.copy(annotations = it.annotations.filterNot { a -> a.id == removed.id } + removed) }
                undo = null
            }) { Text("Hoàn tác xóa") }
        }
    }
    if (choose) SearchDialog(item.sourceText, close = { choose = false }, pick = {
        selection = it
        focus = null
        choose = false
    })
    if (copy) {
        var source by remember { mutableStateOf(item.sourceText) }
        var title by remember { mutableStateOf(item.title + " (bản sao)") }
        AlertDialog(onDismissRequest = { copy = false }, title = { Text("Sao chép văn bản") }, text = {
            Column {
                Field(title, { title = it }, "Tên tài liệu mới")
                Field(source, { source = it }, "Văn bản tiếng Anh", lines = 5, limit = 30_000)
            }
        }, confirmButton = {
            TextButton(enabled = source.isNotBlank() && !model.busy, onClick = { copy = false; model.create(source, title) }) { Text("Tạo bản sao") }
        }, dismissButton = { TextButton(onClick = { copy = false }) { Text("Hủy") } })
    }
    item.annotations.find { it.id == editing }?.let { a ->
        NoteDialog(a, audio, close = { editing = null }, save = { note ->
            model.edit { it.copy(annotations = it.annotations.map { old -> if (old.id == a.id) note else old }) }
        }, remove = {
            undo = a
            model.edit { it.copy(annotations = it.annotations.filterNot { old -> old.id == a.id }) }
            editing = null
        }, practice = { model.addAnnotation(item, a) })
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ReadingParagraph(paragraph: SourceParagraph, annotations: List<Annotation>, lineSpacing: Double, wordSpacing: Double,
    hidden: Boolean, focused: SourceRange?, select: (SourceRange?) -> Unit, open: (String) -> Unit) {
    val marks = annotations.filter { it.start >= paragraph.start && it.end <= paragraph.start + paragraph.text.length }
    val requester = remember { BringIntoViewRequester() }
    val inParagraph = focused?.takeIf { it.start >= paragraph.start && it.end <= paragraph.start + paragraph.text.length }
    val display = remember(paragraph, marks, inParagraph, wordSpacing) {
        buildAnnotatedString {
            append(paragraph.text)
            marks.forEach { a ->
                addStyle(SpanStyle(color = Color(0xFF18231E), background = color(a.color)), a.start - paragraph.start, a.end - paragraph.start)
            }
            if (inParagraph != null) addStyle(SpanStyle(color = Color(0xFF18231E), background = Color(0xFFA0DAF5)),
                inParagraph.start - paragraph.start, inParagraph.end - paragraph.start)
            if (wordSpacing > 0) paragraph.text.forEachIndexed { index, char ->
                if (char == ' ') addStyle(SpanStyle(letterSpacing = wordSpacing.toFloat().em), index, index + 1)
            }
        }
    }
    var localSelection by remember(paragraph) { mutableStateOf(TextRange.Zero) }
    LaunchedEffect(inParagraph) {
        if (inParagraph != null && localSelection.collapsed) requester.bringIntoView()
        if (inParagraph == null) localSelection = TextRange.Zero
    }
    Card(Modifier.fillMaxWidth().bringIntoViewRequester(requester)) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!hidden) InlineNotes(marks, "above", open)
            val reading: @Composable (Modifier) -> Unit = { modifier ->
                BasicTextField(
                    value = TextFieldValue(display, localSelection),
                    onValueChange = { value ->
                        localSelection = value.selection
                        val start = value.selection.min
                        val end = value.selection.max
                        if (start != end) {
                            val selected = paragraph.text.substring(start, end)
                            val trimmed = selected.trim()
                            if (trimmed.isNotEmpty()) {
                                val from = paragraph.start + start + selected.indexOf(trimmed)
                                select(SourceRange(from, from + trimmed.length))
                            }
                        }
                    },
                    modifier = modifier,
                    readOnly = true,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface,
                        lineHeight = (lineSpacing * 0.55).sp, fontSize = 18.sp),
                )
            }
            val hasSideNotes = !hidden && marks.any { a -> "right" in a.notes || a.extraNotes.any { it.placement == "right" } }
            if (hasSideNotes) {
                BoxWithConstraints(Modifier.fillMaxWidth()) {
                    if (maxWidth >= 480.dp) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            reading(Modifier.weight(3f))
                            Column(Modifier.weight(2f)) { InlineNotes(marks, "right", open) }
                        }
                    } else {
                        Column {
                            reading(Modifier.fillMaxWidth())
                            InlineNotes(marks, "right", open)
                        }
                    }
                }
            } else reading(Modifier.fillMaxWidth())
            if (!hidden) InlineNotes(marks, "below", open)
            if (marks.isNotEmpty() && !hidden) Actions {
                marks.filter { it.notes.isEmpty() && it.extraNotes.isEmpty() }.forEach { a ->
                    TextButton(onClick = { open(a.id) }) { Text(a.quote.take(80)) }
                }
            }
        }
    }
}

@Composable
private fun InlineNotes(marks: List<Annotation>, position: String, open: (String) -> Unit) {
    for (a in marks.sortedBy { it.start }) {
        val notes = listOfNotNull(a.notes[position]) + a.extraNotes.filter { it.placement == position }.map { Note(it.text, it.color) }
        notes.forEach { note ->
            Text(a.quote.take(80) + " · " + note.text,
                Modifier.fillMaxWidth().clickable { open(a.id) }.background(color(note.color)).padding(4.dp),
                color = if (hexColor.matches(note.color.orEmpty())) Color(0xFF18231E) else MaterialTheme.colorScheme.onSurface,
                style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun SearchDialog(source: String, close: () -> Unit, pick: (SourceRange) -> Unit) {
    var query by remember { mutableStateOf("") }
    val matches = remember(query, source) {
        if (query.isBlank()) emptyList() else Regex(Regex.escape(query), RegexOption.IGNORE_CASE)
            .findAll(source).take(100).map { SourceRange(it.range.first, it.range.last + 1) }.toList()
    }
    AlertDialog(onDismissRequest = close, title = { Text("Chọn cụm từ") }, text = {
        Column {
            Field(query, { query = it }, "Tìm trong tài liệu")
            Column(Modifier.heightIn(max = 320.dp).verticalScroll(rememberScrollState())) {
                matches.forEach { range ->
                    val start = maxOf(0, range.start - 22)
                    val end = minOf(source.length, range.end + 22)
                    TextButton(onClick = { pick(range) }) { Text(source.substring(start, end)) }
                }
            }
        }
    }, confirmButton = { TextButton(onClick = close) { Text("Đóng") } })
}

@Composable
private fun ShadePicker(value: String, updated: (String) -> Unit) {
    var custom by remember { mutableStateOf(false) }
    Actions {
        palette.forEach { shade ->
            FilledTonalButton(onClick = { updated(shade) }, colors = ButtonDefaults.filledTonalButtonColors(
                containerColor = color(shade), contentColor = Color(0xFF18231E)),
                contentPadding = PaddingValues(horizontal = 12.dp)) {
                Text(if (value == shade) "✓" else "●", modifier = Modifier.width(16.dp))
            }
        }
        TextButton(onClick = { custom = !custom }) { Text("Màu tùy chỉnh") }
    }
    if (custom) Field(value, updated, "Màu #RRGGBB", limit = 7)
}

@Composable
private fun NoteDialog(annotation: Annotation, audio: AudioSession, close: () -> Unit,
    save: (Annotation) -> Unit, remove: () -> Unit, practice: () -> Unit) {
    var draft by remember(annotation.id) { mutableStateOf(annotation) }
    var position by remember { mutableStateOf(annotation.notes.keys.firstOrNull() ?: annotation.extraNotes.firstOrNull()?.placement ?: "above") }
    var extra by remember { mutableStateOf<String?>(annotation.extraNotes.firstOrNull { annotation.notes.isEmpty() }?.id) }
    var delete by remember { mutableStateOf(false) }
    val note = if (extra == null) draft.notes[position] else draft.extraNotes.find { it.id == extra }?.let { Note(it.text, it.color) }
    var content by remember(position, extra) { mutableStateOf(note?.text.orEmpty()) }
    var shade by remember(position, extra) { mutableStateOf(note?.color ?: palette[1]) }
    val valid = hexColor.matches(draft.color) && hexColor.matches(shade)
    fun persistNote() {
        val id = extra
        draft = if (id == null) draft.copy(notes = draft.notes + (position to Note(content, shade)))
            else draft.copy(extraNotes = draft.extraNotes.filterNot { it.id == id } + ExtraNote(id, position, content, shade))
        save(draft)
        close()
    }
    Dialog(onDismissRequest = close) {
        Surface(shape = MaterialTheme.shapes.large) {
            Column(Modifier.heightIn(max = 650.dp).verticalScroll(rememberScrollState()).padding(18.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Heading(annotation.quote)
                annotation.currentReview?.let { Text("Gemini · " + it.feedback) }
                TextButton(onClick = { audio.speak(annotation.quote) }) { Text("Nghe phát âm") }
                Problem(audio.error)
                Choice(position, placements, "Vị trí") { position = it; extra = null }
                Actions {
                    TextButton(onClick = { extra = null }) { Text("Ghi chú chính") }
                    TextButton(enabled = draft.extraNotes.size < 100, onClick = { extra = newId() }) { Text("Thêm ghi chú phụ") }
                }
                draft.extraNotes.forEach { entry ->
                    TextButton(onClick = { position = entry.placement; extra = entry.id }) { Text(entry.text.take(55)) }
                }
                Field(content, { content = it }, "Nghĩa hoặc ghi chú", lines = 3, limit = 500)
                Field(shade, { shade = it }, "Màu ghi chú #RRGGBB", limit = 7)
                Field(draft.color, { draft = draft.copy(color = it) }, "Màu tô #RRGGBB", limit = 7)
                Actions {
                    Button(enabled = valid && content.isNotBlank(), onClick = ::persistNote) { Text("Lưu") }
                    TextButton(enabled = hexColor.matches(draft.color) && draft.color != annotation.color, onClick = {
                        save(draft)
                        close()
                    }) { Text("Lưu màu tô") }
                    TextButton(onClick = practice) { Text("Thêm vào ôn") }
                    TextButton(enabled = note != null && hexColor.matches(draft.color), onClick = {
                        val id = extra
                        val next = if (id == null) draft.copy(notes = draft.notes - position)
                            else draft.copy(extraNotes = draft.extraNotes.filterNot { it.id == id })
                        save(next)
                        close()
                    }) { Text("Xóa ghi chú") }
                    TextButton(onClick = { delete = true }) { Text("Xóa vùng tô") }
                    TextButton(onClick = close) { Text("Đóng") }
                }
            }
        }
    }
    if (delete) Confirm("Xóa vùng tô và ghi chú?", { delete = false }, remove)
}

@Composable
private fun Flashcards(cards: List<Annotation>, audio: AudioSession, close: () -> Unit) {
    var queue by remember { mutableStateOf(cards) }
    var index by rememberSaveable { mutableIntStateOf(0) }
    var visible by rememberSaveable { mutableStateOf(false) }
    var again by remember { mutableStateOf(emptyList<Annotation>()) }
    Screen {
        Actions { TextButton(onClick = close) { Text("Về tài liệu") } }
        Heading("Flashcard")
        val card = queue.getOrNull(index)
        when {
            cards.isEmpty() -> Text("Thêm nghĩa cho một vùng tô để bắt đầu.")
            card == null -> {
                Text("Đã nhớ " + (queue.size - again.size) + " · Ôn lại " + again.size)
                Button(enabled = again.isNotEmpty(), onClick = { queue = again; again = emptyList(); index = 0; visible = false }) {
                    Text("Ôn lại các thẻ chưa nhớ")
                }
            }
            else -> {
                Text((index + 1).toString() + " / " + queue.size)
                Card(onClick = { visible = !visible }, modifier = Modifier.fillMaxWidth().heightIn(min = 140.dp)) {
                    Column(Modifier.padding(22.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Heading(if (visible) card.meaning else card.quote)
                        Text(if (visible) "Chạm để xem cụm từ" else "Chạm để lật thẻ")
                    }
                }
                Actions {
                    TextButton(onClick = { audio.speak(card.quote) }) { Text("Nghe cụm từ") }
                    OutlinedButton(enabled = visible, onClick = { again = again + card; index++; visible = false }) { Text("Ôn lại") }
                    Button(enabled = visible, onClick = { index++; visible = false }) { Text("Đã nhớ") }
                }
            }
        }
        Problem(audio.error)
    }
}
