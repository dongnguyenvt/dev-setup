// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
external val process: dynamic

const val MAX_VALUE = 1000000000

fun fail(msg: String): Nothing {
    process.stderr.write("error: " + msg + "\n")
    process.exit(1)
    throw IllegalStateException(msg)
}

fun emit(vararg lines: String) {
    for (line in lines) {
        process.stdout.write(line + "\n")
    }
}

fun env(name: String): String = (process.env[name] as? String) ?: ""

// Duktape decodes malformed UTF-8 leniently, so a character check alone can
// accept bytes such as 0xC1 0x0A as "J". Only a string equal to its rebuilt copy
// is safe.
fun matches(s: String, allowed: (Char) -> Boolean): Boolean {
    return try {
        val copy = StringBuilder()
        for (i in 0 until s.length) {
            copy.append(s[i])
        }
        copy.toString() == s && s.all(allowed)
    } catch (e: Throwable) {
        false
    }
}

fun isHex(c: Char): Boolean = c in '0'..'9' || c in 'a'..'f'

fun senderId(): String {
    val s = env("MSG_SENDER")
    if (!matches(s) { it.code < 128 } || s.length != 42 || !s.startsWith("0x") ||
        !s.substring(2).lowercase().all(::isHex)) {
        fail("invalid sender")
    }
    return s.substring(2, 30).lowercase()
}

fun dbInt(key: String): Int = env("DB_$key").toIntOrNull() ?: 0

fun requireOwner(id: String) {
    if (env("DB_OWNER") != id) {
        fail("not owner")
    }
}

fun tallyLine(): String = "OUT=result: yes=${dbInt("YES")} no=${dbInt("NO")}"

fun requireOpen() {
    if (env("DB_OPEN") != "1") {
        fail("voting closed")
    }
}

fun construct(id: String) {
    emit("DBW=OWNER=$id", "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0")
}

fun main() {
    val args = process.argv.slice(2) as Array<String>
    val initialized = env("DB_QVM_INITIALIZED") == "true"
    if (args.size == 1 && args[0] == "construct") {
        if (initialized) {
            fail("already initialized")
        }
        construct(senderId())
        return
    }
    if (!initialized) {
        fail("not initialized")
    }
    val method = if (args.size > 0) args[0] else ""
    when {
        method == "vote" && args.size == 2 -> {
            val id = senderId()
            val choice = args[1]
            val total = when (choice) {
                "yes" -> "YES"
                "no" -> "NO"
                else -> fail("invalid choice")
            }
            requireOpen()
            if (env("DB_VT_$id") != "") {
                fail("already voted")
            }
            val n = dbInt(total)
            if (n >= MAX_VALUE) {
                fail("overflow")
            }
            emit("OUT=vote: $choice", "DBW=VT_$id=$choice", "DBW=$total=${n + 1}")
        }
        method == "close" && args.size == 1 -> {
            requireOwner(senderId())
            requireOpen()
            emit(tallyLine(), "DBW=OPEN=0")
        }
        method == "tally" && args.size == 1 -> emit(tallyLine())
        else -> fail("unknown command")
    }
}
