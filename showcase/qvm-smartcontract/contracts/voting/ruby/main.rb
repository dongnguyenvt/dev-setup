# voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.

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

def result
  "OUT=result: yes=" + db_int("YES").to_s + " no=" + db_int("NO").to_s
end

def require_open
  fail("voting closed") unless getenv("DB_OPEN") == "1"
end

def construct(sender)
  emit("DBW=OWNER=" + sender, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0")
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
  if method == "vote" && args.length == 2
    sender = sender_id
    choice = args[1]
    total = ""
    if choice == "yes"
      total = "YES"
    elsif choice == "no"
      total = "NO"
    else
      fail("invalid choice")
    end
    require_open
    fail("already voted") unless getenv("DB_VT_" + sender).empty?
    n = db_int(total)
    fail("overflow") if n >= MAX_VALUE
    emit("OUT=vote: " + choice, "DBW=VT_" + sender + "=" + choice, "DBW=" + total + "=" + (n + 1).to_s)
  elsif method == "close" && args.length == 1
    require_owner(sender_id)
    require_open
    emit(result, "DBW=OPEN=0")
  elsif method == "tally" && args.length == 1
    emit(result)
  else
    fail("unknown command")
  end
end

main(ARGV)
