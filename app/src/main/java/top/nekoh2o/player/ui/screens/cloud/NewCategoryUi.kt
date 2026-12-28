package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.NewCategory
import top.nekoh2o.player.data.cloud.NewCategoryQuota
import top.nekoh2o.player.data.cloud.PublicTag
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoSpace

@Composable
internal fun DialogChip(label: String, selected: Boolean, onClick: () -> Unit) =
    NekoChip(label, selected, onClick, container = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.1f))

/** 填新分类的名字。[groups] 是可以放在哪些大类下面，空的就不问。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun NewCategoryFields(
    choice: CategoryChoice, onChange: (CategoryChoice) -> Unit, quota: NewCategoryQuota, hint: String, groups: List<PublicTag> = emptyList()
) = Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
    OutlinedTextField(
        choice.newName, { onChange(choice.copy(newName = it.replace("\n", "").take(quota.maxName))) }, Modifier.fillMaxWidth(),
        singleLine = true, enabled = quota.left > 0, label = { Text(tr("新分类的名字")) }
    )
    if (groups.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        DialogChip(tr("单独一类"), choice.parent.isEmpty()) { onChange(choice.copy(parent = "")) }
        groups.forEach { group ->
            DialogChip(tr("放在「{name}」下面", "name" to tr(group.name)), choice.parent == group.id) { onChange(choice.copy(parent = group.id)) }
        }
    }
    Text(
        if (quota.left > 0) hint + " " + tr("今天还能新建 {count} 个。", "count" to quota.left) else tr("今天新建的分类已经到上限了，明天再来"),
        style = MaterialTheme.typography.bodySmall,
        color = if (quota.left > 0) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error
    )
}

/** 给发布者看的：分类还在等审核，或者没通过和原因。 */
internal fun newCategoryText(note: NewCategory): String = when {
    !note.refused -> tr("新分类「{name}」等待审核", "name" to note.name)
    note.reason.isEmpty() -> tr("新分类「{name}」没有通过", "name" to note.name)
    else -> tr("新分类「{name}」没有通过：{reason}", "name" to note.name, "reason" to note.reason)
}
