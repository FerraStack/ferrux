// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal data class RustNotice(val name: String, val license: String, val url: String, val texts: List<String>)

/** The generated plain text is also readable directly in the archive. */
internal fun rustNotices(document: String): List<RustNotice> {
    val sections = document.split(Regex("\n—— Text [0-9]+ ——\n"))
    return sections.first().trim().split("\n\n").drop(1).map { entry ->
        val (title, url, refs) = entry.lines()
        val (name, license) = title.split("  ·  ", limit = 2)
        RustNotice(name, license, url, refs.removePrefix("Texts  ").split(", ").map { sections[it.toInt()].trim() })
    }
}

@Composable
internal fun RustLicenseDialog(dismiss: () -> Unit) {
    val context = LocalContext.current
    val index by produceState<List<RustNotice>?>(null, context) {
        value = withContext(Dispatchers.IO) {
            context.assets.open("Ferrux-Rust.txt").bufferedReader().use { rustNotices(it.readText()) }
        }
    }
    var query by rememberSaveable { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val detail = index?.find { it.name == selected }
    val position = rememberLazyListState()
    val back = { if (selected == null) dismiss() else selected = null }
    AlertDialog(
        onDismissRequest = back,
        textContentColor = MaterialTheme.colorScheme.onSurface,
        title = { Text(detail?.name ?: "Rust components", style = MaterialTheme.typography.titleLarge) },
        text = {
            when {
                index == null -> CircularProgressIndicator()
                detail != null -> LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    item {
                        SelectionContainer { Text("${detail.license}\n\n${detail.url}") }
                    }
                    items(detail.texts.flatMap { it.chunked(3000) }) {
                        SelectionContainer { Text(it, style = MaterialTheme.typography.bodyMedium) }
                    }
                }
                else -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val filtered = remember(index, query) {
                        index.orEmpty().filter { it.name.contains(query.trim(), ignoreCase = true) }
                    }
                    OutlinedTextField(
                        value = query, onValueChange = { query = it.take(100) }, singleLine = true,
                        label = { Text("Find a library") }, modifier = Modifier.fillMaxWidth(),
                    )
                    if (filtered.isEmpty()) Text("No matching libraries")
                    LazyColumn(state = position, modifier = Modifier.weight(1f, fill = false)) {
                        item {
                            Text("Includes build tools and packages for other platforms.", style = MaterialTheme.typography.bodySmall)
                        }
                        items(filtered, key = { it.name }) { lib ->
                            Column(
                                Modifier.fillMaxWidth().clickable(role = Role.Button) { selected = lib.name }.padding(vertical = 10.dp),
                            ) {
                                Text(lib.name, color = MaterialTheme.colorScheme.primary)
                                Text(lib.license, style = MaterialTheme.typography.bodySmall)
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = back) { Text(if (selected == null) "Close" else "Back") }
        },
    )
}
