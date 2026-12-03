<?php
// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.

define("MAX_VALUE", 1000000000);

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

function result() {
  return "OUT=result: yes=" . db_int("YES") . " no=" . db_int("NO");
}

function require_open() {
  if (env_str("DB_OPEN") !== "1") {
    fail("voting closed");
  }
}

function construct($id) {
  emit(array("DBW=OWNER=" . $id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0"));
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
  if ($method === "vote" && $n === 2) {
    $id = sender_id();
    $choice = $args[1];
    $total = "";
    if ($choice === "yes") {
      $total = "YES";
    } else if ($choice === "no") {
      $total = "NO";
    } else {
      fail("invalid choice");
    }
    require_open();
    if (env_str("DB_VT_" . $id) !== "") {
      fail("already voted");
    }
    $count = db_int($total);
    if ($count >= MAX_VALUE) {
      fail("overflow");
    }
    emit(array("OUT=vote: " . $choice, "DBW=VT_" . $id . "=" . $choice, "DBW=" . $total . "=" . ($count + 1)));
  }
  else if ($method === "close" && $n === 1) {
    require_owner(sender_id());
    require_open();
    emit(array(result(), "DBW=OPEN=0"));
  }
  else if ($method === "tally" && $n === 1) {
    emit(array(result()));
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
