object Contract {

  private def getEnvWithDefault(key: String, default: String): String = {
    val env = System.getenv(key)
    if (env == null || env.isEmpty) {
      default
    } else {
      env
    }
  }

  private def toInt(s: String): Int = {
    try {
      s.toInt
    } catch {
      case _: Exception => 0
    }
  }

  private def constructor(): Int = {
    val initialized: String = getEnvWithDefault("DB_QVM_INITIALIZED", "unknown")
    if (initialized.equals("true")) {
      System.err.println("contract is already initialized")
      -1
    } else {
      System.out.println("DBW=QVM_INIT_MAXUSER=" + maxUser)
      0
    }
  }

  private def initialize(): Int = {
    val initialized: String = getEnvWithDefault("DB_QVM_INITIALIZED", "unknown")
    if (!initialized.equals("true")) {
      System.err.println("contract is not initialized")
      -1
    } else {
      maxUser = toInt(System.getenv("DB_QVM_INIT_MAXUSER"))
      0
    }
  }

  private var maxUser: Int = 100

  def main(args: Array[String]): Unit = {
    if (args.length == 1 && args(0).equals("construct")) {
      System.exit(constructor())
    } else {
      val ret = initialize()
      if (ret != 0) {
        System.exit(ret)
      }
    }
    if (args.length == 2 && args(0).equals("register")) {
      // GET THE CURRENT USER'S NAME
      // OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
      val previousName: String = getEnvWithDefault("DB_USER_CURRENT", "unknown")
      // GET THE TOTAL USER COUNT
      val totalUserCount = toInt(System.getenv("DB_TOTALUSERS"))
      if (totalUserCount + 1 > maxUser) {
        System.err.println("exceeded max user")
        System.exit(1)
      }
      // WRITE PREVIOUS USER NAME TO STDOUT
      System.out.println("OUT=prevname: " + previousName)
      // UPDATE CURRENT USER NAME BY WRITING IT TO DB
      System.out.println("DBW=USER_CURRENT=" + args(1))
      // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
      System.out.println("DBW=USER_" + totalUserCount + "=" + args(1))
      // INCREMENT THE TOTAL USER COUNT
      System.out.println("DBW=TOTALUSERS=" + (totalUserCount + 1))
      return
    }

    if (args.length >= 1) {
      System.err.println("Wrong CMD: " + args(0))
      System.exit(1)
    }
    System.err.println("Wrong args!")
    System.exit(1)
  }

}
