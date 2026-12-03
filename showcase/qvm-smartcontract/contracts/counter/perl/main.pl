#!/usr/bin/perl
# counter: a shared counter. See contracts/qvm/README.md.

my $MAX = 1000000000;

sub fail {
    my ($msg) = @_;
    print STDERR "error: " . $msg . "\n";
    exit 1;
}

sub emit {
    foreach my $line (@_) {
        print $line . "\n";
    }
}

sub env_str {
    my ($name) = @_;
    return defined $ENV{$name} ? $ENV{$name} : "";
}

sub only_chars {
    my ($s, $set) = @_;
    for (my $i = 0; $i < length($s); $i++) {
        return 0 if index($set, substr($s, $i, 1)) < 0;
    }
    return 1;
}

sub is_hex {
    my ($s) = @_;
    return only_chars($s, "0123456789abcdef");
}

sub sender_id {
    my $s = env_str("MSG_SENDER");
    if (length($s) != 42 || substr($s, 0, 2) ne "0x" || !is_hex(lc(substr($s, 2)))) {
        fail("invalid sender");
    }
    return lc(substr($s, 2, 28));
}

sub db_int {
    my ($key) = @_;
    return int(env_str("DB_" . $key) || 0);
}

sub require_owner {
    my ($id) = @_;
    fail("not owner") if env_str("DB_OWNER") ne $id;
}

sub set_count {
    my ($n) = @_;
    emit("OUT=count: " . $n, "DBW=COUNT=" . $n);
}

sub construct {
    my ($id) = @_;
    emit("DBW=OWNER=" . $id, "DBW=COUNT=0");
}

sub main {
    my @args = @_;
    my $argc = scalar(@args);
    my $method = $argc > 0 ? $args[0] : "";
    my $initialized = env_str("DB_QVM_INITIALIZED") eq "true";
    if ($argc == 1 && $method eq "construct") {
        fail("already initialized") if $initialized;
        construct(sender_id());
        return;
    }
    fail("not initialized") if !$initialized;
    if ($method eq "increment" && $argc == 1) {
        my $n = db_int("COUNT");
        fail("overflow") if $n >= $MAX;
        set_count($n + 1);
    }
    elsif ($method eq "decrement" && $argc == 1) {
        my $n = db_int("COUNT");
        fail("underflow") if $n <= 0;
        set_count($n - 1);
    }
    elsif ($method eq "get" && $argc == 1) {
        emit("OUT=count: " . db_int("COUNT"));
    }
    elsif ($method eq "reset" && $argc == 1) {
        require_owner(sender_id());
        set_count(0);
    }
    else {
        fail("unknown command");
    }
}

main(@ARGV);
exit 0;
