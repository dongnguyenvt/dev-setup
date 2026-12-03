// counter: a shared counter. See contracts/qvm/README.md.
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

func setCount(n int) {
	v := strconv.Itoa(n)
	emit("OUT=count: "+v, "DBW=COUNT="+v)
}

func construct(id string) {
	emit("DBW=OWNER="+id, "DBW=COUNT=0")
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
	case method == "increment" && len(args) == 1:
		n := dbInt("COUNT")
		if n >= maxValue {
			fail("overflow")
		}
		setCount(n + 1)
	case method == "decrement" && len(args) == 1:
		n := dbInt("COUNT")
		if n <= 0 {
			fail("underflow")
		}
		setCount(n - 1)
	case method == "get" && len(args) == 1:
		emit("OUT=count: " + strconv.Itoa(dbInt("COUNT")))
	case method == "reset" && len(args) == 1:
		requireOwner(senderID())
		setCount(0)
	default:
		fail("unknown command")
	}
}
