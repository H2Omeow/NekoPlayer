package top.nekoh2o.player.ui.screens.video

/**
 * 互动视频的小脚本：条件如 `$a>=1 && $b==0`，动作如 `$a=$a+1;$b=2`。
 * 内容来自视频作者，写法不合规时按「条件成立 / 忽略动作」处理，不影响播放。
 */
internal object SteinScript {

    fun test(condition: String, vars: Map<String, Double>): Boolean {
        if (condition.isBlank()) return true
        return runCatching { Parser(condition, vars).parse() != 0.0 }.getOrDefault(true)
    }

    fun apply(action: String, vars: Map<String, Double>): Map<String, Double> {
        val next = vars.toMutableMap()
        for (statement in action.split(';')) {
            val match = Assignment.matchEntire(statement.trim()) ?: continue
            runCatching { Parser(match.groupValues[2], next).parse() }
                .onSuccess { if (it.isFinite()) next[match.groupValues[1]] = it }
        }
        return next
    }

    private val Assignment = Regex("""\$([A-Za-z0-9_]+)\s*=(?!=)\s*(.+)""")
    private val Token = Regex("""\s*(\|\||&&|==|!=|>=|<=|[<>!+\-*/%()]|\$[A-Za-z0-9_]+|\d+(?:\.\d+)?)""")

    private class Parser(source: String, private val vars: Map<String, Double>) {
        private val tokens: List<String>
        private var index = 0

        init {
            val out = mutableListOf<String>()
            var at = 0
            val text = source.trimEnd()
            while (at < text.length) {
                val match = Token.matchAt(text, at) ?: error("无法识别：${text.substring(at)}")
                out += match.groupValues[1]
                at = match.range.last + 1
            }
            tokens = out
        }

        fun parse(): Double = or().also { check(index == tokens.size) { "多余的内容" } }

        private fun take(vararg options: String): String? =
            tokens.getOrNull(index)?.takeIf { it in options }?.also { index++ }

        private fun truth(value: Boolean) = if (value) 1.0 else 0.0

        private fun or(): Double {
            var left = and()
            while (take("||") != null) { val right = and(); left = truth(left != 0.0 || right != 0.0) }
            return left
        }

        private fun and(): Double {
            var left = compare()
            while (take("&&") != null) { val right = compare(); left = truth(left != 0.0 && right != 0.0) }
            return left
        }

        private fun compare(): Double {
            var left = sum()
            while (true) {
                val op = take("==", "!=", ">=", "<=", ">", "<") ?: return left
                val right = sum()
                left = truth(
                    when (op) {
                        "==" -> left == right
                        "!=" -> left != right
                        ">=" -> left >= right
                        "<=" -> left <= right
                        ">" -> left > right
                        else -> left < right
                    }
                )
            }
        }

        private fun sum(): Double {
            var left = product()
            while (true) {
                val op = take("+", "-") ?: return left
                val right = product()
                left = if (op == "+") left + right else left - right
            }
        }

        private fun product(): Double {
            var left = unary()
            while (true) {
                val op = take("*", "/", "%") ?: return left
                val right = unary()
                left = when (op) {
                    "*" -> left * right
                    "/" -> left / right
                    else -> left % right
                }
            }
        }

        private fun unary(): Double = when (take("!", "-", "+")) {
            "!" -> truth(unary() == 0.0)
            "-" -> -unary()
            "+" -> unary()
            else -> primary()
        }

        private fun primary(): Double {
            if (take("(") != null) return or().also { check(take(")") != null) { "缺少右括号" } }
            val token = tokens.getOrNull(index++) ?: error("内容不完整")
            return if (token.startsWith("$")) vars[token.drop(1)] ?: 0.0 else token.toDouble()
        }
    }
}
