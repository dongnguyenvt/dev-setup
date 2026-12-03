// storage: an owned single-value store. See contracts/qvm/README.md.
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

function checkValue(s: string): string {
    if (!matches(s, /^[A-Za-z0-9_.-]{1,32}$/) || /^0[xX]/.test(s)) {
        fail("invalid value");
    }
    return s;
}

function construct(id: string): void {
    emit(["DBW=OWNER=" + id, "DBW=VERSION=0"]);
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
    if (method === "set" && args.length === 2) {
        requireOwner(senderId());
        const v = checkValue(args[1]);
        emit(["OUT=value: " + v, "DBW=VALUE=" + v, "DBW=VERSION=" + (dbInt("VERSION") + 1)]);
    } else if (method === "get" && args.length === 1) {
        emit(["OUT=value: " + (process.env.DB_VALUE || "none")]);
    } else if (method === "transferOwnership" && args.length === 2) {
        requireOwner(senderId());
        const to = account(args[1]);
        emit(["OUT=owner: " + to, "DBW=OWNER=" + to]);
    } else {
        fail("unknown command");
    }
}

main(process.argv.slice(2));
