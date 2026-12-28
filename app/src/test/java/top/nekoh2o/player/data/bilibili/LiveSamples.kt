package top.nekoh2o.player.data.bilibili

import okhttp3.HttpUrl

/** 直播、分类搜索和专栏接口的样本，按真实返回裁剪过，名字和地址都换成了示例。 */
class LiveSamples(private val status: () -> Int = { 1 }, private val img: (String) -> String = { "https://example.test/$it" }) {
    /** 没有登记的路径返回 null。 */
    fun answer(url: HttpUrl): String? = when (url.encodedPath) {
        "/xlive/web-room/v2/index/getRoomPlayInfo" -> ok(play(status()))
        "/xlive/web-room/v1/index/getInfoByRoom" -> ok(room(status()))
        "/xlive/web-room/v1/index/getDanmuInfo" -> ok("""{"token":"t","host_list":[]}""")
        "/room/v1/Danmu/getConf" -> ok("""{"token":"t","host_server_list":[]}""")
        "/live/getRoundPlayVideo" -> ok("""{"bvid":"BV1round00000","cid":77,"title":"上次的录像","play_time":65}""")
        "/room/v1/Area/getList" -> ok(
            """[{"id":1,"name":"娱乐","list":[{"id":"21","name":"视频唱见"},{"id":"22","name":"舞见"},{"id":"23","name":"电台"}]},
                {"id":2,"name":"网游","list":[{"id":"31","name":"射击"},{"id":"32","name":"策略"}]},
                {"id":11,"name":"知识","list":[{"id":"41","name":"陪伴学习"},{"id":"42","name":"编程"},{"id":"43","name":"科普"}]}]"""
        )
        "/room/v3/area/getRoomList" -> {
            val from = 4 + ((url.queryParameter("page")?.toInt() ?: 1) - 1) * 30
            ok("""{"count":60,"list":[${(from until from + 30).joinToString(",") { "{${card(it)}}" }}]}""")
        }
        "/xlive/web-interface/v1/webMain/getMoreRecList" -> ok("""{"recommend_room_list":[${(0 until 6).joinToString(",") { "{${card(it)}}" }}]}""")
        "/xlive/web-ucenter/user/following" ->
            ok("""{"totalPage":1,"list":[${(0 until 4).joinToString(",") { """{${card(it)},"live_status":${if (it < 3) 1 else 0},"text_small":"1.2万"}""" }}]}""")
        "/room/v1/Room/get_status_info_by_uids" -> ok(
            """{"42":{"live_status":1,"room_id":5001,"title":"深夜写代码，顺便放点歌","uname":"猫耳机研究所","cover_from_user":"${img("cover-1")}","area_v2_name":"编程","online":1200}}"""
        )
        "/xlive/general-interface/v1/rank/queryContributionRank" -> ok(
            """{"item":[${(1..12).joinToString(",") { """{"rank":$it,"uid":${900 + it},"name":"听众 $it","score":${9000 / it},"face":"${img("face-$it")}"}""" }}]}"""
        )
        "/xlive/app-room/v2/guardTab/topListNew" -> {
            fun user(rank: Int) = """{"rank":$rank,"uinfo":{"uid":${700 + rank},"base":{"name":"船员 $rank","face":"${img("face-$rank")}"},"guard":{"level":3}}}"""
            val list = if (url.queryParameter("page") == "1") 4..23 else 24..26
            ok("""{"info":{"page":2},"top3":[${(1..3).joinToString(",") { user(it) }}],"list":[${list.joinToString(",") { user(it) }}]}""")
        }
        "/xlive/web-ucenter/v1/report/GetReportPageInfo" -> ok("""{"tags":["违法违规","低俗色情","垃圾广告","引战骂人","未成年人相关","其他"]}""")
        "/x/web-interface/wbi/search/type" -> found(url.queryParameter("search_type").orEmpty())?.let { ok("""{"numPages":2,"result":[$it]}""") }
        "/x/article/view" -> ok(article)
        else -> null
    }

    private fun ok(data: String) = """{"code":0,"message":"0","data":$data}"""

    fun play(status: Int, quality: Int = 250): String {
        fun codec(name: String, path: String) = """{"codec_name":"$name","current_qn":$quality,"accept_qn":[10000,400,250],"base_url":"$path",
            "url_info":[{"host":"https://a.example.test","extra":"sign=1"},{"host":"https://b.example.test","extra":"sign=2"}]}"""
        val playurl = if (status != 1) "null" else """{"playurl":{
            "g_qn_desc":[{"qn":10000,"desc":"原画"},{"qn":400,"desc":"蓝光"},{"qn":250,"desc":"超清"}],
            "stream":[
                {"protocol_name":"http_hls","format":[{"format_name":"ts","codec":[${codec("avc", "/hls/1.m3u8?")}]}]},
                {"protocol_name":"http_stream","format":[{"format_name":"flv","codec":[${codec("hevc", "/live/265.flv?")},${codec("avc", "/live/264.flv?")}]}]}
            ]}}"""
        return """{"room_id":5001,"live_status":$status,"is_portrait":false,"is_locked":false,"encrypted":false,"playurl_info":$playurl}"""
    }

