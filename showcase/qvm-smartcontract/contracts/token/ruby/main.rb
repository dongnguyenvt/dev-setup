# token: a minimal fungible token. See contracts/qvm/README.md.

MAX_VALUE = 1000000000
DIGITS = "0123456789"
HEX = DIGITS + "abcdef"
INITIAL_SUPPLY = 1000000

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

def amount(s)
  ok = s.bytesize >= 1 && s.bytesize <= 10 && !s.start_with?("0") && only(s, DIGITS) && s.to_i <= MAX_VALUE
  fail("invalid amount") unless ok
  s.to_i
end

def write(key, n)
  "DBW=" + key + "=" + n.to_s
end

def construct(sender)
  emit("DBW=OWNER=" + sender, write("SUPPLY", INITIAL_SUPPLY), write("BAL_" + sender, INITIAL_SUPPLY))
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
  if method == "transfer" && args.length == 3
    sender = sender_id
    to = account(args[1])
    amt = amount(args[2])
    fail("self transfer") if to == sender
    from_bal = db_int("BAL_" + sender)
    to_bal = db_int("BAL_" + to)
    fail("insufficient balance") if from_bal < amt
    fail("overflow") if to_bal > MAX_VALUE - amt
    emit("OUT=transfer: " + sender + " " + to + " " + amt.to_s,
         write("BAL_" + sender, from_bal - amt), write("BAL_" + to, to_bal + amt))
  elsif method == "mint" && args.length == 3
    require_owner(sender_id)
    to = account(args[1])
    amt = amount(args[2])
    supply = db_int("SUPPLY")
    to_bal = db_int("BAL_" + to)
    fail("overflow") if supply > MAX_VALUE - amt || to_bal > MAX_VALUE - amt
    emit("OUT=mint: " + to + " " + amt.to_s, write("SUPPLY", supply + amt), write("BAL_" + to, to_bal + amt))
  elsif method == "burn" && args.length == 2
    sender = sender_id
    amt = amount(args[1])
    bal = db_int("BAL_" + sender)
    fail("insufficient balance") if bal < amt
    supply = db_int("SUPPLY") - amt
    supply = 0 if supply < 0
    emit("OUT=burn: " + sender + " " + amt.to_s, write("SUPPLY", supply), write("BAL_" + sender, bal - amt))
  elsif method == "balanceOf" && args.length == 2
    owner = account(args[1])
    emit("OUT=balance: " + db_int("BAL_" + owner).to_s)
  elsif method == "totalSupply" && args.length == 1
    emit("OUT=supply: " + db_int("SUPPLY").to_s)
  else
    fail("unknown command")
  end
end

main(ARGV)
