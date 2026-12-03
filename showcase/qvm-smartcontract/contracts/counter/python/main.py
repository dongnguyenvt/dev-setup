# counter: a shared counter. See contracts/qvm/README.md.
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


def set_count(n):
    emit("OUT=count: " + str(n), "DBW=COUNT=" + str(n))


def construct(sender):
    emit("DBW=OWNER=" + sender, "DBW=COUNT=0")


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
    if method == "increment" and len(args) == 1:
        n = db_int("COUNT")
        if n >= MAX_VALUE:
            fail("overflow")
        set_count(n + 1)
    elif method == "decrement" and len(args) == 1:
        n = db_int("COUNT")
        if n <= 0:
            fail("underflow")
        set_count(n - 1)
    elif method == "get" and len(args) == 1:
        emit("OUT=count: " + str(db_int("COUNT")))
    elif method == "reset" and len(args) == 1:
        require_owner(sender_id())
        set_count(0)
    else:
        fail("unknown command")


# gpython exits 0 on an uncaught exception, so turn any into a failure.
try:
    main(sys.argv[1:])
except Exception:
    fail("internal error")
