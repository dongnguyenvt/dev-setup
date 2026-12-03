package qvmsc

import (
	"strings"
	"testing"
)

// edge is one stateless run with a hand-written environment. It reaches states
// that a scenario on a chain cannot, such as values near the limits. {o} and
// {p} stand for the owner's and the other account's ids.
type edge struct {
	args   []string
	db     []string // DB_ entries without the DB_ prefix
	sender string   // MSG_SENDER; "" = owner, "-" = unset
	fresh  bool     // leave DB_QVM_INITIALIZED unset
	lines  []string
	fail   string
}

func a(args ...string) []string { return args }

// commonEdges hold for every contract. Each has a method that needs no
// arguments, passed in as method.
func commonEdges(method string) []edge {
	return []edge{
		{args: a("construct"), fail: "already initialized"},
		{args: a("construct"), sender: "-", fresh: true, fail: "invalid sender"},
		{args: a("construct"), sender: "0x1234", fresh: true, fail: "invalid sender"},
		{args: a("construct"), sender: "0xzzb2c3d4e5f60718293a4b5c6d7e8f9001122334", fresh: true, fail: "invalid sender"},
		{args: a("construct", "extra"), fresh: true, fail: "not initialized"},
		{args: a("construct", "extra"), fail: "unknown command"},
		{args: a(method), fresh: true, fail: "not initialized"},
		{args: a(), fresh: true, fail: "not initialized"},
		{args: a(), fail: "unknown command"},
		{args: a("bogus"), fail: "unknown command"},
		{args: a(method, "extra", "args", "here"), fail: "unknown command"},
		// An extra argument must reach the contract even if it is empty or
		// looks like a runtime option.
		{args: a(method, ""), fail: "unknown command"},
		{args: a(method, "-x"), fail: "unknown command"},
	}
}

// injections try to smuggle a second instruction line into stdout.
// The \xc1 and \xc0 cases are malformed UTF-8: a lenient decoder (Duktape) reads
// \xc1\n as a letter, which lets a raw newline through a character check.
var injections = []string{"x\nDBW=OWNER=evil", "x\n", "\nx", "a b", "a=b", "é", "", strings.Repeat("a", 33),
	"ab\xc1\n", "\xc1\nDBW=OWNER=evil", "\xff"}

