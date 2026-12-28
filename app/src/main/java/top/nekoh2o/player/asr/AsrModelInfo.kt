package top.nekoh2o.player.asr

import top.nekoh2o.player.i18n.NekoI18n.tr

fun asrModelTitle(model: AsrModel): String = when (model) {
    AsrModel.SENSE -> tr("标准版")
    AsrModel.NANO -> tr("高精度版")
    AsrModel.QWEN -> tr("千问版")
}

internal fun asrModelSummary(model: AsrModel): String = when (model) {
    AsrModel.SENSE -> tr("又小又快，适合看视频")
    AsrModel.NANO -> tr("唱歌听得最准")
    AsrModel.QWEN -> tr("会的语言最多，嘈杂的声音听得更清")
}

/** 给用户挑模型时看的介绍。桌面端是同样的话。 */
internal fun asrModelFacts(model: AsrModel): List<Pair<String, String>> = when (model) {
    AsrModel.SENSE -> listOf(
        tr("模型") to "SenseVoice",
        tr("说话") to tr("准"),
        tr("唱歌") to tr("错字较多"),
        tr("语言") to tr("普通话、粤语、英语、日语、韩语"),
        tr("用时") to tr("3 分钟的歌约 10 秒"),
        tr("内存") to tr("运行时约 {size} GB", "size" to "0.5"),
        tr("适合") to tr("所有设备")
    )
    AsrModel.NANO -> listOf(
        tr("模型") to "Fun-ASR-Nano",
        tr("说话") to tr("准"),
        tr("唱歌") to tr("错字少"),
        tr("语言") to tr("中文（含方言）、英语、日语"),
        tr("用时") to tr("3 分钟的歌约 1 分钟"),
        tr("内存") to tr("运行时约 {size} GB", "size" to "1.8"),
        tr("适合") to tr("电脑，或运行内存 {size} GB 以上的手机", "size" to 8)
    )
    AsrModel.QWEN -> listOf(
        tr("模型") to "Qwen3-ASR 0.6B",
        tr("说话") to tr("准"),
        tr("唱歌") to tr("错字少"),
        tr("语言") to tr("30 种语言，含粤语、韩语"),
        tr("用时") to tr("3 分钟的歌约 1 分钟"),
        tr("内存") to tr("运行时约 {size} GB", "size" to "2.9"),
        tr("适合") to tr("电脑，或运行内存 {size} GB 以上的手机", "size" to 12)
    )
}
