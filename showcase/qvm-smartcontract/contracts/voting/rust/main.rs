// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

fn result() -> String {
    format!("OUT=result: yes={} no={}", db_int("YES"), db_int("NO"))
}

fn require_open() {
    if db("OPEN") != "1" {
        fail("voting closed");
    }
}

fn construct(id: &str) {
    emit(&[
        format!("DBW=OWNER={}", id),
        "DBW=OPEN=1".to_string(),
        "DBW=YES=0".to_string(),
        "DBW=NO=0".to_string(),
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
        ("vote", 2) => {
            let id = sender_id();
            let choice = args[1].as_str();
            let total = match choice {
                "yes" => "YES",
                "no" => "NO",
                _ => fail("invalid choice"),
            };
            require_open();
            if !db(&format!("VT_{}", id)).is_empty() {
                fail("already voted");
            }
            let n = db_int(total);
            if n >= MAX_VALUE {
                fail("overflow");
            }
            emit(&[
                format!("OUT=vote: {}", choice),
                format!("DBW=VT_{}={}", id, choice),
                format!("DBW={}={}", total, n + 1),
            ]);
        }
        ("close", 1) => {
            require_owner(&sender_id());
            require_open();
            emit(&[result(), "DBW=OPEN=0".to_string()]);
        }
        ("tally", 1) => emit(&[result()]),
        _ => fail("unknown command"),
    }
}
