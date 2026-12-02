package com.phrasenotes.android

import android.content.Context
import android.util.Base64
import com.google.firebase.auth.FirebaseUser
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.storage.FirebaseStorage
import com.google.firebase.storage.StorageMetadata
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response

internal class Conflict : IllegalStateException("Tài liệu đã thay đổi trên thiết bị khác.")

private fun Any?.asJson(): JsonElement = when (this) {
    null -> JsonNull
    is Boolean -> JsonPrimitive(this)
    is Number -> JsonPrimitive(this)
    is String -> JsonPrimitive(this)
    is Map<*, *> -> JsonObject(entries.associate { it.key.toString() to it.value.asJson() })
    is List<*> -> JsonArray(map { it.asJson() })
    else -> error("Kiểu dữ liệu Firebase không được hỗ trợ.")
}

private fun JsonElement.firestoreValue(): Any? = when (this) {
    JsonNull -> null
    is JsonArray -> map { it.firestoreValue() }
    is JsonObject -> firestoreMap()
    is JsonPrimitive -> if (isString) content else booleanOrNull ?: longOrNull ?: doubleOrNull
}

private fun JsonObject.firestoreMap(): Map<String, Any> =
    entries.mapNotNull { (key, value) -> value.firestoreValue()?.let { key to it } }.toMap()

private inline fun <reified T> firebaseMap(value: T) = codec.encodeToJsonElement(value).jsonObject.firestoreMap()

internal class Cloud(private val uid: String) {
    private val db = FirebaseFirestore.getInstance()
    private val user = db.collection("users").document(uid)
    private val documents = user.collection("documents")
    private val lessons = user.collection("shadowing")
    private val storage get() = FirebaseStorage.getInstance()

    suspend fun documents(): List<PhraseDocument> = documents.get().await().documents
        .map { codec.decodeFromJsonElement<PhraseDocument>(it.data.asJson()) }.sortedByDescending { it.updatedAt }

    suspend fun document(id: String): PhraseDocument? =
        documents.document(id).get(com.google.firebase.firestore.Source.SERVER).await().data
            ?.let { codec.decodeFromJsonElement<PhraseDocument>(it.asJson()) }

    suspend fun save(document: PhraseDocument): PhraseDocument {
        document.validate()
        val ref = documents.document(document.id)
        return db.runTransaction { tx ->
            val old = tx.get(ref)
            val revision = if (old.exists()) old.getLong("revision")?.toInt() else 0
            if (revision != document.revision) throw Conflict()
            val next = document.copy(revision = document.revision + 1, updatedAt = nowIso())
            tx.set(ref, firebaseMap(next))
            next
        }.await()
    }

    suspend fun deleteDocument(id: String) { documents.document(id).delete().await() }

    suspend fun lessons(documentId: String): List<Lesson> =
        lessons.whereEqualTo("documentId", documentId).get().await().documents
            .map { codec.decodeFromJsonElement<Lesson>(it.data.asJson()) }.sortedByDescending { it.createdAt }

    suspend fun createLesson(document: PhraseDocument, lines: List<ShadowLine>, bytes: ByteArray): Lesson {
        val id = newId()
        val path = "users/$uid/shadowing/$id/full.wav"
        val lesson = Lesson(id, document.id, document.title, lines, nowIso(), path, lines.last().end, true)
        val file = storage.reference.child(path)
        file.putBytes(bytes, StorageMetadata.Builder().setContentType("audio/wav").build()).await()
        try {
            lessons.document(id).set(firebaseMap(lesson)).await()
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            try {
                file.delete().await()
            } catch (cleanup: Exception) {
                if (cleanup is CancellationException) throw cleanup
                failure.addSuppressed(cleanup)
            }
            throw failure
        }
        return lesson
    }

    suspend fun updateLines(lesson: Lesson, update: (List<ShadowLine>) -> List<ShadowLine>): Lesson {
        val ref = lessons.document(lesson.id)
        return db.runTransaction { tx ->
            val data = tx.get(ref).data ?: error("Không tìm thấy bài shadowing.")
            val current = codec.decodeFromJsonElement<Lesson>(data.asJson())
            val next = current.copy(lines = update(current.lines))
            tx.update(ref, "lines", firebaseMap(next).getValue("lines"))
            next
        }.await()
    }

