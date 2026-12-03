#!/usr/bin/perl
# voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.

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

sub result {
    return "OUT=result: yes=" . db_int("YES") . " no=" . db_int("NO");
}

sub require_open {
    fail("voting closed") if env_str("DB_OPEN") ne "1";
}

sub construct {
    my ($id) = @_;
    emit("DBW=OWNER=" . $id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0");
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
    if ($method eq "vote" && $argc == 2) {
        my $id = sender_id();
        my $choice = $args[1];
        my $total = "";
        if ($choice eq "yes") {
            $total = "YES";
        } elsif ($choice eq "no") {
            $total = "NO";
        } else {
            fail("invalid choice");
        }
        require_open();
        fail("already voted") if env_str("DB_VT_" . $id) ne "";
        my $n = db_int($total);
        fail("overflow") if $n >= $MAX;
        emit("OUT=vote: " . $choice, "DBW=VT_" . $id . "=" . $choice, "DBW=" . $total . "=" . ($n + 1));
    }
    elsif ($method eq "close" && $argc == 1) {
        require_owner(sender_id());
        require_open();
        emit(result(), "DBW=OPEN=0");
    }
    elsif ($method eq "tally" && $argc == 1) {
        emit(result());
    }
    else {
        fail("unknown command");
    }
}

main(@ARGV);
exit 0;
