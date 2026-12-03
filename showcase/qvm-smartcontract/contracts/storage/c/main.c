// storage: an owned single-value store. See contracts/qvm/README.md.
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

static const char *value(const char *s) {
    size_t len = strlen(s);
    if (len < 1 || len > 32 || strncmp(s, "0x", 2) == 0 || strncmp(s, "0X", 2) == 0 ||
        strspn(s, "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.-") != len) {
        fail("invalid value");
    }
    return s;
}

static void construct(const char *id) {
    printf("DBW=OWNER=%s\nDBW=VERSION=0\n", id);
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
    if (strcmp(method, "set") == 0 && nargs == 1) {
        require_owner(sender_id());
        const char *v = value(argv[2]);
        printf("OUT=value: %s\nDBW=VALUE=%s\nDBW=VERSION=%lld\n", v, v, db_int("VERSION") + 1);
    } else if (strcmp(method, "get") == 0 && nargs == 0) {
        const char *v = db("VALUE");
        printf("OUT=value: %s\n", *v ? v : "none");
    } else if (strcmp(method, "transferOwnership") == 0 && nargs == 1) {
        require_owner(sender_id());
        const char *to = account(argv[2]);
        printf("OUT=owner: %s\nDBW=OWNER=%s\n", to, to);
    } else {
        fail("unknown command");
    }
    return 0;
}
