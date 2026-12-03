// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

func result() string {
	return "OUT=result: yes=" + strconv.Itoa(dbInt("YES")) + " no=" + strconv.Itoa(dbInt("NO"))
}

func requireOpen() {
	if os.Getenv("DB_OPEN") != "1" {
		fail("voting closed")
	}
}

func construct(id string) {
	emit("DBW=OWNER="+id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0")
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
	case method == "vote" && len(args) == 2:
		id := senderID()
		choice := args[1]
		total := ""
		switch choice {
		case "yes":
			total = "YES"
		case "no":
			total = "NO"
		default:
			fail("invalid choice")
		}
		requireOpen()
		if os.Getenv("DB_VT_"+id) != "" {
			fail("already voted")
		}
		n := dbInt(total)
		if n >= maxValue {
			fail("overflow")
		}
		emit("OUT=vote: "+choice, "DBW=VT_"+id+"="+choice, "DBW="+total+"="+strconv.Itoa(n+1))
	case method == "close" && len(args) == 1:
		requireOwner(senderID())
		requireOpen()
		emit(result(), "DBW=OPEN=0")
	case method == "tally" && len(args) == 1:
		emit(result())
	default:
		fail("unknown command")
	}
}
