// token: a minimal fungible token. See contracts/qvm/README.md.
use std::env;
use std::process;

const MAX_VALUE: i64 = 1000000000;
const INITIAL_SUPPLY: i64 = 1000000;

fn fail(msg: &str) -> ! {
    eprintln!("error: {}", msg);
    process::exit(1);
}

fn emit(lines: &[String]) {
    for line in lines {
        println!("{}", line);
    }
}

fn is_hex(s: &str) -> bool {
    s.bytes().all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
}

fn get_env(key: &str) -> String {
    env::var(key).unwrap_or_default()
}

fn sender_id() -> String {
    let sender = get_env("MSG_SENDER");
    let hex = sender.strip_prefix("0x").unwrap_or("").to_ascii_lowercase();
    if hex.len() != 40 || !is_hex(&hex) {
        fail("invalid sender");
    }
    hex[..28].to_string()
}

fn db(key: &str) -> String {
    get_env(&format!("DB_{}", key))
}

fn db_int(key: &str) -> i64 {
    db(key).parse().unwrap_or(0)
}

fn require_owner(id: &str) {
    if db("OWNER") != id {
        fail("not owner");
    }
}

fn account(s: &str) -> &str {
    if s.len() != 28 || !is_hex(s) {
        fail("invalid account");
    }
    s
}

fn amount(s: &str) -> i64 {
    if s.is_empty() || s.len() > 10 || s.starts_with('0') || !s.bytes().all(|c| c.is_ascii_digit()) {
        fail("invalid amount");
    }
    match s.parse() {
        Ok(n) if n <= MAX_VALUE => n,
        _ => fail("invalid amount"),
    }
}

fn balance(id: &str) -> i64 {
    db_int(&format!("BAL_{}", id))
}

fn write(key: &str, n: i64) -> String {
    format!("DBW={}={}", key, n)
}

fn write_balance(id: &str, n: i64) -> String {
    write(&format!("BAL_{}", id), n)
}

fn construct(id: &str) {
    emit(&[
        format!("DBW=OWNER={}", id),
        write("SUPPLY", INITIAL_SUPPLY),
        write_balance(id, INITIAL_SUPPLY),
    ]);
}

fn main() {
    // A non-UTF-8 argument becomes U+FFFD, which no check accepts.
    let args: Vec<String> = env::args_os()
        .skip(1)
        .map(|a| a.to_string_lossy().into_owned())
        .collect();
    let initialized = db("QVM_INITIALIZED") == "true";
    if args.len() == 1 && args[0] == "construct" {
        if initialized {
            fail("already initialized");
        }
        construct(&sender_id());
        return;
    }
    if !initialized {
        fail("not initialized");
    }
    let method = args.first().map(String::as_str).unwrap_or("");
    match (method, args.len()) {
        ("transfer", 3) => {
            let from = sender_id();
            let to = account(&args[1]);
            let amt = amount(&args[2]);
            if to == from {
                fail("self transfer");
            }
            let from_bal = balance(&from);
            let to_bal = balance(to);
            if from_bal < amt {
                fail("insufficient balance");
            }
            if to_bal > MAX_VALUE - amt {
                fail("overflow");
            }
            emit(&[
                format!("OUT=transfer: {} {} {}", from, to, amt),
                write_balance(&from, from_bal - amt),
                write_balance(to, to_bal + amt),
            ]);
        }
        ("mint", 3) => {
            require_owner(&sender_id());
            let to = account(&args[1]);
            let amt = amount(&args[2]);
            let supply = db_int("SUPPLY");
            let to_bal = balance(to);
            if supply > MAX_VALUE - amt || to_bal > MAX_VALUE - amt {
                fail("overflow");
            }
            emit(&[
                format!("OUT=mint: {} {}", to, amt),
                write("SUPPLY", supply + amt),
                write_balance(to, to_bal + amt),
            ]);
        }
        ("burn", 2) => {
            let from = sender_id();
            let amt = amount(&args[1]);
            let bal = balance(&from);
            if bal < amt {
                fail("insufficient balance");
            }
            let supply = (db_int("SUPPLY") - amt).max(0);
            emit(&[
                format!("OUT=burn: {} {}", from, amt),
                write("SUPPLY", supply),
                write_balance(&from, bal - amt),
            ]);
        }
        ("balanceOf", 2) => {
            let id = account(&args[1]);
            emit(&[format!("OUT=balance: {}", balance(id))]);
        }
        ("totalSupply", 1) => emit(&[format!("OUT=supply: {}", db_int("SUPPLY"))]),
        _ => fail("unknown command"),
    }
}
