// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import dev.ferrux.app.R

/** The app, terminal widget and separately downloaded packages have different provenance. */
@Composable
internal fun Attribution() {
    val context = LocalContext.current
    var showLicenses by rememberSaveable { mutableStateOf(false) }
    var showRust by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        Text(
            stringResource(R.string.credits_summary),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
        )
        CreditLink(R.string.credits_termux, "https://github.com/termux/termux-app")
        PackageSourcesLink()
        TextButton(onClick = { showLicenses = true }) { Text(stringResource(R.string.credits_licenses)) }
    }
    if (showRust) {
        RustLicenseDialog { showRust = false }
    } else if (showLicenses) {
        val notice = remember(context) {
            listOf("licenses/Ferrux.txt", "JetBrainsMono-OFL.txt", "licenses/Apache-2.0.txt")
                .joinToString("\n\n") { name -> context.assets.open(name).bufferedReader().use { it.readText() } }
        }
        AlertDialog(
            onDismissRequest = { showLicenses = false },
            textContentColor = MaterialTheme.colorScheme.onSurface,
            title = { Text(stringResource(R.string.credits_licenses)) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    SelectionContainer { Text(notice, style = MaterialTheme.typography.bodyMedium) }
                }
            },
            dismissButton = {
                TextButton(onClick = { showRust = true }) { Text(stringResource(R.string.credits_rust)) }
            },
            confirmButton = {
                TextButton(onClick = { showLicenses = false }) { Text(stringResource(android.R.string.ok)) }
            },
        )
    }
}

@Composable
internal fun PackageSourcesLink(modifier: Modifier = Modifier) {
    CreditLink(
        R.string.credits_packages,
        "https://github.com/FerraStack/ferrux/tree/main/docs/package-sources",
        modifier,
    )
}

@Composable
private fun CreditLink(label: Int, url: String, modifier: Modifier = Modifier) {
    val links = LocalUriHandler.current
    var unavailable by remember(url) { mutableStateOf(false) }
    TextButton(
        onClick = { unavailable = runCatching { links.openUri(url) }.isFailure },
        modifier = modifier,
    ) {
        Text(stringResource(label))
    }
    if (unavailable) {
        SelectionContainer { Text(url, color = MaterialTheme.colorScheme.onSurface) }
    }
}
