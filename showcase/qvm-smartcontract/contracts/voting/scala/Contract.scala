// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

  def result(): String = "OUT=result: yes=" + dbInt("YES") + " no=" + dbInt("NO")

  def requireOpen(): Unit = {
    if (env("DB_OPEN") != "1") {
      fail("voting closed")
    }
  }

  def construct(id: String): Unit =
    emit("DBW=OWNER=" + id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0")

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
    if (method == "vote" && args.length == 2) {
      val id = senderID()
      val choice = args(1)
      var total = ""
      if (choice == "yes") {
        total = "YES"
      } else if (choice == "no") {
        total = "NO"
      } else {
        fail("invalid choice")
      }
      requireOpen()
      if (!env("DB_VT_" + id).isEmpty) {
        fail("already voted")
      }
      val n = dbInt(total)
      if (n >= MaxValue) {
        fail("overflow")
      }
      emit("OUT=vote: " + choice, "DBW=VT_" + id + "=" + choice, "DBW=" + total + "=" + (n + 1))
    } else if (method == "close" && args.length == 1) {
      requireOwner(senderID())
      requireOpen()
      emit(result(), "DBW=OPEN=0")
    } else if (method == "tally" && args.length == 1) {
      emit(result())
    } else {
      fail("unknown command")
    }
  }
}
