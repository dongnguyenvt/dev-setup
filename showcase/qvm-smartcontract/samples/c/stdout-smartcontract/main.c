#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct state {
    int max_user;
};

static struct state init = {.max_user = 100};

static int envAtoi(const char *env) {
    const char *val = getenv(env);
    if (val == NULL) {
        return 0;
    }
    return atoi(val);
}

// $0 construct
static int constructor() {
    char *initialized = getenv("DB_QVM_INITIALIZED");
    if (initialized && strcmp(initialized, "true") == 0) {
        fprintf(stderr, "contract is already initialized\n");
        return -1;
    }
    printf("DBW=QVM_INIT_MAXUSER=%d\n", init.max_user);
    return 0;
}

static int initialize() {
    char *initialized = getenv("DB_QVM_INITIALIZED");
    if (initialized == NULL || strcmp(initialized, "true") != 0) {
        // should not happen
        fprintf(stderr, "contract is not initialized\n");
        return -1;
    }
    init.max_user = envAtoi("DB_QVM_INIT_MAXUSER");
    return 0;
}

int main(int argc, char *argv[]) {
    if (argc == 2 && strcmp(argv[1], "construct") == 0) {
        return constructor();
    } else {
        int ret = initialize();
        if (ret < 0) {
            return ret;
        }
    }
    if (argc == 3 && strcmp(argv[1], "register") == 0) {
        // GET THE CURRENT USER'S NAME
        const char *previousName = getenv("DB_USER_CURRENT");
        // OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
        if (previousName == NULL || strlen(previousName) == 0) {
            previousName = "unknown";
        }
        // GET THE TOTAL USER COUNT
        int totalUserCount = envAtoi("DB_TOTALUSERS");
        if (totalUserCount + 1 > init.max_user) {
            fprintf(stderr, "exceeded max user\n");
            exit(1);
        }
        // WRITE PREVIOUS USER NAME TO STDOUT
        printf("OUT=prevname: %s\n", previousName);
        // UPDATE CURRENT USER NAME BY WRITING IT TO DB
        printf("DBW=USER_CURRENT=%s\n", argv[2]);
        // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
        printf("DBW=USER_%d=%s\n", totalUserCount, argv[2]);
        // INCREMENT THE TOTAL USER COUNT
        printf("DBW=TOTALUSERS=%d\n", totalUserCount + 1);
        return 0;
    }
    if (argc >= 2) {
        fprintf(stderr, "Wrong CMD: %s\n", argv[1]);
        exit(1);
    }
    fprintf(stderr, "Wrong args!\n");
    exit(1);
}
