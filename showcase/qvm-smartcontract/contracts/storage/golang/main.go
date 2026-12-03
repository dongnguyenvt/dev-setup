// storage: an owned single-value store. See contracts/qvm/README.md.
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

func value(s string) string {
	if len(s) < 1 || len(s) > 32 || strings.HasPrefix(s, "0x") || strings.HasPrefix(s, "0X") {
		fail("invalid value")
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_' || c == '.' || c == '-') {
			fail("invalid value")
		}
	}
	return s
}

func construct(id string) {
	emit("DBW=OWNER="+id, "DBW=VERSION=0")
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
	case method == "set" && len(args) == 2:
		requireOwner(senderID())
		v := value(args[1])
		emit("OUT=value: "+v, "DBW=VALUE="+v, "DBW=VERSION="+strconv.Itoa(dbInt("VERSION")+1))
	case method == "get" && len(args) == 1:
		v := os.Getenv("DB_VALUE")
		if v == "" {
			v = "none"
		}
		emit("OUT=value: " + v)
	case method == "transferOwnership" && len(args) == 2:
		requireOwner(senderID())
		to := account(args[1])
		emit("OUT=owner: "+to, "DBW=OWNER="+to)
	default:
		fail("unknown command")
	}
}
