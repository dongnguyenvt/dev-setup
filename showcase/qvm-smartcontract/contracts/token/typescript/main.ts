// token: a minimal fungible token. See contracts/qvm/README.md.
const MAX_VALUE = 1000000000;
const INITIAL_SUPPLY = 1000000;

function fail(msg: string): never {
    process.stderr.write("error: " + msg + "\n");
    process.exit(1);
}

function emit(lines: string[]): void {
    process.stdout.write(lines.join("\n") + "\n");
}

// Duktape decodes malformed UTF-8 leniently, so a regex alone can accept bytes
// such as 0xC1 0x0A as "J". Only a string equal to its rebuilt copy is safe.
function matches(s: string, re: RegExp): boolean {
    try {
        let copy = "";
        for (let i = 0; i < s.length; i++) {
            copy += String.fromCharCode(s.charCodeAt(i));
        }
        return copy === s && re.test(copy);
    } catch (e) {
        return false;
    }
}

function senderId(): string {
    const s = process.env.MSG_SENDER || "";
    if (!matches(s, /^0x[0-9a-fA-F]{40}$/)) {
        fail("invalid sender");
    }
    return s.slice(2, 30).toLowerCase();
}

function dbInt(key: string): number {
    return parseInt(process.env["DB_" + key] || "0", 10);
}

function requireOwner(id: string): void {
    if (process.env.DB_OWNER !== id) {
        fail("not owner");
    }
}

function account(s: string): string {
    if (!matches(s, /^[0-9a-f]{28}$/)) {
        fail("invalid account");
    }
    return s;
}

function amount(s: string): number {
    if (!matches(s, /^[1-9][0-9]{0,9}$/) || parseInt(s, 10) > MAX_VALUE) {
        fail("invalid amount");
    }
    return parseInt(s, 10);
}

function write(key: string, n: number): string {
    return "DBW=" + key + "=" + n;
}

function construct(id: string): void {
    emit(["DBW=OWNER=" + id, write("SUPPLY", INITIAL_SUPPLY), write("BAL_" + id, INITIAL_SUPPLY)]);
}

function main(args: string[]): void {
    const initialized = process.env.DB_QVM_INITIALIZED === "true";
    if (args.length === 1 && args[0] === "construct") {
        if (initialized) {
            fail("already initialized");
        }
        construct(senderId());
        return;
    }
    if (!initialized) {
        fail("not initialized");
    }
    const method = args[0];
    if (method === "transfer" && args.length === 3) {
        const from = senderId();
        const to = account(args[1]);
        const amt = amount(args[2]);
        if (to === from) {
            fail("self transfer");
        }
        const fromBal = dbInt("BAL_" + from);
        const toBal = dbInt("BAL_" + to);
        if (fromBal < amt) {
            fail("insufficient balance");
        }
        if (toBal + amt > MAX_VALUE) {
            fail("overflow");
        }
        emit(["OUT=transfer: " + from + " " + to + " " + amt,
            write("BAL_" + from, fromBal - amt), write("BAL_" + to, toBal + amt)]);
    } else if (method === "mint" && args.length === 3) {
        requireOwner(senderId());
        const to = account(args[1]);
        const amt = amount(args[2]);
        const supply = dbInt("SUPPLY");
        const toBal = dbInt("BAL_" + to);
        if (supply + amt > MAX_VALUE || toBal + amt > MAX_VALUE) {
            fail("overflow");
        }
        emit(["OUT=mint: " + to + " " + amt, write("SUPPLY", supply + amt), write("BAL_" + to, toBal + amt)]);
    } else if (method === "burn" && args.length === 2) {
        const from = senderId();
        const amt = amount(args[1]);
        const bal = dbInt("BAL_" + from);
        if (bal < amt) {
            fail("insufficient balance");
        }
        const supply = Math.max(dbInt("SUPPLY") - amt, 0);
        emit(["OUT=burn: " + from + " " + amt, write("SUPPLY", supply), write("BAL_" + from, bal - amt)]);
    } else if (method === "balanceOf" && args.length === 2) {
        const id = account(args[1]);
        emit(["OUT=balance: " + dbInt("BAL_" + id)]);
    } else if (method === "totalSupply" && args.length === 1) {
        emit(["OUT=supply: " + dbInt("SUPPLY")]);
    } else {
        fail("unknown command");
    }
}

main(process.argv.slice(2));
