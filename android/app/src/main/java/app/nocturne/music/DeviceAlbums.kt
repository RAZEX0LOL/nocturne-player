package app.nocturne.music

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.nocturne.core.Song

@Composable internal fun DeviceAlbumsHeader(vm: MusicViewModel, create: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Button(onClick = create) { Text(tr("Создать альбом")) }
        if (vm.deviceAlbums.isEmpty()) Text(tr("Здесь появятся альбомы, которые ты соберёшь из треков на устройстве."), color = Muted)
    }
}

@Composable internal fun CreateDeviceAlbum(songs: List<Song>, close: () -> Unit, create: (String, Set<String>) -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf(setOf<String>()) }
    val ids = remember(songs) { songs.mapTo(linkedSetOf()) { it.id } }
    val count = remember(selected, ids) { selected.count { it in ids } }
    val allSelected = count > 0 && count == ids.size
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().systemBarsPadding().imePadding().padding(12.dp), contentAlignment = Alignment.Center) {
            Surface(shape = MaterialTheme.shapes.extraLarge, modifier = Modifier.widthIn(max = 540.dp).fillMaxWidth().heightIn(max = 640.dp)) {
                Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(tr("Новый альбом"), style = MaterialTheme.typography.headlineSmall)
                    OutlinedTextField(name, { name = it }, singleLine = true, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                        label = { Text(tr("Название альбома")) }, modifier = Modifier.fillMaxWidth())
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(tr("Выбрано: {n}", "n" to count), modifier = Modifier.weight(1f))
                        TextButton(enabled = ids.isNotEmpty(), onClick = { selected = if (allSelected) emptySet() else ids }) {
                            Text(tr(if (allSelected) "Снять выбор" else "Выбрать все"))
                        }
                    }
                    if (songs.isEmpty()) Text(tr("Сначала добавь треки на устройство."), color = Muted)
                    LazyColumn(Modifier.weight(1f, fill = false)) {
                        items(songs, key = { it.id }) { song ->
                            val checked = song.id in selected
                            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).toggleable(value = checked, role = Role.Checkbox,
                                onValueChange = { selected = if (it) selected + song.id else selected - song.id }),
                                verticalAlignment = Alignment.CenterVertically) {
                                Checkbox(checked, onCheckedChange = null)
                                Column(Modifier.weight(1f).padding(start = 12.dp)) {
                                    Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(tr(song.artist), maxLines = 1, overflow = TextOverflow.Ellipsis, color = Muted, style = MaterialTheme.typography.bodySmall)
                                }
                            }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        TextButton(onClick = close) { Text(tr("Отмена")) }
                        Button(enabled = name.isNotBlank() && count > 0, onClick = { create(name, selected) }) { Text(tr("Создать")) }
                    }
                }
            }
        }
    }
}
