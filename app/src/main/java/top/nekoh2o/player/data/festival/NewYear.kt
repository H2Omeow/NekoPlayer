package top.nekoh2o.player.data.festival

import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale
import java.util.TimeZone

/** 元旦前后的某一刻。节日从当地时间 12 月 24 日 0 点开始，到 1 月 4 日 0 点结束，每年都一样。 */
data class NewYearMoment(
    /** 新的一年：12 月时是明年，1 月时是今年。 */
    val year: Int,
    val month: Int,
    val day: Int,
    /** 离零点还有几秒，不满一秒也算一秒；已经到了是 0。 */
    val secondsLeft: Long
) {
    val arrived: Boolean get() = secondsLeft == 0L

    /** 当地日期，如 2027-01-01。 */
    val date: String get() = "%d-%02d-%02d".format(Locale.ROOT, if (month == 12) year - 1 else year, month, day)

    /** 还有几整天，最后一天是 0。 */
    val days: Int get() = (secondsLeft / DAY_SECONDS).toInt()

    /** 整天以外的时分秒，如 04:05:06。 */
    val clock: String get() {
        val rest = secondsLeft % DAY_SECONDS
        return listOf(rest / 3600, rest / 60 % 60, rest % 60).joinToString(":") { it.toString().padStart(2, '0') }
    }

    private companion object {
        const val DAY_SECONDS = 86_400L
    }
}

/** 参数里的 local 都是当地时间：准确时间加上时区偏移，单位毫秒。 */
object NewYear {
    private const val SECOND = 1_000L
    private const val DAY = 86_400_000L

    /** 不在节日里返回 null。 */
    fun at(local: Long): NewYearMoment? {
        val date = calendar().apply { timeInMillis = local }
        val year = date.get(Calendar.YEAR)
        val month = date.get(Calendar.MONTH) + 1
        val day = date.get(Calendar.DAY_OF_MONTH)
        return when {
            month == 12 && day >= 24 -> {
                val left = midnight(year + 1, Calendar.JANUARY, 1) - local
                NewYearMoment(year + 1, month, day, (left + SECOND - 1) / SECOND)
            }
            month == 1 && day < 4 -> NewYearMoment(year, month, day, 0)
            else -> null
        }
    }

    /** 倒计时下一次要变还有多少毫秒：到零点前每个整秒变一次，之后每天零点换一句话。 */
    fun untilTick(local: Long): Long =
        if (at(local)?.arrived == false) SECOND - local % SECOND else DAY - local % DAY

    /** 离 [year] 年零点还有多少毫秒，过了是负的。 */
    fun left(year: Int, local: Long): Long = midnight(year, Calendar.JANUARY, 1) - local

    /** 离下一次跨年的最后十秒还有多久，已经在数了是 0。 */
    fun untilCountdown(local: Long): Long {
        val year = calendar().apply { timeInMillis = local }.get(Calendar.YEAR)
        return (left(year + 1, local) - 10 * SECOND).coerceAtLeast(0)
    }

    /** 离节日开始、跨年或者节日结束还有多少毫秒，取最近的一个。 */
    fun untilStage(local: Long): Long {
        val year = calendar().apply { timeInMillis = local }.get(Calendar.YEAR)
        return listOf(
            midnight(year, Calendar.JANUARY, 4),
            midnight(year, Calendar.DECEMBER, 24),
            midnight(year + 1, Calendar.JANUARY, 1)
        ).first { it > local } - local
    }

    /** 其他月份离元旦远，本机时钟再不准也差不到这么多，不用去问网络时间。 */
    fun isNear(local: Long): Boolean =
        calendar().apply { timeInMillis = local }.get(Calendar.MONTH).let { it == Calendar.DECEMBER || it == Calendar.JANUARY }

    private fun midnight(year: Int, month: Int, day: Int): Long =
        calendar().apply { clear(); set(year, month, day) }.timeInMillis

    /** 时区偏移已经加在 local 里了，所以这里一律按 UTC 算。 */
    private fun calendar() = GregorianCalendar(TimeZone.getTimeZone("UTC"))
}
