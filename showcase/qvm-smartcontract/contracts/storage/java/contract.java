// storage: an owned single-value store. See contracts/qvm/README.md.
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

    static String value(String s) {
        if (s.length() < 1 || s.length() > 32 || s.startsWith("0x") || s.startsWith("0X")) {
            fail("invalid value");
        }
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (!(c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z'
                    || c == '_' || c == '.' || c == '-')) {
                fail("invalid value");
            }
        }
        return s;
    }

    static void construct(String id) {
        emit("DBW=OWNER=" + id, "DBW=VERSION=0");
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
        if (method.equals("set") && args.length == 2) {
            requireOwner(senderID());
            String v = value(args[1]);
            emit("OUT=value: " + v, "DBW=VALUE=" + v, "DBW=VERSION=" + (dbInt("VERSION") + 1));
        } else if (method.equals("get") && args.length == 1) {
            String v = env("DB_VALUE");
            if (v.length() == 0) {
                v = "none";
            }
            emit("OUT=value: " + v);
        } else if (method.equals("transferOwnership") && args.length == 2) {
            requireOwner(senderID());
            String to = account(args[1]);
            emit("OUT=owner: " + to, "DBW=OWNER=" + to);
        } else {
            fail("unknown command");
        }
    }
}
