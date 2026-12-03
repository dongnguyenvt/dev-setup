// token: a minimal fungible token. See contracts/qvm/README.md.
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

  val InitialSupply = 1000000

  def amount(s: String): Int = {
    if (s.length < 1 || s.length > 10 || s.charAt(0) == '0' || !s.forall(c => isDigit(c))) {
      fail("invalid amount")
    }
    val n = s.toLong
    if (n > MaxValue) {
      fail("invalid amount")
    }
    n.toInt
  }

  def write(key: String, n: Int): String = "DBW=" + key + "=" + n

  def construct(id: String): Unit =
    emit("DBW=OWNER=" + id, write("SUPPLY", InitialSupply), write("BAL_" + id, InitialSupply))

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
    if (method == "transfer" && args.length == 3) {
      val from = senderID()
      val to = account(args(1))
      val amt = amount(args(2))
      if (to == from) {
        fail("self transfer")
      }
      val fromBal = dbInt("BAL_" + from)
      val toBal = dbInt("BAL_" + to)
      if (fromBal < amt) {
        fail("insufficient balance")
      }
      if (toBal > MaxValue - amt) {
        fail("overflow")
      }
      emit("OUT=transfer: " + from + " " + to + " " + amt,
        write("BAL_" + from, fromBal - amt), write("BAL_" + to, toBal + amt))
    } else if (method == "mint" && args.length == 3) {
      requireOwner(senderID())
      val to = account(args(1))
      val amt = amount(args(2))
      val supply = dbInt("SUPPLY")
      val toBal = dbInt("BAL_" + to)
      if (supply > MaxValue - amt || toBal > MaxValue - amt) {
        fail("overflow")
      }
      emit("OUT=mint: " + to + " " + amt, write("SUPPLY", supply + amt), write("BAL_" + to, toBal + amt))
    } else if (method == "burn" && args.length == 2) {
      val from = senderID()
      val amt = amount(args(1))
      val bal = dbInt("BAL_" + from)
      if (bal < amt) {
        fail("insufficient balance")
      }
      var supply = dbInt("SUPPLY") - amt
      if (supply < 0) {
        supply = 0
      }
      emit("OUT=burn: " + from + " " + amt, write("SUPPLY", supply), write("BAL_" + from, bal - amt))
    } else if (method == "balanceOf" && args.length == 2) {
      val id = account(args(1))
      emit("OUT=balance: " + dbInt("BAL_" + id))
    } else if (method == "totalSupply" && args.length == 1) {
      emit("OUT=supply: " + dbInt("SUPPLY"))
    } else {
      fail("unknown command")
    }
  }
}
