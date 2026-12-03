import platform.posix.getenv
import platform.posix.fdopen
import platform.posix.fprintf
import platform.posix.fflush
import kotlinx.cinterop.toKString
import kotlin.system.exitProcess

var STDERR = fdopen(2, "w")

fun errorln(message: String) {
    fprintf(STDERR, message + "\n")
    fflush(STDERR)
}

fun atoi(v: String?): Int {
    return try {
        v?.toInt() ?: 0
    } catch (e: NumberFormatException) {
        0
    }
}

fun main(args: Array<String>) {
    // THIS SAMPLE ONLY SUPPORTS THE "register" FUNCTION
    if (args.size == 2 && args[0] == "register") {
        // GET THE CURRENT USER'S NAME
        // OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
        val previousName = getenv("DB_USER_CURRENT")?.toKString() ?: "unknown"
        // GET THE TOTAL USER COUNT
        val totalUserCount = atoi(getenv("DB_TOTALUSERS")?.toKString())
        // WRITE PREVIOUS USER NAME TO STDOUT
        println("OUT=prevname: $previousName")
        // UPDATE CURRENT USER NAME BY WRITING IT TO DB
        println("DBW=USER_CURRENT=${args[1]}")
        // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
        println("DBW=USER_${totalUserCount}=${args[1]}")
        // INCREMENT THE TOTAL USER COUNT
        println("DBW=TOTALUSERS=${totalUserCount+1}")
        exitProcess(0)
    }
    if (args.size >= 2) {
        errorln("Wrong CMD: ${args[0]}")
        exitProcess(1)
    }
    errorln("Wrong args!")
    exitProcess(1)
}
