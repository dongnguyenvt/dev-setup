// storage: an owned single-value store. See contracts/qvm/README.md.
external val process: dynamic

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

fun isValueChar(c: Char): Boolean =
    c in '0'..'9' || c in 'a'..'z' || c in 'A'..'Z' || c == '_' || c == '.' || c == '-'

fun checkValue(s: String): String {
    if (!matches(s, ::isValueChar) || s.length < 1 || s.length > 32 ||
        s.startsWith("0x") || s.startsWith("0X")) {
        fail("invalid value")
    }
    return s
}

fun construct(id: String) {
    emit("DBW=OWNER=$id", "DBW=VERSION=0")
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
        method == "set" && args.size == 2 -> {
            requireOwner(senderId())
            val v = checkValue(args[1])
            emit("OUT=value: $v", "DBW=VALUE=$v", "DBW=VERSION=${dbInt("VERSION") + 1}")
        }
        method == "get" && args.size == 1 -> {
            val v = env("DB_VALUE").ifEmpty { "none" }
            emit("OUT=value: $v")
        }
        method == "transferOwnership" && args.size == 2 -> {
            requireOwner(senderId())
            val to = account(args[1])
            emit("OUT=owner: $to", "DBW=OWNER=$to")
        }
        else -> fail("unknown command")
    }
}
