package qvmsc

import (
	"strings"
)

// The scenarios here drive both the bare-metal and the live-chain tests of the
// contracts in contracts/qvm. contracts/qvm/README.md is the spec.

const (
	actorOwner = "owner" // deploys the contract
	actorOther = "other"
)

// step is one contract call. In args, reads and lines, {owner} and {other}
// stand for the two actors' account ids.
type step struct {
	as    string
	args  []string
	reads []string // storage keys the call reads; they go in the access list
	lines []string // exact stdout lines of a successful call
	fail  string   // error message of a failing call; lines must be empty
}

type scenario struct {
	contract string
	// construct is the exact stdout of the constructor, run by owner.
	construct []string
	steps     []step
}

func ok(as string, args, reads string, lines ...string) step {
	return step{as: as, args: strings.Fields(args), reads: strings.Fields(reads), lines: lines}
}

func bad(as string, args, reads, msg string) step {
	return step{as: as, args: strings.Fields(args), reads: strings.Fields(reads), fail: msg}
}

var scenarios = []scenario{
	{
		contract:  "counter",
		construct: []string{"DBW=OWNER={owner}", "DBW=COUNT=0"},
		steps: []step{
			bad(actorOwner, "decrement", "COUNT", "underflow"),
			ok(actorOwner, "increment", "COUNT", "OUT=count: 1", "DBW=COUNT=1"),
			ok(actorOther, "increment", "COUNT", "OUT=count: 2", "DBW=COUNT=2"),
			ok(actorOther, "decrement", "COUNT", "OUT=count: 1", "DBW=COUNT=1"),
			ok(actorOther, "get", "COUNT", "OUT=count: 1"),
			bad(actorOther, "reset", "OWNER", "not owner"),
			bad(actorOwner, "reset", "", "not owner"), // OWNER not readable: fails closed
			ok(actorOwner, "reset", "OWNER", "OUT=count: 0", "DBW=COUNT=0"),
			bad(actorOwner, "explode", "", "unknown command"),
		},
	},
	{
		contract:  "storage",
		construct: []string{"DBW=OWNER={owner}", "DBW=VERSION=0"},
		steps: []step{
			ok(actorOther, "get", "VALUE", "OUT=value: none"),
			bad(actorOther, "set intruder", "OWNER VERSION", "not owner"),
			ok(actorOwner, "set hello", "OWNER VERSION", "OUT=value: hello", "DBW=VALUE=hello", "DBW=VERSION=1"),
			ok(actorOther, "get", "VALUE", "OUT=value: hello"),
			ok(actorOwner, "set World_2.0-rc", "OWNER VERSION", "OUT=value: World_2.0-rc", "DBW=VALUE=World_2.0-rc", "DBW=VERSION=2"),
			bad(actorOwner, "set a=b", "OWNER VERSION", "invalid value"),
			bad(actorOwner, "set 0x12", "OWNER VERSION", "invalid value"),
			bad(actorOwner, "transferOwnership nothex", "OWNER", "invalid account"),
			ok(actorOwner, "transferOwnership {other}", "OWNER", "OUT=owner: {other}", "DBW=OWNER={other}"),
			bad(actorOwner, "set stale", "OWNER VERSION", "not owner"),
			ok(actorOther, "set mine", "OWNER VERSION", "OUT=value: mine", "DBW=VALUE=mine", "DBW=VERSION=3"),
			ok(actorOwner, "get", "VALUE", "OUT=value: mine"),
		},
	},
	{
		contract:  "token",
		construct: []string{"DBW=OWNER={owner}", "DBW=SUPPLY=1000000", "DBW=BAL_{owner}=1000000"},
		steps: []step{
			ok(actorOther, "totalSupply", "SUPPLY", "OUT=supply: 1000000"),
			ok(actorOther, "balanceOf {owner}", "BAL_{owner}", "OUT=balance: 1000000"),
			ok(actorOwner, "transfer {other} 2500", "BAL_{owner} BAL_{other}",
				"OUT=transfer: {owner} {other} 2500", "DBW=BAL_{owner}=997500", "DBW=BAL_{other}=2500"),
			bad(actorOther, "transfer {owner} 2501", "BAL_{owner} BAL_{other}", "insufficient balance"),
			bad(actorOther, "transfer {other} 1", "BAL_{other}", "self transfer"),
			bad(actorOther, "transfer {owner} 0", "BAL_{owner} BAL_{other}", "invalid amount"),
			bad(actorOther, "transfer nothex 1", "BAL_{other}", "invalid account"),
			ok(actorOther, "transfer {owner} 2500", "BAL_{owner} BAL_{other}",
				"OUT=transfer: {other} {owner} 2500", "DBW=BAL_{other}=0", "DBW=BAL_{owner}=1000000"),
			bad(actorOther, "mint {other} 5", "OWNER SUPPLY BAL_{other}", "not owner"),
			ok(actorOwner, "mint {other} 500", "OWNER SUPPLY BAL_{other}",
				"OUT=mint: {other} 500", "DBW=SUPPLY=1000500", "DBW=BAL_{other}=500"),
			bad(actorOwner, "mint {other} 1000000000", "OWNER SUPPLY BAL_{other}", "overflow"),
			ok(actorOther, "burn 200", "SUPPLY BAL_{other}",
				"OUT=burn: {other} 200", "DBW=SUPPLY=1000300", "DBW=BAL_{other}=300"),
			bad(actorOther, "burn 301", "SUPPLY BAL_{other}", "insufficient balance"),
			ok(actorOwner, "totalSupply", "SUPPLY", "OUT=supply: 1000300"),
		},
	},
	{
		contract:  "voting",
		construct: []string{"DBW=OWNER={owner}", "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0"},
		steps: []step{
			ok(actorOther, "tally", "YES NO", "OUT=result: yes=0 no=0"),
			bad(actorOwner, "vote maybe", "OPEN VT_{owner} YES NO", "invalid choice"),
			ok(actorOwner, "vote yes", "OPEN VT_{owner} YES NO", "OUT=vote: yes", "DBW=VT_{owner}=yes", "DBW=YES=1"),
			bad(actorOwner, "vote no", "OPEN VT_{owner} YES NO", "already voted"),
			ok(actorOther, "vote no", "OPEN VT_{other} YES NO", "OUT=vote: no", "DBW=VT_{other}=no", "DBW=NO=1"),
			bad(actorOther, "close", "OWNER OPEN YES NO", "not owner"),
			ok(actorOwner, "close", "OWNER OPEN YES NO", "OUT=result: yes=1 no=1", "DBW=OPEN=0"),
			bad(actorOther, "vote yes", "OPEN VT_{other} YES NO", "voting closed"),
			bad(actorOwner, "close", "OWNER OPEN YES NO", "voting closed"),
			ok(actorOther, "tally", "YES NO", "OUT=result: yes=1 no=1"),
		},
	},
}

// sources maps a QVM language to the main file name of its contracts.
var sources = map[string]string{
	"c": "main.c", "cxx": "main.cpp", "csharp": "main.cs", "golang": "main.go",
	"java": "contract.java", "javascript": "main.js", "kotlin": "Main.kt",
	"perl": "main.pl", "php": "main.php", "python": "main.py", "ruby": "main.rb",
	"rust": "main.rs", "scala": "Contract.scala", "typescript": "main.ts",
}
