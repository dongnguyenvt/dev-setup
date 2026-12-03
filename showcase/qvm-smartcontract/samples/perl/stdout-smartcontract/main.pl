#!/usr/bin/perl

$max_user = 100;

sub constructor {
    my $initialized = $ENV{"DB_QVM_INITIALIZED"};
    if (defined $initialized && $initialized == "true") {
        printf STDERR ("contract is already initialized\n");
        return 1;
    }
    printf("DBW=QVM_INIT_MAXUSER=%d\n", $max_user);
    return 0;
}

sub initialize {
    my $initialized = $ENV{"DB_QVM_INITIALIZED"};
    if (!(defined $initialized && $initialized == "true")) {
        printf STDERR ("contract is not initialized\n");
        return -1;
    }
    $max_user = int($ENV{"DB_QVM_INIT_MAXUSER"});
    return 0;
}

sub contract {
    my $argc = scalar(@_);
    my @argv = @_;
    if ($argc == 1 && $argv[0] == "construct") {
        return constructor();
    } else {
        my $ret = initialize();
        if ($ret != 0) {
            return $ret;
        }
    }
    if ($argc == 2 && $argv[0] == "register") {
        # GET THE CURRENT USER'S NAME
        my $previous_name = $ENV{"DB_USER_CURRENT"};
        # OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
        if (!(defined $previous_name && length $previous_name > 0)) {
            $previous_name = "unknown";
        }
        # GET THE TOTAL USER COUNT
        my $total_user_count = int($ENV{"DB_TOTALUSERS"});
        if ($total_user_count + 1 > $max_user) {
            printf STDERR ("exceeded max user\n");
            return 1;
        }
        # WRITE PREVIOUS USER NAME TO STDOUT
        printf("OUT=prevname: %s\n", $previous_name);
        # UPDATE CURRENT USER NAME BY WRITING IT TO DB
        printf("DBW=USER_CURRENT=%s\n", $argv[1]);
        # STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
        printf("DBW=USER_%d=%s\n", $total_user_count, $argv[1]);
        # INCREMENT THE TOTAL USER COUNT
        printf("DBW=TOTALUSERS=%d\n", $total_user_count+1);
        return 0;
    }
    if ($argc >= 1) {
        printf STDERR ("Wrong CMD: %s\n", $argv[0]);
        return 1;
    }
    printf STDERR "Wrong args!\n";
    return 1;
}

exit(contract(@ARGV));
