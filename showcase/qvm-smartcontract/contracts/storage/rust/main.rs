// storage: an owned single-value store. See contracts/qvm/README.md.
use std::env;
use std::process;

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

fn value(s: &str) -> &str {
    let allowed = |c: u8| c.is_ascii_alphanumeric() || c == b'_' || c == b'.' || c == b'-';
    if s.is_empty()
        || s.len() > 32
        || s.starts_with("0x")
        || s.starts_with("0X")
        || !s.bytes().all(allowed)
    {
        fail("invalid value");
    }
    s
}

fn construct(id: &str) {
    emit(&[format!("DBW=OWNER={}", id), "DBW=VERSION=0".to_string()]);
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
        ("set", 2) => {
            require_owner(&sender_id());
            let v = value(&args[1]);
            emit(&[
                format!("OUT=value: {}", v),
                format!("DBW=VALUE={}", v),
                format!("DBW=VERSION={}", db_int("VERSION") + 1),
            ]);
        }
        ("get", 1) => {
            let mut v = db("VALUE");
            if v.is_empty() {
                v = "none".to_string();
            }
            emit(&[format!("OUT=value: {}", v)]);
        }
        ("transferOwnership", 2) => {
            require_owner(&sender_id());
            let to = account(&args[1]);
            emit(&[format!("OUT=owner: {}", to), format!("DBW=OWNER={}", to)]);
        }
        _ => fail("unknown command"),
    }
}
