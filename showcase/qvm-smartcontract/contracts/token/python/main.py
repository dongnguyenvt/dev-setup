# token: a minimal fungible token. See contracts/qvm/README.md.
import os
import sys

MAX_VALUE = 1000000000
DIGITS = "0123456789"
HEX = DIGITS + "abcdef"
INITIAL_SUPPLY = 1000000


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


def account(s):
    if len(s) != 28 or not only(s, HEX):
        fail("invalid account")
    return s


def amount(s):
    if len(s) < 1 or len(s) > 10 or s[0] == "0" or not only(s, DIGITS):
        fail("invalid amount")
    n = int(s)
    if n > MAX_VALUE:
        fail("invalid amount")
    return n


def write(key, n):
    return "DBW=" + key + "=" + str(n)


def construct(sender):
    emit("DBW=OWNER=" + sender, write("SUPPLY", INITIAL_SUPPLY), write("BAL_" + sender, INITIAL_SUPPLY))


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
    if method == "transfer" and len(args) == 3:
        sender = sender_id()
        to = account(args[1])
        amt = amount(args[2])
        if to == sender:
            fail("self transfer")
        from_bal = db_int("BAL_" + sender)
        to_bal = db_int("BAL_" + to)
        if from_bal < amt:
            fail("insufficient balance")
        if to_bal > MAX_VALUE - amt:
            fail("overflow")
        emit("OUT=transfer: " + sender + " " + to + " " + str(amt),
             write("BAL_" + sender, from_bal - amt), write("BAL_" + to, to_bal + amt))
    elif method == "mint" and len(args) == 3:
        require_owner(sender_id())
        to = account(args[1])
        amt = amount(args[2])
        supply = db_int("SUPPLY")
        to_bal = db_int("BAL_" + to)
        if supply > MAX_VALUE - amt or to_bal > MAX_VALUE - amt:
            fail("overflow")
        emit("OUT=mint: " + to + " " + str(amt), write("SUPPLY", supply + amt), write("BAL_" + to, to_bal + amt))
    elif method == "burn" and len(args) == 2:
        sender = sender_id()
        amt = amount(args[1])
        bal = db_int("BAL_" + sender)
        if bal < amt:
            fail("insufficient balance")
        supply = db_int("SUPPLY") - amt
        if supply < 0:
            supply = 0
        emit("OUT=burn: " + sender + " " + str(amt), write("SUPPLY", supply), write("BAL_" + sender, bal - amt))
    elif method == "balanceOf" and len(args) == 2:
        owner = account(args[1])
        emit("OUT=balance: " + str(db_int("BAL_" + owner)))
    elif method == "totalSupply" and len(args) == 1:
        emit("OUT=supply: " + str(db_int("SUPPLY")))
    else:
        fail("unknown command")


# gpython exits 0 on an uncaught exception, so turn any into a failure.
try:
    main(sys.argv[1:])
except Exception:
    fail("internal error")
