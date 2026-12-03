// token: a minimal fungible token. See contracts/qvm/README.md.
external val process: dynamic

const val MAX_VALUE = 1000000000
const val INITIAL_SUPPLY = 1000000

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

fun account(s: String): String {
    if (!matches(s, ::isHex) || s.length != 28) {
        fail("invalid account")
    }
    return s
}

fun amount(s: String): Int {
    if (!matches(s) { it in '0'..'9' } || s.length < 1 || s.length > 10 || s[0] == '0' ||
        s.toLong() > MAX_VALUE) {
        fail("invalid amount")
    }
    return s.toInt()
}

fun write(key: String, n: Int): String = "DBW=$key=$n"

fun construct(id: String) {
    emit("DBW=OWNER=$id", write("SUPPLY", INITIAL_SUPPLY), write("BAL_$id", INITIAL_SUPPLY))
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
        method == "transfer" && args.size == 3 -> {
            val from = senderId()
            val to = account(args[1])
            val amt = amount(args[2])
            if (to == from) {
                fail("self transfer")
            }
            val fromBal = dbInt("BAL_$from")
            val toBal = dbInt("BAL_$to")
            if (fromBal < amt) {
                fail("insufficient balance")
            }
            if (toBal > MAX_VALUE - amt) {
                fail("overflow")
            }
            emit("OUT=transfer: $from $to $amt",
                write("BAL_$from", fromBal - amt), write("BAL_$to", toBal + amt))
        }
        method == "mint" && args.size == 3 -> {
            requireOwner(senderId())
            val to = account(args[1])
            val amt = amount(args[2])
            val supply = dbInt("SUPPLY")
            val toBal = dbInt("BAL_$to")
            if (supply > MAX_VALUE - amt || toBal > MAX_VALUE - amt) {
                fail("overflow")
            }
            emit("OUT=mint: $to $amt", write("SUPPLY", supply + amt), write("BAL_$to", toBal + amt))
        }
        method == "burn" && args.size == 2 -> {
            val from = senderId()
            val amt = amount(args[1])
            val bal = dbInt("BAL_$from")
            if (bal < amt) {
                fail("insufficient balance")
            }
            val supply = maxOf(dbInt("SUPPLY") - amt, 0)
            emit("OUT=burn: $from $amt", write("SUPPLY", supply), write("BAL_$from", bal - amt))
        }
        method == "balanceOf" && args.size == 2 -> {
            val id = account(args[1])
            emit("OUT=balance: ${dbInt("BAL_$id")}")
        }
        method == "totalSupply" && args.size == 1 -> emit("OUT=supply: ${dbInt("SUPPLY")}")
        else -> fail("unknown command")
    }
}