    suspend fun removeLesson(lesson: Lesson): Boolean {
        lessons.document(lesson.id).delete().await()
        val prefix = "users/$uid/shadowing/"+lesson.id+"/"
        var cleaned = true
        for (path in (listOf(lesson.audioPath) + lesson.lines.map { it.audioPath }).filterNotNull().distinct()) {
            if (!path.startsWith(prefix)) continue
            try {
                storage.reference.child(path).delete().await()
            } catch (e: com.google.firebase.storage.StorageException) {
                if (e.errorCode != com.google.firebase.storage.StorageException.ERROR_OBJECT_NOT_FOUND) cleaned = false
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                cleaned = false
            }
        }
        return cleaned
    }

    suspend fun audioUrl(path: String): String {
        require(path.startsWith("users/$uid/shadowing/")) { "Đường dẫn audio không hợp lệ." }
        return storage.reference.child(path).downloadUrl.await().toString()
    }
}

internal class DeviceStore(context: Context, uid: String) {
    private val prefs = context.getSharedPreferences("phrase-notes-$uid", Context.MODE_PRIVATE)
    private inline fun <reified T> read(key: String): T? = prefs.getString(key, null)?.let { codec.decodeFromString<T>(it) }
    private inline fun <reified T> write(key: String, value: T) {
        check(prefs.edit().putString(key, codec.encodeToString(value)).commit()) { "Không thể lưu dữ liệu trên thiết bị." }
    }

    fun settings() = read<GeminiSettings>("settings") ?: GeminiSettings()
    fun saveSettings(value: GeminiSettings) = write("settings", value)
    fun library() = read<ChunkLibrary>("chunks") ?: ChunkLibrary()
    fun saveLibrary(value: ChunkLibrary) = write("chunks", value)
    fun draft() = read<PhraseDocument>("draft")
    fun saveDraft(value: PhraseDocument) = write("draft", value)
    fun clearDraft() = check(prefs.edit().remove("draft").commit()) { "Không thể cập nhật bản nháp trên thiết bị." }
}

internal class GeminiApi(private val user: FirebaseUser) {
    private companion object {
        val http = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .readTimeout(90, TimeUnit.SECONDS).callTimeout(120, TimeUnit.SECONDS).build()
        val jsonMedia = "application/json; charset=utf-8".toMediaType()
    }

