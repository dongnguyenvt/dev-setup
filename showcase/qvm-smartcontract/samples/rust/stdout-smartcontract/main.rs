use std::env;
use std::sync::Mutex;

static MAX_USER: Mutex<i32> = Mutex::new(100);

fn get_env(key: String, default: String) -> String {
    env::var(key).unwrap_or(default)
}

fn atoi(val: String) -> i32 {
    val.parse().unwrap_or(0)
}

fn constructor() -> i32 {
    let initialized = get_env("DB_QVM_INITIALIZED".to_string(),"unknown".to_string());
    if initialized == "true" {
        eprintln!("contract is already initialized");
        return -1;
    }
    println!("DBW=QVM_INIT_MAXUSER={}", MAX_USER.lock().unwrap());
    0
}

fn initialize() -> i32 {
    let initialized = get_env("DB_QVM_INITIALIZED".to_string(),"unknown".to_string());
    if initialized != "true" {
        eprintln!("contract is not initialized");
        return -1;
    }
    let mut val = MAX_USER.lock().unwrap();
    *val = atoi(get_env("DB_QVM_INIT_MAXUSER".to_string(), "0".to_string()));
    0
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() == 2 && args[1] == "construct" {
        std::process::exit(constructor());
    } else {
        let ret = initialize();
        if ret != 0 {
            std::process::exit(ret);
        }
    }
    if args.len() == 3 && args[1] == "register" {
        // GET THE CURRENT USER'S NAME OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
        let previous_name = get_env("DB_USER_CURRENT".to_string(), "unknown".to_string());

        // GET THE TOTAL USER COUNT
        let total_user_count= atoi(get_env("DB_TOTALUSERS".to_string(),"0".to_string()));
        if total_user_count+1 > *MAX_USER.lock().unwrap() {
            eprintln!("exceeded max user");
            std::process::exit(1);
        }

        // WRITE PREVIOUS USER NAME TO STDOUT
        println!("OUT=prevname: {}", previous_name);

        // UPDATE CURRENT USER NAME BY WRITING IT TO DB
        println!("DBW=USER_CURRENT={}", args[2]);

        // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
        println!("DBW=USER_{}={}", total_user_count, args[2]);

        // INCREMENT THE TOTAL USER COUNT
        println!("DBW=TOTALUSERS={}", total_user_count+1);

        std::process::exit(0);
    }

    if args.len() >= 2 {
        eprintln!("Wrong CMD: {}", args[1]);
        std::process::exit(1);
    }
    eprintln!("Wrong args!");
    std::process::exit(1);
}
