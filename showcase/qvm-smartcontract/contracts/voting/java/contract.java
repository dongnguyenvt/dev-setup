// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

    static String result() {
        return "OUT=result: yes=" + dbInt("YES") + " no=" + dbInt("NO");
    }

    static void requireOpen() {
        if (!env("DB_OPEN").equals("1")) {
            fail("voting closed");
        }
    }

    static void construct(String id) {
        emit("DBW=OWNER=" + id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0");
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
        if (method.equals("vote") && args.length == 2) {
            String id = senderID();
            String choice = args[1];
            String total = "";
            if (choice.equals("yes")) {
                total = "YES";
            } else if (choice.equals("no")) {
                total = "NO";
            } else {
                fail("invalid choice");
            }
            requireOpen();
            if (env("DB_VT_" + id).length() != 0) {
                fail("already voted");
            }
            int n = dbInt(total);
            if (n >= MAX_VALUE) {
                fail("overflow");
            }
            emit("OUT=vote: " + choice, "DBW=VT_" + id + "=" + choice, "DBW=" + total + "=" + (n + 1));
        } else if (method.equals("close") && args.length == 1) {
            requireOwner(senderID());
            requireOpen();
            emit(result(), "DBW=OPEN=0");
        } else if (method.equals("tally") && args.length == 1) {
            emit(result());
        } else {
            fail("unknown command");
        }
    }
}
