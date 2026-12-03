// token: a minimal fungible token. See contracts/qvm/README.md.
package main

import (
	"os"
	"strconv"
	"strings"
)

const maxValue = 1000000000

func fail(msg string) {
	os.Stderr.WriteString("error: " + msg + "\n")
	os.Exit(1)
}

func emit(lines ...string) {
	for _, l := range lines {
		os.Stdout.WriteString(l + "\n")
	}
}

func isHex(s string) bool {
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func senderID() string {
	s := os.Getenv("MSG_SENDER")
	if len(s) != 42 || s[:2] != "0x" || !isHex(strings.ToLower(s[2:])) {
		fail("invalid sender")
	}
	return strings.ToLower(s[2:30])
}

func dbInt(key string) int {
	n, _ := strconv.Atoi(os.Getenv("DB_" + key))
	return n
}

func requireOwner(id string) {
	if os.Getenv("DB_OWNER") != id {
		fail("not owner")
	}
}

func account(s string) string {
	if len(s) != 28 || !isHex(s) {
		fail("invalid account")
	}
	return s
}

const initialSupply = 1000000

func amount(s string) int {
	if len(s) < 1 || len(s) > 10 || s[0] == '0' {
		fail("invalid amount")
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			fail("invalid amount")
		}
	}
	n, err := strconv.ParseInt(s, 10, 64)
	if err != nil || n > maxValue {
		fail("invalid amount")
	}
	return int(n)
}

func write(key string, n int) string {
	return "DBW=" + key + "=" + strconv.Itoa(n)
}

func construct(id string) {
	emit("DBW=OWNER="+id, write("SUPPLY", initialSupply), write("BAL_"+id, initialSupply))
}

func main() {
	args := os.Args[1:]
	initialized := os.Getenv("DB_QVM_INITIALIZED") == "true"
	if len(args) == 1 && args[0] == "construct" {
		if initialized {
			fail("already initialized")
		}
		construct(senderID())
		return
	}
	if !initialized {
		fail("not initialized")
	}
	method := ""
	if len(args) > 0 {
		method = args[0]
	}
	switch {
	case method == "transfer" && len(args) == 3:
		from := senderID()
		to := account(args[1])
		amt := amount(args[2])
		if to == from {
			fail("self transfer")
		}
		fromBal, toBal := dbInt("BAL_"+from), dbInt("BAL_"+to)
		if fromBal < amt {
			fail("insufficient balance")
		}
		if toBal > maxValue-amt {
			fail("overflow")
		}
		emit("OUT=transfer: "+from+" "+to+" "+strconv.Itoa(amt),
			write("BAL_"+from, fromBal-amt), write("BAL_"+to, toBal+amt))
	case method == "mint" && len(args) == 3:
		requireOwner(senderID())
		to := account(args[1])
		amt := amount(args[2])
		supply, toBal := dbInt("SUPPLY"), dbInt("BAL_"+to)
		if supply > maxValue-amt || toBal > maxValue-amt {
			fail("overflow")
		}
		emit("OUT=mint: "+to+" "+strconv.Itoa(amt), write("SUPPLY", supply+amt), write("BAL_"+to, toBal+amt))
	case method == "burn" && len(args) == 2:
		from := senderID()
		amt := amount(args[1])
		bal := dbInt("BAL_" + from)
		if bal < amt {
			fail("insufficient balance")
		}
		supply := dbInt("SUPPLY") - amt
		if supply < 0 {
			supply = 0
		}
		emit("OUT=burn: "+from+" "+strconv.Itoa(amt), write("SUPPLY", supply), write("BAL_"+from, bal-amt))
	case method == "balanceOf" && len(args) == 2:
		id := account(args[1])
		emit("OUT=balance: " + strconv.Itoa(dbInt("BAL_"+id)))
	case method == "totalSupply" && len(args) == 1:
		emit("OUT=supply: " + strconv.Itoa(dbInt("SUPPLY")))
	default:
		fail("unknown command")
	}
}
