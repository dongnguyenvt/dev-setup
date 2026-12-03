# voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
import os
import sys

MAX_VALUE = 1000000000
DIGITS = "0123456789"
HEX = DIGITS + "abcdef"


def fail(msg):
    sys.stderr.write("error: " + msg + "\n")
    sys.exit(1)


def emit(*lines):
    for line in lines:
        sys.stdout.write(line + "\n")


def getenv(key):
    return os.getenv(key) or ""


def only(s, allowed):
    for c in s:
        if c not in allowed:
            return False
    return True


def sender_id():
    s = getenv("MSG_SENDER")
    if len(s) != 42 or not s.startswith("0x") or not only(s[2:], HEX + "ABCDEF"):
        fail("invalid sender")
    return s[2:30].lower()


def db_int(key):
    s = getenv("DB_" + key)
    if s == "" or not only(s, DIGITS):
        return 0
    return int(s)


def require_owner(sender):
    if getenv("DB_OWNER") != sender:
        fail("not owner")


def result():
    return "OUT=result: yes=" + str(db_int("YES")) + " no=" + str(db_int("NO"))


def require_open():
    if getenv("DB_OPEN") != "1":
        fail("voting closed")


def construct(sender):
    emit("DBW=OWNER=" + sender, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0")


def main(args):
    initialized = getenv("DB_QVM_INITIALIZED") == "true"
    if len(args) == 1 and args[0] == "construct":
        if initialized:
            fail("already initialized")
        construct(sender_id())
        return
    if not initialized:
        fail("not initialized")
    method = ""
    if len(args) > 0:
        method = args[0]
    if method == "vote" and len(args) == 2:
        sender = sender_id()
        choice = args[1]
        total = ""
        if choice == "yes":
            total = "YES"
        elif choice == "no":
            total = "NO"
        else:
            fail("invalid choice")
        require_open()
        if getenv("DB_VT_" + sender) != "":
            fail("already voted")
        n = db_int(total)
        if n >= MAX_VALUE:
            fail("overflow")
        emit("OUT=vote: " + choice, "DBW=VT_" + sender + "=" + choice, "DBW=" + total + "=" + str(n + 1))
    elif method == "close" and len(args) == 1:
        require_owner(sender_id())
        require_open()
        emit(result(), "DBW=OPEN=0")
    elif method == "tally" and len(args) == 1:
        emit(result())
    else:
        fail("unknown command")


# gpython exits 0 on an uncaught exception, so turn any into a failure.
try:
    main(sys.argv[1:])
except Exception:
    fail("internal error")
