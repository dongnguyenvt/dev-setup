// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

function tallyLine(): string {
    return "OUT=result: yes=" + dbInt("YES") + " no=" + dbInt("NO");
}

function requireOpen(): void {
    if (process.env.DB_OPEN !== "1") {
        fail("voting closed");
    }
}

function construct(id: string): void {
    emit(["DBW=OWNER=" + id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0"]);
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
    if (method === "vote" && args.length === 2) {
        const id = senderId();
        const choice = args[1];
        if (choice !== "yes" && choice !== "no") {
            fail("invalid choice");
        }
        const total = choice === "yes" ? "YES" : "NO";
        requireOpen();
        if (process.env["DB_VT_" + id]) {
            fail("already voted");
        }
        const n = dbInt(total);
        if (n >= MAX_VALUE) {
            fail("overflow");
        }
        emit(["OUT=vote: " + choice, "DBW=VT_" + id + "=" + choice, "DBW=" + total + "=" + (n + 1)]);
    } else if (method === "close" && args.length === 1) {
        requireOwner(senderId());
        requireOpen();
        emit([tallyLine(), "DBW=OPEN=0"]);
    } else if (method === "tally" && args.length === 1) {
        emit([tallyLine()]);
    } else {
        fail("unknown command");
    }
}

main(process.argv.slice(2));
