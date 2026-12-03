// counter: a shared counter. See contracts/qvm/README.md.
const MAX_VALUE = 1000000000;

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

function setCount(n: number): void {
    emit(["OUT=count: " + n, "DBW=COUNT=" + n]);
}

function construct(id: string): void {
    emit(["DBW=OWNER=" + id, "DBW=COUNT=0"]);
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
    if (method === "increment" && args.length === 1) {
        const n = dbInt("COUNT");
        if (n >= MAX_VALUE) {
            fail("overflow");
        }
        setCount(n + 1);
    } else if (method === "decrement" && args.length === 1) {
        const n = dbInt("COUNT");
        if (n <= 0) {
            fail("underflow");
        }
        setCount(n - 1);
    } else if (method === "get" && args.length === 1) {
        emit(["OUT=count: " + dbInt("COUNT")]);
    } else if (method === "reset" && args.length === 1) {
        requireOwner(senderId());
        setCount(0);
    } else {
        fail("unknown command");
    }
}

main(process.argv.slice(2));
