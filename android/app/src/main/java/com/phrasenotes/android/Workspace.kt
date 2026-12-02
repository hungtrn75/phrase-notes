package com.phrasenotes.android

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.*
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.google.firebase.auth.FirebaseUser
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import java.io.InputStream

internal class Workspace(context: Context, user: FirebaseUser) : ViewModel() {
    private val device = DeviceStore(context.applicationContext, user.uid)
    private val content = context.applicationContext.contentResolver
    val cloud = Cloud(user.uid)
    val api = GeminiApi(user)
    var error by mutableStateOf("")
    var notice by mutableStateOf("")
    var section by mutableStateOf("documents")
        private set
    var documents by mutableStateOf(emptyList<PhraseDocument>())
        private set
    var document by mutableStateOf<PhraseDocument?>(null)
        private set
    var target by mutableStateOf<ChunkSource?>(null)
        private set
    var settings by mutableStateOf(read(GeminiSettings()) { device.settings() })
        private set
    var library by mutableStateOf(read(ChunkLibrary()) { device.library() })
        private set
    var busy by mutableStateOf(false)
        private set
    var saving by mutableStateOf(false)
        private set
    var dirty by mutableStateOf(false)
        private set
    var saveError by mutableStateOf<Exception?>(null)
        private set
    private val lock = Mutex()
    private var debounce: Job? = null

    init {
        document = read<PhraseDocument?>(null) { device.draft() }
        dirty = document != null
        refresh()
        if (dirty) schedule()
    }

    private fun <T> read(default: T, block: () -> T): T = try {
        block()
    } catch (_: Exception) {
        error = "Không thể đọc dữ liệu đã lưu trên thiết bị."
        default
    }

    fun run(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = ""
        notice = ""
        viewModelScope.launch {
            try {
                block()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                error = failure.message ?: "Có lỗi xảy ra. Hãy thử lại."
            } finally {
                busy = false
            }
        }
    }

    fun refresh() = run { documents = cloud.documents() }

    fun edit(transform: (PhraseDocument) -> PhraseDocument) {
        val old = document ?: return
        try {
            val next = transform(old)
            if (old == next) return
            next.validate()
            device.saveDraft(next)
            document = next
            dirty = true
            if (saveError == null) schedule()
        } catch (failure: Exception) {
            error = failure.message ?: "Không lưu được bản nháp."
        }
    }

    private fun schedule() {
        debounce?.cancel()
        debounce = viewModelScope.launch {
            delay(350)
            debounce = null
            flush()
        }
    }

    suspend fun flush(): Boolean {
        debounce?.cancel()
        debounce = null
        return lock.withLock {
            if (!dirty) return@withLock true
            saving = true
            try {
                while (dirty) {
                    val snapshot = document ?: return@withLock false
                    val saved = cloud.save(snapshot)
                    val latest = document ?: snapshot
                    replaceInList(saved)
                    if (snapshot == latest) {
                        document = saved
                        device.clearDraft()
                        dirty = false
                    } else {
                        val updated = latest.copy(revision = saved.revision, updatedAt = saved.updatedAt)
                        document = updated
                        device.saveDraft(updated)
                    }
                }
                saveError = null
                true
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                saveError = if (generateSequence<Throwable>(failure) { it.cause }.any { it is Conflict }) Conflict() else failure
                false
            } finally {
                saving = false
            }
        }
    }

    private fun replaceInList(item: PhraseDocument) {
        documents = (documents.filterNot { it.id == item.id } + item).sortedByDescending { it.updatedAt }
    }

    suspend fun navigate(view: String, item: PhraseDocument? = null, source: ChunkSource? = null) {
        if (saveError != null || !flush()) return
        section = view
        if (view != "shadowing") document = item?.let { selected -> documents.find { it.id == selected.id } ?: selected }
        target = source
    }

    fun openSource(source: ChunkSource) = run {
        val item = cloud.document(source.documentId) ?: error("Không tìm thấy tài liệu gốc.")
        replaceInList(item)
        navigate("documents", item, source)
    }

    fun create(source: String, title: String) = run {
        if (!flush()) return@run
        storeNew(PhraseDocument.create(source, title))
    }

    private suspend fun storeNew(item: PhraseDocument) {
        val saved = cloud.save(item)
        replaceInList(saved)
        device.clearDraft()
        document = saved
        section = "documents"
        target = null
        dirty = false
        saveError = null
    }

    fun copyDraft() = run {
        lock.withLock {
            val item = document ?: return@withLock
            storeNew(item.copy(id = newId(), revision = 0, title = item.title + " (bản sao)"))
        }
    }

    fun reloadDocument() = run {
        lock.withLock {
            val item = document ?: return@withLock
            val latest = cloud.document(item.id)
            device.clearDraft()
            document = latest
            if (latest != null) replaceInList(latest) else documents = documents.filterNot { it.id == item.id }
            dirty = false
            saveError = null
        }
    }

    fun delete(item: PhraseDocument) = run {
        cloud.deleteDocument(item.id)
        documents = documents.filterNot { it.id == item.id }
    }

    fun importDocument(uri: Uri) = run {
        val imported = withContext(Dispatchers.IO) {
            val value = content.openInputStream(uri)?.use { it.readLimited() } ?: error("Không mở được tệp JSON.")
            codec.decodeFromString<PhraseDocument>(value.decodeToString()).also { it.validate() }
        }
        if (flush()) storeNew(imported.copy(id = newId(), revision = 0))
    }

    fun exportDocument(uri: Uri, snapshot: PhraseDocument) = run {
        withContext(Dispatchers.IO) {
            val stream = content.openOutputStream(uri, "wt") ?: error("Không ghi được tệp JSON.")
            stream.use { it.write(codec.encodeToString(snapshot).encodeToByteArray()) }
        }
        notice = "Đã xuất tài liệu JSON."
    }

    fun review() = run {
        val item = document ?: return@run
        val results = api.review(item, settings.activeKey).annotations.associateBy { it.id }
        edit { current ->
            current.copy(annotations = current.annotations.map { note ->
                val reviewed = results[note.id]
                if (reviewed != null && reviewed.meaning == note.meaning) note.copy(review = reviewed.review) else note
            })
        }
    }

    fun updateSettings(next: GeminiSettings): Boolean = try {
        device.saveSettings(next)
        settings = next
        true
    } catch (failure: Exception) {
        error = failure.message ?: "Không lưu được cài đặt."
        false
    }

    fun saveLibrary(next: ChunkLibrary) {
        device.saveLibrary(next)
        library = next
    }

    fun addAnnotation(item: PhraseDocument, annotation: Annotation) = run {
        saveLibrary(library.addNote(item, annotation))
        notice = "Đã thêm cụm vào thư viện ôn."
    }
}

private fun InputStream.readLimited(): ByteArray {
    val limit = 8 * 1024 * 1024
    val output = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        val size = read(buffer)
        if (size < 0) return output.toByteArray()
        require(output.size() + size <= limit) { "Tệp JSON vượt quá 8 MB." }
        output.write(buffer, 0, size)
    }
}