    private suspend fun request(endpoint: String, key: String, payload: JsonObject, progress: ((String) -> Unit)? = null): JsonObject {
        val origin = BuildConfig.API_ORIGIN.trimEnd('/')
        check(origin.isNotBlank()) { "Chưa cấu hình địa chỉ API của PhraseNotes." }
        val token = user.getIdToken(false).await().token ?: error("Hãy đăng nhập lại.")
        val request = Request.Builder().url("$origin/api/$endpoint")
            .header("Authorization", "Bearer $token")
            .post(payload.toString().toRequestBody(jsonMedia))
            .apply { if (key.isNotBlank()) header("x-gemini-api-key", key) }.build()
        return suspendCancellableCoroutine { continuation ->
            val call = http.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    continuation.resumeWithException(IOException("Không kết nối được API PhraseNotes.", e))
                }

                override fun onResponse(call: Call, response: Response) {
                    val result = try {
                        response.use { readResponse(it, progress) }
                    } catch (failure: Exception) {
                        continuation.resumeWithException(failure)
                        return
                    }
                    continuation.resume(result)
                }
            })
        }
    }

    private fun readResponse(response: Response, progress: ((String) -> Unit)?): JsonObject {
        val body = response.body ?: error("Không nhận được dữ liệu từ máy chủ.")
        if (!response.isSuccessful) {
            val message = runCatching { codec.parseToJsonElement(body.string()).jsonObject.string("error") }.getOrNull()
            error(message ?: "Máy chủ trả mã HTTP "+response.code+".")
        }
        if (progress == null) return codec.parseToJsonElement(body.string()).jsonObject
        var result: JsonObject? = null
        body.charStream().buffered().forEachLine { line ->
            if (line.isNotBlank()) {
                val event = codec.parseToJsonElement(line).jsonObject
                when (event.string("type")) {
                    "progress" -> event.string("message")?.let(progress)
                    "error" -> error(event.string("message") ?: "Không thể tạo bài shadowing.")
                    "result" -> result = event.getValue("result").jsonObject
                }
            }
        }
        return result ?: error("Kết nối kết thúc trước khi nhận đủ bài dịch.")
    }

    suspend fun check(key: String): String =
        request("gemini-check", key, buildJsonObject {}).string("model").orEmpty()

    suspend fun review(document: PhraseDocument, key: String): PhraseDocument {
        require(document.annotations.size in 1..100) { "Hãy chọn từ 1 đến 100 vùng tô để đánh giá." }
        val result = request("review", key, buildJsonObject {
            put("sourceText", document.sourceText)
            putJsonArray("items") {
                document.annotations.forEach { a ->
                    addJsonObject { put("id", a.id); put("quote", a.quote); put("meaning", a.meaning) }
                }
            }
        })
        val byId = result.getValue("results").jsonArray.associate { it.jsonObject.string("id") to it.jsonObject }
        return document.copy(annotations = document.annotations.map { a ->
            val item = byId.getValue(a.id)
            a.copy(review = Review(item.getValue("status").jsonPrimitive.content, item.getValue("feedback").jsonPrimitive.content, a.meaning))
        })
    }

    suspend fun shadowing(source: String, key: String, progress: (String) -> Unit): List<ShadowLine> {
        val result = request("shadowing", key, buildJsonObject { put("sourceText", source) }, progress)
        return codec.decodeFromJsonElement(result.getValue("lines"))
    }

    suspend fun audio(source: String, key: String): ByteArray {
        val result = request("shadowing-audio", key, buildJsonObject { put("text", source) })
        return withContext(Dispatchers.Default) { Base64.decode(result.getValue("audio").jsonPrimitive.content, Base64.DEFAULT) }
    }

    suspend fun ipa(lines: List<ShadowLine>, key: String): List<ShadowLine> {
        val result = request("shadowing-ipa", key, buildJsonObject {
            putJsonArray("lines") { lines.forEach { add(it.en) } }
        })
        val ipa = result.getValue("ipas").jsonArray
        val marked = result.getValue("markings").jsonArray
        val notes = result.getValue("notes").jsonArray
        require(listOf(ipa, marked, notes).all { it.size == lines.size }) { "Phiên âm không đầy đủ." }
        return lines.mapIndexed { index, line ->
            line.copy(ipa = ipa[index].jsonPrimitive.content, marked = marked[index].jsonPrimitive.content,
                pronunciationNote = notes[index].jsonPrimitive.content)
        }
    }

    suspend fun questions(tasks: List<PracticeTask>, level: String, key: String): List<Question> {
        val result = request("chunk-practice", key, buildJsonObject {
            put("action", "generate")
            put("level", level)
            put("items", codec.encodeToJsonElement(tasks.map { it.payload() }))
        })
        val questions = codec.decodeFromJsonElement<List<Question>>(result.getValue("questions")).associateBy { it.id }
        return tasks.map { questions[it.id] ?: error("Bài ôn thiếu câu hỏi. Hãy thử lại.") }
    }

    suspend fun grade(task: PracticeTask, question: String, level: String, key: String,
        answer: String? = null, audio: VoiceClip? = null, prior: SpokenTurn? = null): Feedback =
        codec.decodeFromJsonElement(request("chunk-practice", key, buildJsonObject {
            put("action", if (audio == null) "grade" else "speak")
            put("level", level)
            put("item", codec.encodeToJsonElement(task.payload(question)))
            if (answer != null) put("answer", answer)
            if (audio != null) put("audio", codec.encodeToJsonElement(audio))
            if (prior != null) put("prior", codec.encodeToJsonElement(prior))
        }))
}

private fun JsonObject.string(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull
