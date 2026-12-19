// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ferrux.app.R
import dev.ferrux.app.SessionInfo

/**
 * Keep the same height with one or many sessions. Changing the active tab must not cause
 * an extra PTY resize, move the input focus or send keystrokes to the previous process.
 */
@Composable
internal fun SessionTabs(
    sessions: List<SessionInfo>,
    currentId: Long,
    onSelect: (Long) -> Unit,
    onDrawer: () -> Unit,
    onNew: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val chrome = LocalChrome.current
    val scroll = rememberLazyListState()
    val activeIndex = sessions.indexOfFirst { it.id == currentId }
    BoxWithConstraints(modifier.fillMaxWidth()) {
        // These constraints already exclude the IME, system buttons and display cutouts.
        if (maxHeight < 300.dp || maxWidth < 224.dp) return@BoxWithConstraints
        val tabWidth = minOf(216.dp, maxWidth - 100.dp)
        val activeTitle = sessions.getOrNull(activeIndex)?.label
        LaunchedEffect(currentId, activeIndex, maxWidth, activeTitle) {
            if (activeIndex < 0) return@LaunchedEffect
            val info = scroll.layoutInfo
            val item = info.visibleItemsInfo.firstOrNull { it.index == activeIndex }
            if (item == null || item.offset < info.viewportStartOffset || item.offset + item.size > info.viewportEndOffset) {
                scroll.animateScrollToItem(activeIndex)
            }
        }
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                SessionAction(R.drawable.ic_menu, R.string.tab_show_sessions, onDrawer)
                LazyRow(
                    modifier = Modifier.weight(1f).selectableGroup(),
                    state = scroll,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    itemsIndexed(sessions, key = { _, session -> session.id }) { index, session ->
                        val selected = session.id == currentId
                        val exitCode = session.exitCode
                        val bg by animateColorAsState(
                            if (selected) chrome.selectedDrawerRow else chrome.background,
                            tween(140), label = "session surface",
                        )
                        val title = stringResource(R.string.tab_session, index + 1, session.label)
                        val description = if (exitCode == null) title else {
                            stringResource(R.string.tab_exited, title, exitCode)
                        }
                        val marker = if (exitCode != null && exitCode != 0) chrome.error else chrome.accent
                        Row(
                            Modifier.height(48.dp).widthIn(max = tabWidth)
                                .focusProperties { canFocus = false }
                                .selectable(selected = selected, role = Role.Tab, onClick = { onSelect(session.id) })
                                .semantics { contentDescription = description }
                                .padding(vertical = 5.dp).clip(RoundedCornerShape(11.dp)).background(bg)
                                .padding(horizontal = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                if (exitCode == null) "›_" else "×$exitCode",
                                color = marker.withContrast(bg), fontSize = 13.sp, fontWeight = FontWeight.Bold,
                                maxLines = 1, modifier = Modifier.clearAndSetSemantics {},
                            )
                            Text(
                                session.label, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                color = if (selected) chrome.onSelectedDrawerRow else chrome.muted,
                                fontSize = 14.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                modifier = Modifier.weight(1f, fill = false).clearAndSetSemantics {},
                            )
                        }
                    }
                }
                SessionAction(R.drawable.ic_add, R.string.new_session, onNew)
            }
            Box(Modifier.fillMaxWidth().height(1.dp).background(chrome.outline))
        }
    }
}

@Composable
private fun SessionAction(icon: Int, label: Int, onClick: () -> Unit) {
    Box(
        Modifier.size(48.dp).clip(RoundedCornerShape(12.dp))
            .focusProperties { canFocus = false }.clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(icon), stringResource(label), tint = TerminalColors.Foreground, modifier = Modifier.size(21.dp))
    }
}
