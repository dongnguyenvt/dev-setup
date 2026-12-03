#!/usr/bin/perl
# storage: an owned single-value store. See contracts/qvm/README.md.

my $MAX = 1000000000;
my $VALUE_CHARS = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.-";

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

sub account {
    my ($s) = @_;
    fail("invalid account") if length($s) != 28 || !is_hex($s);
    return $s;
}

sub value_arg {
    my ($s) = @_;
    my $prefix = substr($s, 0, 2);
    if (length($s) < 1 || length($s) > 32 || $prefix eq "0x" || $prefix eq "0X" || !only_chars($s, $VALUE_CHARS)) {
        fail("invalid value");
    }
    return $s;
}

sub construct {
    my ($id) = @_;
    emit("DBW=OWNER=" . $id, "DBW=VERSION=0");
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
    if ($method eq "set" && $argc == 2) {
        require_owner(sender_id());
        my $v = value_arg($args[1]);
        emit("OUT=value: " . $v, "DBW=VALUE=" . $v, "DBW=VERSION=" . (db_int("VERSION") + 1));
    }
    elsif ($method eq "get" && $argc == 1) {
        my $v = env_str("DB_VALUE");
        $v = "none" if $v eq "";
        emit("OUT=value: " . $v);
    }
    elsif ($method eq "transferOwnership" && $argc == 2) {
        require_owner(sender_id());
        my $to = account($args[1]);
        emit("OUT=owner: " . $to, "DBW=OWNER=" . $to);
    }
    else {
        fail("unknown command");
    }
}

main(@ARGV);
exit 0;
