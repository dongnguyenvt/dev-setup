// token: a minimal fungible token. See contracts/qvm/README.md.
public class contract {
    static final int MAX_VALUE = 1000000000;

    static class Failure extends RuntimeException {
        Failure(String msg) {
            super(msg);
        }
    }

    static void fail(String msg) {
        throw new Failure(msg);
    }

    static void emit(String... lines) {
        for (int i = 0; i < lines.length; i++) {
            System.out.print(lines[i] + "\n");
        }
    }

    static String env(String key) {
        String v = System.getenv(key);
        return v == null ? "" : v;
    }

    static boolean isHex(String s) {
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (!(c >= '0' && c <= '9' || c >= 'a' && c <= 'f')) {
                return false;
            }
        }
        return true;
    }

    static String senderID() {
        String s = env("MSG_SENDER");
        if (s.length() != 42 || !s.startsWith("0x") || !isHex(s.substring(2).toLowerCase())) {
            fail("invalid sender");
        }
        return s.substring(2, 30).toLowerCase();
    }

    static int dbInt(String key) {
        try {
            return Integer.parseInt(env("DB_" + key));
        } catch (NumberFormatException e) {
            return 0;
        }
    }

    static void requireOwner(String id) {
        if (!env("DB_OWNER").equals(id)) {
            fail("not owner");
        }
    }

    static String account(String s) {
        if (s.length() != 28 || !isHex(s)) {
            fail("invalid account");
        }
        return s;
    }

    static final int INITIAL_SUPPLY = 1000000;

    static int amount(String s) {
        if (s.length() < 1 || s.length() > 10 || s.charAt(0) == '0') {
            fail("invalid amount");
        }
        for (int i = 0; i < s.length(); i++) {
            if (s.charAt(i) < '0' || s.charAt(i) > '9') {
                fail("invalid amount");
            }
        }
        long n = Long.parseLong(s);
        if (n > MAX_VALUE) {
            fail("invalid amount");
        }
        return (int) n;
    }

    static String write(String key, int n) {
        return "DBW=" + key + "=" + n;
    }

    static void construct(String id) {
        emit("DBW=OWNER=" + id, write("SUPPLY", INITIAL_SUPPLY), write("BAL_" + id, INITIAL_SUPPLY));
    }

    public static void main(String[] args) {
        try {
            run(args);
        } catch (Failure e) {
            System.err.print("error: " + e.getMessage() + "\n");
            // miniJVM's System.exit does not stop the caller at once, so it must
            // be the last statement of main.
            System.exit(1);
        }
    }

    static void run(String[] args) {
        boolean initialized = env("DB_QVM_INITIALIZED").equals("true");
        if (args.length == 1 && args[0].equals("construct")) {
            if (initialized) {
                fail("already initialized");
            }
            construct(senderID());
            return;
        }
        if (!initialized) {
            fail("not initialized");
        }
        String method = args.length > 0 ? args[0] : "";
        if (method.equals("transfer") && args.length == 3) {
            String from = senderID();
            String to = account(args[1]);
            int amt = amount(args[2]);
            if (to.equals(from)) {
                fail("self transfer");
            }
            int fromBal = dbInt("BAL_" + from);
            int toBal = dbInt("BAL_" + to);
            if (fromBal < amt) {
                fail("insufficient balance");
            }
            if (toBal > MAX_VALUE - amt) {
                fail("overflow");
            }
            emit("OUT=transfer: " + from + " " + to + " " + amt,
                    write("BAL_" + from, fromBal - amt), write("BAL_" + to, toBal + amt));
        } else if (method.equals("mint") && args.length == 3) {
            requireOwner(senderID());
            String to = account(args[1]);
            int amt = amount(args[2]);
            int supply = dbInt("SUPPLY");
            int toBal = dbInt("BAL_" + to);
            if (supply > MAX_VALUE - amt || toBal > MAX_VALUE - amt) {
                fail("overflow");
            }
            emit("OUT=mint: " + to + " " + amt, write("SUPPLY", supply + amt), write("BAL_" + to, toBal + amt));
        } else if (method.equals("burn") && args.length == 2) {
            String from = senderID();
            int amt = amount(args[1]);
            int bal = dbInt("BAL_" + from);
            if (bal < amt) {
                fail("insufficient balance");
            }
            int supply = dbInt("SUPPLY") - amt;
            if (supply < 0) {
                supply = 0;
            }
            emit("OUT=burn: " + from + " " + amt, write("SUPPLY", supply), write("BAL_" + from, bal - amt));
        } else if (method.equals("balanceOf") && args.length == 2) {
            String id = account(args[1]);
            emit("OUT=balance: " + dbInt("BAL_" + id));
        } else if (method.equals("totalSupply") && args.length == 1) {
            emit("OUT=supply: " + dbInt("SUPPLY"));
        } else {
            fail("unknown command");
        }
    }
}
