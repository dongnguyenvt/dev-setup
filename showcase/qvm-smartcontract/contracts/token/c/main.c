// token: a minimal fungible token. See contracts/qvm/README.md.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_VALUE 1000000000
#define ID_LEN 28
#define HEX_LOWER "0123456789abcdef"

static _Noreturn void fail(const char *msg) {
    fprintf(stderr, "error: %s\n", msg);
    exit(1);
}

// db returns the storage value of key, or "" if it is unset.
static const char *db(const char *key) {
    char name[64];
    snprintf(name, sizeof name, "DB_%s", key);
    const char *v = getenv(name);
    return v ? v : "";
}

// sender_id returns the first ID_LEN hex digits of MSG_SENDER in lowercase.
static const char *sender_id(void) {
    static char id[ID_LEN + 1];
    const char *s = getenv("MSG_SENDER");
    if (!s || strlen(s) != 42 || strncmp(s, "0x", 2) != 0 ||
        strspn(s + 2, HEX_LOWER "ABCDEF") != 40) {
        fail("invalid sender");
    }
    for (int i = 0; i < ID_LEN; i++) {
        char c = s[i + 2];
        id[i] = (c >= 'A' && c <= 'F') ? (char)(c - 'A' + 'a') : c;
    }
    return id;
}

static long long db_int(const char *key) {
    return strtoll(db(key), NULL, 10);
}

static void require_owner(const char *id) {
    if (strcmp(db("OWNER"), id) != 0) {
        fail("not owner");
    }
}

static const char *account(const char *s) {
    if (strlen(s) != ID_LEN || strspn(s, HEX_LOWER) != ID_LEN) {
        fail("invalid account");
    }
    return s;
}

#define INITIAL_SUPPLY 1000000
#define KEY_SIZE 33

static long long amount(const char *s) {
    size_t len = strlen(s);
    if (len < 1 || len > 10 || s[0] == '0' || strspn(s, "0123456789") != len) {
        fail("invalid amount");
    }
    long long n = strtoll(s, NULL, 10);
    if (n > MAX_VALUE) {
        fail("invalid amount");
    }
    return n;
}

static void balance_key(char key[KEY_SIZE], const char *id) {
    snprintf(key, KEY_SIZE, "BAL_%s", id);
}

static long long balance(const char *id) {
    char key[KEY_SIZE];
    balance_key(key, id);
    return db_int(key);
}

static void write_int(const char *key, long long n) {
    printf("DBW=%s=%lld\n", key, n);
}

static void write_balance(const char *id, long long n) {
    char key[KEY_SIZE];
    balance_key(key, id);
    write_int(key, n);
}

static void construct(const char *id) {
    printf("DBW=OWNER=%s\n", id);
    write_int("SUPPLY", INITIAL_SUPPLY);
    write_balance(id, INITIAL_SUPPLY);
}

int main(int argc, char *argv[]) {
    int initialized = strcmp(db("QVM_INITIALIZED"), "true") == 0;
    if (argc == 2 && strcmp(argv[1], "construct") == 0) {
        if (initialized) {
            fail("already initialized");
        }
        construct(sender_id());
        return 0;
    }
    if (!initialized) {
        fail("not initialized");
    }
    const char *method = argc > 1 ? argv[1] : "";
    int nargs = argc - 2; // arguments after the method name
    if (strcmp(method, "transfer") == 0 && nargs == 2) {
        const char *from = sender_id();
        const char *to = account(argv[2]);
        long long amt = amount(argv[3]);
        if (strcmp(to, from) == 0) {
            fail("self transfer");
        }
        long long from_bal = balance(from), to_bal = balance(to);
        if (from_bal < amt) {
            fail("insufficient balance");
        }
        if (to_bal > MAX_VALUE - amt) {
            fail("overflow");
        }
        printf("OUT=transfer: %s %s %lld\n", from, to, amt);
        write_balance(from, from_bal - amt);
        write_balance(to, to_bal + amt);
    } else if (strcmp(method, "mint") == 0 && nargs == 2) {
        require_owner(sender_id());
        const char *to = account(argv[2]);
        long long amt = amount(argv[3]);
        long long supply = db_int("SUPPLY"), to_bal = balance(to);
        if (supply > MAX_VALUE - amt || to_bal > MAX_VALUE - amt) {
            fail("overflow");
        }
        printf("OUT=mint: %s %lld\n", to, amt);
        write_int("SUPPLY", supply + amt);
        write_balance(to, to_bal + amt);
    } else if (strcmp(method, "burn") == 0 && nargs == 1) {
        const char *from = sender_id();
        long long amt = amount(argv[2]);
        long long bal = balance(from);
        if (bal < amt) {
            fail("insufficient balance");
        }
        long long supply = db_int("SUPPLY") - amt;
        if (supply < 0) {
            supply = 0;
        }
        printf("OUT=burn: %s %lld\n", from, amt);
        write_int("SUPPLY", supply);
        write_balance(from, bal - amt);
    } else if (strcmp(method, "balanceOf") == 0 && nargs == 1) {
        const char *id = account(argv[2]);
        printf("OUT=balance: %lld\n", balance(id));
    } else if (strcmp(method, "totalSupply") == 0 && nargs == 0) {
        printf("OUT=supply: %lld\n", db_int("SUPPLY"));
    } else {
        fail("unknown command");
    }
    return 0;
}
