// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

static void print_result(void) {
    printf("OUT=result: yes=%lld no=%lld\n", db_int("YES"), db_int("NO"));
}

static void require_open(void) {
    if (strcmp(db("OPEN"), "1") != 0) {
        fail("voting closed");
    }
}

static void construct(const char *id) {
    printf("DBW=OWNER=%s\nDBW=OPEN=1\nDBW=YES=0\nDBW=NO=0\n", id);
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
    if (strcmp(method, "vote") == 0 && nargs == 1) {
        const char *id = sender_id();
        const char *choice = argv[2];
        const char *total = NULL;
        if (strcmp(choice, "yes") == 0) {
            total = "YES";
        } else if (strcmp(choice, "no") == 0) {
            total = "NO";
        } else {
            fail("invalid choice");
        }
        require_open();
        char voter_key[32];
        snprintf(voter_key, sizeof voter_key, "VT_%s", id);
        if (*db(voter_key)) {
            fail("already voted");
        }
        long long n = db_int(total);
        if (n >= MAX_VALUE) {
            fail("overflow");
        }
        printf("OUT=vote: %s\nDBW=%s=%s\nDBW=%s=%lld\n", choice, voter_key, choice, total, n + 1);
    } else if (strcmp(method, "close") == 0 && nargs == 0) {
        require_owner(sender_id());
        require_open();
        print_result();
        printf("DBW=OPEN=0\n");
    } else if (strcmp(method, "tally") == 0 && nargs == 0) {
        print_result();
    } else {
        fail("unknown command");
    }
    return 0;
}
