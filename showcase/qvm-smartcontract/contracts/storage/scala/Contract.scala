// storage: an owned single-value store. See contracts/qvm/README.md.
object Contract {
  val MaxValue = 1000000000

  def fail(msg: String): Nothing = {
    System.err.print("error: " + msg + "\n")
    System.err.flush()
    sys.exit(1)
  }

  def emit(lines: String*): Unit = {
    for (line <- lines) {
      System.out.print(line + "\n")
    }
    System.out.flush()
  }

  def env(key: String): String = {
    // Not System.getenv(key): scala-native upper-cases that key, which breaks
    // keys with an account id, such as DB_BAL_<id>.
    val v = System.getenv().get(key)
    if (v == null) "" else v
  }

  def isDigit(c: Char): Boolean = c >= '0' && c <= '9'

  def isHex(s: String): Boolean =
    s.forall(c => isDigit(c) || c >= 'a' && c <= 'f')

  def senderID(): String = {
    val s = env("MSG_SENDER")
    if (s.length != 42 || !s.startsWith("0x") || !isHex(s.substring(2).toLowerCase)) {
      fail("invalid sender")
    }
    s.substring(2, 30).toLowerCase
  }

  def dbInt(key: String): Int = {
    try {
      env("DB_" + key).toInt
    } catch {
      case _: NumberFormatException => 0
    }
  }

  def requireOwner(id: String): Unit = {
    if (env("DB_OWNER") != id) {
      fail("not owner")
    }
  }

  def account(s: String): String = {
    if (s.length != 28 || !isHex(s)) {
      fail("invalid account")
    }
    s
  }

  def isValueChar(c: Char): Boolean =
    isDigit(c) || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_' || c == '.' || c == '-'

  def value(s: String): String = {
    if (s.length < 1 || s.length > 32 || s.startsWith("0x") || s.startsWith("0X") ||
        !s.forall(c => isValueChar(c))) {
      fail("invalid value")
    }
    s
  }

  def construct(id: String): Unit =
    emit("DBW=OWNER=" + id, "DBW=VERSION=0")

  def main(args: Array[String]): Unit = {
    val initialized = env("DB_QVM_INITIALIZED") == "true"
    if (args.length == 1 && args(0) == "construct") {
      if (initialized) {
        fail("already initialized")
      }
      construct(senderID())
      return
    }
    if (!initialized) {
      fail("not initialized")
    }
    val method = if (args.length > 0) args(0) else ""
    if (method == "set" && args.length == 2) {
      requireOwner(senderID())
      val v = value(args(1))
      emit("OUT=value: " + v, "DBW=VALUE=" + v, "DBW=VERSION=" + (dbInt("VERSION") + 1))
    } else if (method == "get" && args.length == 1) {
      var v = env("DB_VALUE")
      if (v.isEmpty) {
        v = "none"
      }
      emit("OUT=value: " + v)
    } else if (method == "transferOwnership" && args.length == 2) {
      requireOwner(senderID())
      val to = account(args(1))
      emit("OUT=owner: " + to, "DBW=OWNER=" + to)
    } else {
      fail("unknown command")
    }
  }
}
