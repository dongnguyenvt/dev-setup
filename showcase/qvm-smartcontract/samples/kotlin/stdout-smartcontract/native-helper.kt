class stringHelper {
    var a: List<String> = listOf()
    fun add(s: String) {
        a = a+s
    }
    fun getArray(): Array<String> {
       return a.toTypedArray()
    }
}
