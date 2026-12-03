<?php
// token: a minimal fungible token. See contracts/qvm/README.md.

define("MAX_VALUE", 1000000000);
define("INITIAL_SUPPLY", 1000000);

function fail($msg) {
  fwrite(STDERR, "error: " . $msg . "\n");
  exit(1);
}

function emit($lines) {
  foreach ($lines as $line) {
    echo $line . "\n";
  }
}

function env_str($name) {
  $v = getenv($name);
  // PH7: an empty string from getenv is not === "", so return a literal.
  if ($v === false || strlen($v) === 0) {
    return "";
  }
  return $v;
}

function only_chars($s, $set) {
  $len = strlen($s);
  for ($i = 0; $i < $len; $i++) {
    if (strpos($set, $s[$i]) === false) {
      return false;
    }
  }
  return true;
}

function is_hex($s) {
  return only_chars($s, "0123456789abcdef");
}

function sender_id() {
  $s = env_str("MSG_SENDER");
  if (strlen($s) !== 42 || substr($s, 0, 2) !== "0x" || !is_hex(strtolower(substr($s, 2, 40)))) {
    fail("invalid sender");
  }
  return strtolower(substr($s, 2, 28));
}

function db_int($key) {
  return (int)env_str("DB_" . $key);
}

function require_owner($id) {
  if (env_str("DB_OWNER") !== $id) {
    fail("not owner");
  }
}

function account($s) {
  if (strlen($s) !== 28 || !is_hex($s)) {
    fail("invalid account");
  }
  return $s;
}

function amount($s) {
  $len = strlen($s);
  if ($len < 1 || $len > 10 || !only_chars($s, "0123456789")) {
    fail("invalid amount");
  }
  if (substr($s, 0, 1) === "0" || (int)$s > MAX_VALUE) {
    fail("invalid amount");
  }
  return (int)$s;
}

function db_write($key, $n) {
  return "DBW=" . $key . "=" . $n;
}

function construct($id) {
  emit(array("DBW=OWNER=" . $id, db_write("SUPPLY", INITIAL_SUPPLY), db_write("BAL_" . $id, INITIAL_SUPPLY)));
}

function main($args) {
  $n = count($args);
  $method = $n > 0 ? $args[0] : "";
  $initialized = env_str("DB_QVM_INITIALIZED") === "true";
  if ($n === 1 && $method === "construct") {
    if ($initialized) {
      fail("already initialized");
    }
    construct(sender_id());
    return;
  }
  if (!$initialized) {
    fail("not initialized");
  }
  if ($method === "transfer" && $n === 3) {
    $from = sender_id();
    $to = account($args[1]);
    $amt = amount($args[2]);
    if ($to === $from) {
      fail("self transfer");
    }
    $fromBal = db_int("BAL_" . $from);
    $toBal = db_int("BAL_" . $to);
    if ($fromBal < $amt) {
      fail("insufficient balance");
    }
    if ($toBal > MAX_VALUE - $amt) {
      fail("overflow");
    }
    emit(array("OUT=transfer: " . $from . " " . $to . " " . $amt,
      db_write("BAL_" . $from, $fromBal - $amt), db_write("BAL_" . $to, $toBal + $amt)));
  }
  else if ($method === "mint" && $n === 3) {
    require_owner(sender_id());
    $to = account($args[1]);
    $amt = amount($args[2]);
    $supply = db_int("SUPPLY");
    $toBal = db_int("BAL_" . $to);
    if ($supply > MAX_VALUE - $amt || $toBal > MAX_VALUE - $amt) {
      fail("overflow");
    }
    emit(array("OUT=mint: " . $to . " " . $amt, db_write("SUPPLY", $supply + $amt), db_write("BAL_" . $to, $toBal + $amt)));
  }
  else if ($method === "burn" && $n === 2) {
    $from = sender_id();
    $amt = amount($args[1]);
    $bal = db_int("BAL_" . $from);
    if ($bal < $amt) {
      fail("insufficient balance");
    }
    $supply = db_int("SUPPLY") - $amt;
    if ($supply < 0) {
      $supply = 0;
    }
    emit(array("OUT=burn: " . $from . " " . $amt, db_write("SUPPLY", $supply), db_write("BAL_" . $from, $bal - $amt)));
  }
  else if ($method === "balanceOf" && $n === 2) {
    $id = account($args[1]);
    emit(array("OUT=balance: " . db_int("BAL_" . $id)));
  }
  else if ($method === "totalSupply" && $n === 1) {
    emit(array("OUT=supply: " . db_int("SUPPLY")));
  }
  else {
    fail("unknown command");
  }
}

$args = array();
for ($i = 1; $i < count($argv); $i++) {
  $args[] = $argv[$i];
}
main($args);
