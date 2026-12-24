package top.nekoh2o.player.data.store

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

/** 存在本机的小块数据：字段名写死在代码里，少了的字段用默认值，多了的忽略。 */
internal val StoredJson = Json { ignoreUnknownKeys = true; coerceInputValues = true; encodeDefaults = true }

/**
 * 2.0.0 以前用 Gson 按反射保存，正式版的字段名会被混淆成按声明顺序的 a、b、c……，
 * 软件更新时加一个字段就全部错位，读不出来就等于清空了。旧内容按当时的顺序 [names] 认回来。
 */
internal fun JsonObject.withFieldNames(names: List<String>): JsonObject =
    if (keys.any { it.length != 1 }) this
    else JsonObject(entries.mapNotNull { (key, value) -> names.getOrNull(key[0] - 'a')?.let { it to value } }.toMap())
