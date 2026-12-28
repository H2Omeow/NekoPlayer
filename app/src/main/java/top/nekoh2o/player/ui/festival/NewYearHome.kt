package top.nekoh2o.player.ui.festival

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.NewYearGifts
import top.nekoh2o.player.data.festival.NewYearLots
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.avatarFrameName

/** 主页上过节的那张卡片，和从它打开的几个弹层。 */
@Composable
fun NewYearHome(
    vm: PlayerViewModel,
    festival: Festival,
    time: FestivalTime,
    /** 被别的页面挡住时是 false。 */
    visible: Boolean,
    onLogin: () -> Unit,
    /** 去云存储的「额度」。 */
    onSeeCards: () -> Unit,
    modifier: Modifier = Modifier
) {
    val state by vm.ui.collectAsState()
    val social by vm.socialVm.state.collectAsState()
    val plan by vm.midnight.plan.collectAsState()
    val store = vm.festivalStore
    var page by rememberSaveable { mutableStateOf<NewYearPage?>(null) }
    var lot by remember { mutableStateOf(store.lot) }
    var opened by remember { mutableIntStateOf(store.envelopeOpened) }

    // 保存的登录要过一会儿才读出来，读完之前不能当成没登录
    val signedOut by produceState(false, state.loggedIn) {
        CookieStore.awaitReady()
        value = !state.loggedIn && CookieStore.appTokenValue().isEmpty()
    }
    val frames = social.preferences?.frames
    val frame = "newyear${festival.year}"
    // 登录了的要等服务器说头像框到了才有红包：老服务器什么都没送，不能弹个空的
    val gift = festival.arrived && avatarFrameName(frame) != null &&
        (signedOut || state.loggedIn && frame in frames.orEmpty())
    LaunchedEffect(festival.arrived, frames) {
        // 应用一直没退出过的话，手里的还是跨年前问到的
        if (festival.arrived && frames != null && frame !in frames) vm.socialVm.refreshPreferences()
    }
    LaunchedEffect(gift, visible, page) {
        if (gift && visible && page == null && store.envelopeShown != festival.year) {
            store.envelopeShown = festival.year
            page = NewYearPage.ENVELOPE
        }
    }

    NewYearCard(
        time, visible, vm::celebrate,
        NewYearExtras(
            plan = plan,
            startsAt = remember(plan, festival.video, state.settings.playbackSpeed) { plan?.let(vm::midnightStart) },
            video = festival.video,
            lot = lot,
            envelope = gift && opened != festival.year,
            onPlan = vm.midnight::choose,
            onWatch = { festival.video?.let { watchFromStart(it.bvid) } },
            onOpen = { target ->
                val today = time.moment()?.date
                if (target == NewYearPage.LOT && today != null && lot?.day != today) {
                    lot = NewYearLots.draw(today, vm.localMedia.here(state.favorites), vm.localMedia.here(state.history))
                        .also { store.lot = it }
                }
                page = target
            }
        ),
        modifier
    )

    fun close() { page = null }
    when (page) {
        null -> Unit
        NewYearPage.TIME -> FestivalTimeSheet(
            time, state.settings.festivalNetworkTime, vm::setFestivalNetworkTime, vm::setFestivalZone, ::close
        )
        NewYearPage.SONG -> MidnightSheet(vm, festival.year, festival.video, ::close)
        NewYearPage.ENVELOPE -> Envelope(
            festival.year, state.loggedIn, frames,
            onClaimed = { opened = festival.year; store.envelopeOpened = festival.year },
            onLogin = onLogin,
            onSeeFrame = { close(); vm.socialVm.openMyProfile() },
            onSeeCards = { close(); onSeeCards() },
            onDismiss = ::close
        )
        NewYearPage.LOT -> lot?.let { LotDialog(it, onPlay = { song -> close(); vm.playNow(song) }, onDismiss = ::close) }
    }
}

@Composable
private fun Envelope(
    year: Int,
    loggedIn: Boolean,
    /** 服务器说有哪些头像框，还没问到是 null。 */
    frames: List<String>?,
    /** 登录着拆开了，以后卡片上不用再留入口。 */
    onClaimed: () -> Unit,
    onLogin: () -> Unit,
    onSeeFrame: () -> Unit,
    onSeeCards: () -> Unit,
    onDismiss: () -> Unit
) {
    var open by rememberSaveable { mutableStateOf(false) }
    var cloud by remember { mutableStateOf<Result<CloudState>?>(null) }
    LaunchedEffect(open, loggedIn) {
        if (!open || !loggedIn) return@LaunchedEffect
        onClaimed()
        // 重置卡是打开云存储时才补发的，问一次就到手了
        cloud = attempt { CloudApi.state() }
    }
    EnvelopeDialog(
        year, open, NewYearGifts.of(year, loggedIn, frames, cloud),
        onOpen = { open = true }, onLogin, onSeeFrame, onSeeCards, onDismiss
    )
}