func contractEdges(contract string) []edge {
	var e []edge
	switch contract {
	case "counter":
		e = commonEdges("get")
		e = append(e,
			edge{args: a("get"), lines: a("OUT=count: 0")},
			edge{args: a("get"), sender: "-", lines: a("OUT=count: 0")},
			edge{args: a("increment"), db: a("COUNT=999999999"), lines: a("OUT=count: 1000000000", "DBW=COUNT=1000000000")},
			edge{args: a("increment"), db: a("COUNT=1000000000"), fail: "overflow"},
			edge{args: a("reset"), db: a("OWNER={o}"), sender: "-", fail: "invalid sender"},
			edge{args: a("reset"), fail: "not owner"},
		)
	case "storage":
		e = commonEdges("get")
		owned := a("OWNER={o}")
		max := strings.Repeat("a", 32)
		e = append(e,
			edge{args: a("set", max), db: owned, lines: a("OUT=value: "+max, "DBW=VALUE="+max, "DBW=VERSION=1")},
			edge{args: a("set", "0"), db: owned, lines: a("OUT=value: 0", "DBW=VALUE=0", "DBW=VERSION=1")},
			edge{args: a("set", "0X1"), db: owned, fail: "invalid value"},
			edge{args: a("set", "x"), db: owned, sender: "-", fail: "invalid sender"},
			edge{args: a("set", "a=b"), db: owned, sender: senderOther, fail: "not owner"},
			edge{args: a("set"), db: owned, fail: "unknown command"},
			edge{args: a("transferOwnership", "{p}0"), db: owned, fail: "invalid account"},
			edge{args: a("transferOwnership", strings.Repeat("A", 28)), db: owned, fail: "invalid account"},
			edge{args: a("transferOwnership", "{p}\nDBW=VALUE=evil"), db: owned, fail: "invalid account"},
		)
		for _, v := range injections {
			e = append(e, edge{args: a("set", v), db: owned, fail: "invalid value"})
		}
	case "token":
		e = commonEdges("totalSupply")
		rich := a("OWNER={o}", "SUPPLY=1000000000", "BAL_{o}=1000000000")
		e = append(e,
			edge{args: a("transfer", "{p}", "1000000000"), db: rich,
				lines: a("OUT=transfer: {o} {p} 1000000000", "DBW=BAL_{o}=0", "DBW=BAL_{p}=1000000000")},
			edge{args: a("transfer", "{p}", "1"), db: a("BAL_{o}=5", "BAL_{p}=1000000000"), fail: "overflow"},
			edge{args: a("transfer", "{p}", "1"), fail: "insufficient balance"},
			edge{args: a("transfer", "{p}", "1"), db: rich, sender: "-", fail: "invalid sender"},
			edge{args: a("transfer", "bad", "bad"), db: rich, fail: "invalid account"},
			edge{args: a("transfer", "{o}", "bad"), db: rich, fail: "invalid amount"},
			edge{args: a("mint", "{p}", "1"), db: rich, fail: "overflow"},
			edge{args: a("mint", "{p}", "1"), db: a("OWNER={o}", "SUPPLY=5", "BAL_{p}=1000000000"), fail: "overflow"},
			edge{args: a("burn", "10"), db: a("SUPPLY=3", "BAL_{o}=10"),
				lines: a("OUT=burn: {o} 10", "DBW=SUPPLY=0", "DBW=BAL_{o}=0")},
			edge{args: a("balanceOf", "{p}"), sender: "-", lines: a("OUT=balance: 0")},
			edge{args: a("balanceOf", "{p}x"), fail: "invalid account"},
			edge{args: a("totalSupply"), lines: a("OUT=supply: 0")},
		)
		for _, v := range []string{"-1", "+1", "01", "1.5", "1e3", " 1", "1 ", "", "abc", "1000000001",
			"2147483648", "9999999999", "10000000000", "18446744073709551617", "1\nDBW=SUPPLY=9"} {
			e = append(e, edge{args: a("burn", v), db: rich, fail: "invalid amount"})
		}
	case "voting":
		e = commonEdges("tally")
		open := a("OWNER={o}", "OPEN=1", "YES=1000000000", "NO=7")
		e = append(e,
			edge{args: a("vote", "yes"), db: open, fail: "overflow"},
			edge{args: a("vote", "no"), db: open, lines: a("OUT=vote: no", "DBW=VT_{o}=no", "DBW=NO=8")},
			edge{args: a("vote", "yes"), db: a("YES=0"), fail: "voting closed"},
			edge{args: a("vote", "yes"), db: open, sender: "-", fail: "invalid sender"},
			edge{args: a("vote", "YES"), db: open, fail: "invalid choice"},
			edge{args: a("vote", "yes\nDBW=OPEN=1"), db: open, fail: "invalid choice"},
			edge{args: a("tally"), db: open, sender: "-", lines: a("OUT=result: yes=1000000000 no=7")},
		)
	}
	return e
}

func runEdges(t *testing.T, bin, contract string) {
	t.Helper()
	r := strings.NewReplacer("{o}", accountID(senderOwner), "{p}", accountID(senderOther))
	cases := contractEdges(contract)
	if len(cases) == 0 {
		t.Fatalf("no edge cases for contract %q", contract)
	}
	for _, c := range cases {
		args := expandAll(r.Replace, c.args)
		var envs []string
		switch c.sender {
		case "":
			envs = append(envs, "MSG_SENDER="+senderOwner)
		case "-":
		default:
			envs = append(envs, "MSG_SENDER="+c.sender)
		}
		if !c.fresh {
			envs = append(envs, "DB_QVM_INITIALIZED=true")
		}
		for _, kv := range c.db {
			envs = append(envs, "DB_"+r.Replace(kv))
		}
		what := strings.TrimSpace(strings.Join(quoted(args), " "))
		check(t, what+" env="+strings.Join(c.db, ",")+" sender="+c.sender,
			execute(t, bin, envs, args...), expandAll(r.Replace, c.lines), c.fail)
	}
}

func quoted(in []string) []string {
	return expandAll(func(s string) string { return `"` + strings.ReplaceAll(s, "\n", `\n`) + `"` }, in)
}
