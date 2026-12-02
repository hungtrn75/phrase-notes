package com.phrasenotes.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.firebase.FirebaseApp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.GoogleAuthProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val auth = FirebaseApp.getApps(this).firstOrNull()?.let { FirebaseAuth.getInstance(it) }
        val credentials = CredentialManager.create(this)
        setContent {
            MaterialTheme(colorScheme = lightColorScheme(
                primary = Color(0xFF284D40), surface = Color(0xFFFCF9F1),
                background = Color(0xFFFCF9F1), secondaryContainer = Color(0xFFE0ECE2),
            )) {
                var user by remember(auth) { mutableStateOf(auth?.currentUser) }
                DisposableEffect(auth) {
                    val listener = FirebaseAuth.AuthStateListener { user = it.currentUser }
                    auth?.addAuthStateListener(listener)
                    onDispose { auth?.removeAuthStateListener(listener) }
                }
                val current = user
                Surface(Modifier.fillMaxSize()) {
                    if (auth == null || current == null) {
                        val scope = rememberCoroutineScope()
                        var loading by remember { mutableStateOf(false) }
                        var error by remember { mutableStateOf("") }
                        Column(Modifier.safeDrawingPadding().padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text("PhraseNotes", style = MaterialTheme.typography.headlineLarge)
                            if (auth == null) {
                                Text("Thêm google-services.json để kết nối Firebase.")
                            } else {
                                Button(enabled = !loading, onClick = {
                                    loading = true
                                    error = ""
                                    scope.launch {
                                        try {
                                            val id = resources.getIdentifier("default_web_client_id", "string", packageName)
                                            check(id != 0) { "Thiếu OAuth client ID cho đăng nhập Google." }
                                            val option = GetSignInWithGoogleOption.Builder(getString(id)).build()
                                            val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
                                            val result = credentials.getCredential(this@MainActivity, request).credential
                                            check(result is CustomCredential &&
                                                result.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) {
                                                "Không nhận được thông tin đăng nhập Google."
                                            }
                                            val token = GoogleIdTokenCredential.createFrom(result.data).idToken
                                            auth.signInWithCredential(GoogleAuthProvider.getCredential(token, null)).await()
                                        } catch (cancelled: CancellationException) {
                                            throw cancelled
                                        } catch (failure: Exception) {
                                            error = failure.message ?: "Không thể đăng nhập bằng Google."
                                        } finally {
                                            loading = false
                                        }
                                    }
                                }) { Text(if (loading) "Đang đăng nhập…" else "Đăng nhập bằng Google") }
                            }
                            Problem(error)
                        }
                    } else {
                        key(current.uid) {
                            val model: Workspace = viewModel(
                                key = "workspace-" + current.uid,
                                factory = viewModelFactory { initializer { Workspace(applicationContext, current) } },
                            )
                            PhraseNotes(model, current.email.orEmpty()) {
                                auth.signOut()
                                try {
                                    credentials.clearCredentialState(ClearCredentialStateRequest())
                                } catch (cancelled: CancellationException) {
                                    throw cancelled
                                } catch (_: Exception) {
                                    // Firebase has already ended the session.
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PhraseNotes(model: Workspace, email: String, logout: suspend () -> Unit) {
    var settings by remember { mutableStateOf(false) }
    val item = model.document
    val back = {
        model.run {
            if (model.section == "shadowing") model.navigate("documents", model.document)
            else model.navigate("documents")
        }
    }
    BackHandler(model.section != "documents" || item != null) { back() }
    Column(Modifier.safeDrawingPadding().imePadding().fillMaxSize()) {
        FlowRow(Modifier.fillMaxWidth().padding(horizontal = 10.dp)) {
            TextButton(onClick = { model.run { model.navigate("documents") } }, enabled = !model.busy) { Text("Tài liệu") }
            TextButton(onClick = { model.run { model.navigate("chunks") } }, enabled = !model.busy) { Text("Ôn cụm từ") }
            TextButton(onClick = { settings = true }, enabled = !model.busy) { Text("Cài đặt") }
        }
        HorizontalDivider()
        Column(Modifier.padding(horizontal = 16.dp)) {
            if (model.busy || model.saving) LinearProgressIndicator(Modifier.fillMaxWidth())
            Problem(model.error)
            if (model.notice.isNotEmpty()) Text(model.notice, color = MaterialTheme.colorScheme.primary)
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                model.section == "chunks" -> ChunkPracticeScreen(model) { settings = true }
                item == null -> DocumentLibrary(model)
                model.section == "shadowing" -> key(item.id) { ShadowingScreen(model, item, back) }
                else -> key(item.id) { DocumentScreen(model, item) }
            }
        }
    }
    if (settings) SettingsDialog(model, email, close = { settings = false }) {
        model.run {
            if (model.flush()) {
                model.navigate("documents")
                settings = false
                logout()
            }
        }
    }
}

@Composable
internal fun Screen(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}

@Composable
internal fun Heading(text: String) = Text(text, style = MaterialTheme.typography.headlineSmall)

@Composable
internal fun Problem(message: String) {
    if (message.isNotBlank()) Text(message, color = MaterialTheme.colorScheme.error)
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun Actions(content: @Composable () -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { content() }
}

@Composable
internal fun Field(value: String, change: (String) -> Unit, label: String, lines: Int = 1,
    limit: Int = Int.MAX_VALUE, enabled: Boolean = true, secret: Boolean = false) {
    OutlinedTextField(value, { if (it.length <= limit) change(it) }, Modifier.fillMaxWidth(),
        label = { Text(label) }, singleLine = lines == 1, minLines = lines, maxLines = if (lines == 1) 1 else lines + 4,
        enabled = enabled, visualTransformation = if (secret)
            androidx.compose.ui.text.input.PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None)
}

@Composable
internal fun Confirm(title: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) },
        confirmButton = { TextButton(onClick = onConfirm) { Text("Xóa") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Hủy") } })
}

@Composable
private fun SettingsDialog(model: Workspace, email: String, close: () -> Unit, logout: () -> Unit) {
    var draft by remember { mutableStateOf(model.settings) }
    var name by remember { mutableStateOf("") }
    var key by remember { mutableStateOf("") }
    var keyError by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = { if (!model.busy) close() },
        title = { Text("Cài đặt Gemini") },
        text = {
            Column(Modifier.heightIn(max = 480.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(email)
                Choice(draft.englishLevel, levels, "Trình độ tiếng Anh") { draft = draft.copy(englishLevel = it) }
                draft.keys.forEach { entry ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        TextButton(onClick = { draft = draft.copy(activeId = entry.id) }) {
                            Text((if (entry.id == draft.activeId) "✓ " else "") + entry.name)
                        }
                        TextButton(onClick = {
                            val keys = draft.keys.filterNot { it.id == entry.id }
                            draft = draft.copy(keys = keys, activeId = if (draft.activeId == entry.id) keys.firstOrNull()?.id.orEmpty() else draft.activeId)
                        }) { Text("Xóa") }
                    }
                }
                Field(name, { name = it }, "Tên key", limit = 80)
                Field(key, { key = it; keyError = "" }, "Gemini API key", limit = 240, secret = true)
                Problem(keyError)
                Actions {
                    TextButton(enabled = key.isNotBlank(), onClick = {
                        if (draft.keys.any { it.key == key.trim() }) {
                            keyError = "API key này đã có trong danh sách."
                        } else {
                            val entry = GeminiKey(newId(), name.trim().ifEmpty { "Key " + (draft.keys.size + 1) }, key.trim())
                            draft = draft.copy(keys = draft.keys + entry, activeId = draft.activeId.ifEmpty { entry.id })
                            name = ""
                            key = ""
                        }
                    }) { Text("Thêm key") }
                    TextButton(enabled = (key.isNotBlank() || draft.activeKey.isNotBlank()) && !model.busy, onClick = {
                        model.run {
                            val engine = model.api.check(key.trim().ifEmpty { draft.activeKey })
                            model.notice = "Gemini đã phản hồi · " + engine
                        }
                    }) { Text("Kiểm tra key") }
                }
                Problem(model.error)
                if (model.notice.isNotBlank()) Text(model.notice)
                TextButton(enabled = !model.busy, onClick = logout) { Text("Đăng xuất") }
            }
        },
        confirmButton = { TextButton(enabled = !model.busy, onClick = { if (model.updateSettings(draft)) close() }) { Text("Lưu") } },
        dismissButton = { TextButton(enabled = !model.busy, onClick = close) { Text("Đóng") } },
    )
}

@Composable
internal fun Choice(value: String, options: Map<String, String>, label: String, choose: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { expanded = true }) { Text(label + " · " + (options[value] ?: value)) }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEach { (key, text) ->
                DropdownMenuItem(text = { Text(text) }, onClick = { choose(key); expanded = false })
            }
        }
    }
}
