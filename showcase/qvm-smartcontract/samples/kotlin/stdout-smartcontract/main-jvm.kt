import kotlin.system.exitProcess

fun atoi(v: String?): Int {
    return try {
        v?.toInt() ?: 0
    } catch (e: NumberFormatException) {
        0
    }
}

class contract {
    companion object {
        @JvmStatic fun main(args : Array<String>) {
            // THIS SAMPLE ONLY SUPPORTS THE "register" FUNCTION
            if (args.size == 2 && args[0] == "register") {
                // GET THE CURRENT USER'S NAME
                // OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
                val previousName = System.getenv("DB_USER_CURRENT") ?: "unknown"
                // GET THE TOTAL USER COUNT
                val totalUserCount = atoi(System.getenv("DB_TOTALUSERS"))
                // WRITE PREVIOUS USER NAME TO STDOUT
                println("OUT=prevname: $previousName")
                // UPDATE CURRENT USER NAME BY WRITING IT TO DB
                println("DBW=USER_CURRENT=${args[1]}")
                // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
                println("DBW=USER_${totalUserCount}=${args[1]}")
                // INCREMENT THE TOTAL USER COUNT
                println("DBW=TOTALUSERS=${totalUserCount+1}")
                System.exit(0)
            }
            if (args.size >= 2) {
                System.err.println("Wrong CMD: ${args[0]}")
                exitProcess(1)
            }
            System.err.println("Wrong args!")
            System.exit(1)
        }
    }
}
