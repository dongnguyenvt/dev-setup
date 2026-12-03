<?php
// storage: an owned single-value store. See contracts/qvm/README.md.

define("MAX_VALUE", 1000000000);
define("VALUE_CHARS", "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.-");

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

function value_arg($s) {
  $len = strlen($s);
  if ($len < 1 || $len > 32 || !only_chars($s, VALUE_CHARS)) {
    fail("invalid value");
  }
  $prefix = substr($s, 0, 2);
  if ($prefix === "0x" || $prefix === "0X") {
    fail("invalid value");
  }
  return $s;
}

function construct($id) {
  emit(array("DBW=OWNER=" . $id, "DBW=VERSION=0"));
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
  if ($method === "set" && $n === 2) {
    require_owner(sender_id());
    $v = value_arg($args[1]);
    emit(array("OUT=value: " . $v, "DBW=VALUE=" . $v, "DBW=VERSION=" . (db_int("VERSION") + 1)));
  }
  else if ($method === "get" && $n === 1) {
    $v = env_str("DB_VALUE");
    if ($v === "") {
      $v = "none";
    }
    emit(array("OUT=value: " . $v));
  }
  else if ($method === "transferOwnership" && $n === 2) {
    require_owner(sender_id());
    $to = account($args[1]);
    emit(array("OUT=owner: " . $to, "DBW=OWNER=" . $to));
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
