#!/usr/bin/perl
# token: a minimal fungible token. See contracts/qvm/README.md.

my $MAX = 1000000000;
my $INITIAL_SUPPLY = 1000000;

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

sub amount {
    my ($s) = @_;
    if (length($s) < 1 || length($s) > 10 || substr($s, 0, 1) eq "0" || !only_chars($s, "0123456789") || int($s) > $MAX) {
        fail("invalid amount");
    }
    return int($s);
}

sub db_write {
    my ($key, $n) = @_;
    return "DBW=" . $key . "=" . $n;
}

sub construct {
    my ($id) = @_;
    emit("DBW=OWNER=" . $id, db_write("SUPPLY", $INITIAL_SUPPLY), db_write("BAL_" . $id, $INITIAL_SUPPLY));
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
    if ($method eq "transfer" && $argc == 3) {
        my $from = sender_id();
        my $to = account($args[1]);
        my $amt = amount($args[2]);
        fail("self transfer") if $to eq $from;
        my $from_bal = db_int("BAL_" . $from);
        my $to_bal = db_int("BAL_" . $to);
        fail("insufficient balance") if $from_bal < $amt;
        fail("overflow") if $to_bal > $MAX - $amt;
        emit("OUT=transfer: " . $from . " " . $to . " " . $amt,
            db_write("BAL_" . $from, $from_bal - $amt), db_write("BAL_" . $to, $to_bal + $amt));
    }
    elsif ($method eq "mint" && $argc == 3) {
        require_owner(sender_id());
        my $to = account($args[1]);
        my $amt = amount($args[2]);
        my $supply = db_int("SUPPLY");
        my $to_bal = db_int("BAL_" . $to);
        fail("overflow") if $supply > $MAX - $amt || $to_bal > $MAX - $amt;
        emit("OUT=mint: " . $to . " " . $amt, db_write("SUPPLY", $supply + $amt), db_write("BAL_" . $to, $to_bal + $amt));
    }
    elsif ($method eq "burn" && $argc == 2) {
        my $from = sender_id();
        my $amt = amount($args[1]);
        my $bal = db_int("BAL_" . $from);
        fail("insufficient balance") if $bal < $amt;
        my $supply = db_int("SUPPLY") - $amt;
        $supply = 0 if $supply < 0;
        emit("OUT=burn: " . $from . " " . $amt, db_write("SUPPLY", $supply), db_write("BAL_" . $from, $bal - $amt));
    }
    elsif ($method eq "balanceOf" && $argc == 2) {
        my $id = account($args[1]);
        emit("OUT=balance: " . db_int("BAL_" . $id));
    }
    elsif ($method eq "totalSupply" && $argc == 1) {
        emit("OUT=supply: " . db_int("SUPPLY"));
    }
    else {
        fail("unknown command");
    }
}

main(@ARGV);
exit 0;
