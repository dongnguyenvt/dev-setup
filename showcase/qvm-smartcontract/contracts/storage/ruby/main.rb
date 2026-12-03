# storage: an owned single-value store. See contracts/qvm/README.md.

MAX_VALUE = 1000000000
DIGITS = "0123456789"
HEX = DIGITS + "abcdef"
VALUE_CHARS = HEX + "ABCDEF" + "ghijklmnopqrstuvwxyzGHIJKLMNOPQRSTUVWXYZ_.-"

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

def account(s)
  fail("invalid account") unless s.bytesize == 28 && only(s, HEX)
  s
end

def value(s)
  ok = s.bytesize >= 1 && s.bytesize <= 32 && !s.start_with?("0x", "0X") && only(s, VALUE_CHARS)
  fail("invalid value") unless ok
  s
end

def construct(sender)
  emit("DBW=OWNER=" + sender, "DBW=VERSION=0")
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
  if method == "set" && args.length == 2
    require_owner(sender_id)
    v = value(args[1])
    emit("OUT=value: " + v, "DBW=VALUE=" + v, "DBW=VERSION=" + (db_int("VERSION") + 1).to_s)
  elsif method == "get" && args.length == 1
    v = getenv("DB_VALUE")
    v = "none" if v.empty?
    emit("OUT=value: " + v)
  elsif method == "transferOwnership" && args.length == 2
    require_owner(sender_id)
    to = account(args[1])
    emit("OUT=owner: " + to, "DBW=OWNER=" + to)
  else
    fail("unknown command")
  end
end

main(ARGV)
