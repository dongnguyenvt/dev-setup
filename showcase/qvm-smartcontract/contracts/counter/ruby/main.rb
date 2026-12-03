# counter: a shared counter. See contracts/qvm/README.md.

MAX_VALUE = 1000000000
DIGITS = "0123456789"
HEX = DIGITS + "abcdef"

def fail(msg)
  STDERR.write("error: " + msg + "\n")
  exit(1)
end

def emit(*lines)
  lines.each { |line| STDOUT.write(line + "\n") }
end

def getenv(key)
  ENV[key] || ""
end

def only(s, allowed)
  s.each_char.all? { |c| allowed.include?(c) }
end

def sender_id
  s = getenv("MSG_SENDER")
  fail("invalid sender") unless s.bytesize == 42 && s.start_with?("0x") && only(s[2, 40], HEX + "ABCDEF")
  s[2, 28].downcase
end

def db_int(key)
  s = getenv("DB_" + key)
  only(s, DIGITS) ? s.to_i : 0
end

def require_owner(sender)
  fail("not owner") unless getenv("DB_OWNER") == sender
end

def set_count(n)
  emit("OUT=count: " + n.to_s, "DBW=COUNT=" + n.to_s)
end

def construct(sender)
  emit("DBW=OWNER=" + sender, "DBW=COUNT=0")
end

def main(args)
  initialized = getenv("DB_QVM_INITIALIZED") == "true"
  if args.length == 1 && args[0] == "construct"
    fail("already initialized") if initialized
    construct(sender_id)
    return
  end
  fail("not initialized") unless initialized
  method = args[0] || ""
  if method == "increment" && args.length == 1
    n = db_int("COUNT")
    fail("overflow") if n >= MAX_VALUE
    set_count(n + 1)
  elsif method == "decrement" && args.length == 1
    n = db_int("COUNT")
    fail("underflow") if n <= 0
    set_count(n - 1)
  elsif method == "get" && args.length == 1
    emit("OUT=count: " + db_int("COUNT").to_s)
  elsif method == "reset" && args.length == 1
    require_owner(sender_id)
    set_count(0)
  else
    fail("unknown command")
  end
end

main(ARGV)