    private fun room(status: Int) = """{
        "room_info":{"room_id":5001,"uid":42,"title":"深夜写代码，顺便放点歌","cover":"${img("cover-1")}","live_status":$status,
            "live_start_time":${System.currentTimeMillis() / 1000 - 5000},"parent_area_name":"生活","area_name":"编程","tags":"编程,音乐,聊天",
            "online":1200,"description":"<p>每晚八点开播</p><p>聊聊播放器和猫&nbsp;</p>"},
        "anchor_info":{"base_info":{"uname":"猫耳机研究所","face":"${img("up-0")}"},"relation_info":{"attention":326000}},
        "news_info":{"content":"周五休息一天"},
        "watched_show":{"text_large":"2.7万人看过"},"like_info_v3":{"total_likes":42587},"guard_info":{"count":23},
        "super_chat_info":{"message_list":[{"id":1,"price":30,"message":"这首歌叫什么名字呀","end_time":4000000000,"uid":9,"user_info":{"uname":"夜猫子","face":""}}]}
    }"""

    /** 一张卡片的字段，不带外面的括号，方便再加别的。 */
    private fun card(i: Int) = """"roomid":${5001 + i},"uid":${42 + i},
        "title":"${listOf("深夜写代码，顺便放点歌", "学习直播间｜一起背单词", "电台点歌，来了就能听", "今天把这个游戏打通关")[i % 4]}",
        "uname":"${listOf("猫耳机研究所", "图书馆的灯", "阿黄电台", "橘座日常")[i % 4]}",
        "user_cover":"${img("cover-${i % 8}")}","face":"${img("face-$i")}",
        "area_v2_name":"${listOf("编程", "陪伴学习", "电台", "单机游戏")[i % 4]}","watched_show":{"text_large":"${i + 2}.7万人看过"},"online":${1200 * (i + 1)}"""

    private fun found(type: String): String? = when (type) {
        "live_room" -> (0 until 8).joinToString(",") { """{"roomid":${5001 + it},"uid":${42 + it},"title":"<em class=\"keyword\">猫</em>的直播间 $it","uname":"猫耳机研究所","cover":"${img("cover-$it")}","cate_name":"生活","online":1200,"live_status":1}""" }
        "bili_user" -> (0 until 6).joinToString(",") {
            """{"mid":${42 + it},"uname":"${listOf("猫耳机研究所", "橘座日常", "代码与猫")[it % 3]}","upic":"${img("up-$it")}","usign":"每天给猫拍一张照片，拍到它同意为止",
                "fans":${326_000 / (it + 1)},"videos":184,"is_live":${if (it == 0) 1 else 0},"room_id":5001,"official_verify":{"desc":"${if (it == 1) "知名宠物 UP 主" else ""}"}}"""
        }
        "article" -> (0 until 6).joinToString(",") {
            """{"id":${100 + it},"title":"给<em class=\"keyword\">猫</em>听的歌单：哪些声音会让它们放松","desc":"猫的听力范围比人宽得多，这篇整理了几种它们不讨厌的声音，也说说哪些最好别放。",
                "image_urls":["${img("cover-$it")}"],"author":"声学小课堂","view":52000,"like":1300}"""
        }
        "media_bangumi", "media_ft" -> (0 until 4).joinToString(",") {
            """{"season_id":${33 + it},"title":"<em class=\"keyword\">猫</em>的报恩","cover":"${img("cover-$it")}","season_type_name":"${if (type == "media_ft") "电影" else "番剧"}",
                "pubtime":1027090800,"areas":"日本","styles":"奇幻/冒险","desc":"女孩在路上救了一只猫，后来被带去了猫的国度。","media_score":{"score":9.6},"index_show":"全 1 话"}"""
        }
        else -> null
    }

    val article = """{"title":"给猫听的歌单","publish_time":1730000000,"author":{"mid":42,"name":"声学小课堂","face":"${img("up-1")}"},"stats":{"view":52000,"like":1300,"reply":88},
        "opus":{"content":{"paragraphs":[
            {"para_type":1,"format":{"heading_type":1},"text":{"nodes":[{"word":{"words":"猫能听见什么"}}]}},
            {"para_type":1,"text":{"nodes":[{"word":{"words":"猫的听力范围比人宽得多，高的部分能到 "}},{"word":{"words":"64 千赫","style":{"bold":true}}},
                {"word":{"words":"。可以先看看"}},{"link":{"show_text":"这个视频","link":"//www.bilibili.com/video/BV1xx411c7mD"}}]}},
            {"para_type":2,"pic":{"pics":[{"url":"${img("cover-2")}","width":1600,"height":900}]}},
            {"para_type":4,"text":{"nodes":[{"word":{"words":"声音不用大，猫觉得刚好的时候人几乎听不见。"}}]}},
            {"para_type":5,"format":{"list_format":{"level":1,"order":1}},"text":{"nodes":[{"word":{"words":"大提琴独奏"}}]}},
            {"para_type":5,"format":{"list_format":{"level":1,"order":2}},"text":{"nodes":[{"word":{"words":"下雨的声音"}}]}},
            {"para_type":7,"code":{"content":"play(rain, volume: 20)"}}
        ]}}}"""
}
