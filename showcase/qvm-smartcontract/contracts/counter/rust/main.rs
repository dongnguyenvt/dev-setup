// counter: a shared counter. See contracts/qvm/README.md.
use std::env;
use std::process;

const MAX_VALUE: i64 = 1000000000;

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

fn set_count(n: i64) {
    emit(&[format!("OUT=count: {}", n), format!("DBW=COUNT={}", n)]);
}

fn construct(id: &str) {
    emit(&[format!("DBW=OWNER={}", id), "DBW=COUNT=0".to_string()]);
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
        ("increment", 1) => {
            let n = db_int("COUNT");
            if n >= MAX_VALUE {
                fail("overflow");
            }
            set_count(n + 1);
        }
        ("decrement", 1) => {
            let n = db_int("COUNT");
            if n <= 0 {
                fail("underflow");
            }
            set_count(n - 1);
        }
        ("get", 1) => emit(&[format!("OUT=count: {}", db_int("COUNT"))]),
        ("reset", 1) => {
            require_owner(&sender_id());
            set_count(0);
        }
        _ => fail("unknown command"),
    }
}
