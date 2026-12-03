# QVM sample contracts (env in, stdout out)

Four simple contracts, each written in all 14 QVM languages:
`contracts/qvm/<contract>/<language>/<main file>`.

| Contract | Methods |
|---|---|
| `counter` | `increment`, `decrement`, `get`, `reset` (owner) |
| `storage` | `set <value>` (owner), `get`, `transferOwnership <id>` (owner) |
| `token`   | `transfer <to> <amt>`, `mint <to> <amt>` (owner), `burn <amt>`, `balanceOf <id>`, `totalSupply` |
| `voting`  | `vote <yes\|no>`, `close` (owner), `tally` |

Main file per language: `c/main.c`, `cxx/main.cpp`, `csharp/main.cs`,
`golang/main.go`, `java/contract.java`, `javascript/main.js`, `kotlin/Main.kt`,
`perl/main.pl`, `php/main.php`, `python/main.py`, `ruby/main.rb`,
`rust/main.rs`, `scala/Contract.scala`, `typescript/main.ts`.

## I/O

- Inputs: environment variables only for state and context. `DB_<KEY>` is a
  storage value, `DB_QVM_INITIALIZED=true` is set on every call after deploy,
  and `MSG_SENDER` is the caller (`0x` + 40 hex digits). The method and its
  arguments arrive as argv, which is the only way a QVM call can pass them.
- Outputs: stdout only. `DBW=KEY=VALUE` writes storage, `OUT=text` is the call
  output. No RPC proxy, files, stdin or network.
- Keys are at most 32 ASCII bytes. Values are at most 32 ASCII bytes, contain
  no `=`, and must not start with `0x` (the chain would read them as hex).

## Behaviour (identical in every language)

Success: exit 0, only the lines listed below, in that order, each ending in `\n`.

Failure: exit 1, **nothing on stdout**, and `error: <message>\n` on stderr.

- Account id: the first 28 hex digits of `MSG_SENDER`, lowercased, without `0x`.
  An id given as an argument must match `[0-9a-f]{28}` exactly.
- `MAX` = 1000000000.
- Amount argument: matches `[1-9][0-9]{0,9}` and is `<= MAX`.
- A numeric `DB_*` value that is unset or empty reads as 0.

Check order (the first failing check wins):

1. `construct` with no other args: if `DB_QVM_INITIALIZED` is `true`,
   `already initialized`; otherwise check the sender (`invalid sender`).
2. Any other call: `DB_QVM_INITIALIZED` must be `true` (`not initialized`).
3. Method name and argument count must match, else `unknown command`. This
   includes no arguments at all, and `construct` with extra arguments.
4. Methods that use the sender (marked *S*): `MSG_SENDER` must be `0x` + 40 hex
   digits (either case), else `invalid sender`.
5. Owner-only methods: sender id must equal `DB_OWNER`, else `not owner`. An
   unset `DB_OWNER` never matches.
6. Arguments, left to right: `invalid account`, `invalid amount`,
   `invalid value`, `invalid choice`.
7. State checks, in the order listed for the method.

### counter

| Call | Checks | Output lines |
|---|---|---|
| `construct` *S* | | `DBW=OWNER=<id>`, `DBW=COUNT=0` |
| `increment` | `COUNT < MAX` (`overflow`) | `OUT=count: n+1`, `DBW=COUNT=n+1` |
| `decrement` | `COUNT > 0` (`underflow`) | `OUT=count: n-1`, `DBW=COUNT=n-1` |
| `get` | | `OUT=count: n` |
| `reset` *S*, owner | | `OUT=count: 0`, `DBW=COUNT=0` |

### storage

A value argument matches `[A-Za-z0-9_.-]{1,32}` and does not start with `0x` or
`0X`.

| Call | Checks | Output lines |
|---|---|---|
| `construct` *S* | | `DBW=OWNER=<id>`, `DBW=VERSION=0` |
| `set v` *S*, owner | | `OUT=value: v`, `DBW=VALUE=v`, `DBW=VERSION=ver+1` |
| `get` | | `OUT=value: <DB_VALUE, or none if unset>` |
| `transferOwnership id` *S*, owner | | `OUT=owner: id`, `DBW=OWNER=id` |

### token

Balance key: `BAL_<id>`.

| Call | Checks | Output lines |
|---|---|---|
| `construct` *S* | | `DBW=OWNER=<id>`, `DBW=SUPPLY=1000000`, `DBW=BAL_<id>=1000000` |
| `transfer to amt` *S* | `to` is not the sender (`self transfer`); sender balance `>= amt` (`insufficient balance`); recipient balance + amt `<= MAX` (`overflow`) | `OUT=transfer: <from> <to> <amt>`, `DBW=BAL_<from>=…`, `DBW=BAL_<to>=…` |
| `mint to amt` *S*, owner | `SUPPLY + amt <= MAX`, then recipient balance + amt `<= MAX` (both `overflow`) | `OUT=mint: <to> <amt>`, `DBW=SUPPLY=…`, `DBW=BAL_<to>=…` |
| `burn amt` *S* | sender balance `>= amt` (`insufficient balance`) | `OUT=burn: <from> <amt>`, `DBW=SUPPLY=…` (not below 0), `DBW=BAL_<from>=…` |
| `balanceOf id` | | `OUT=balance: n` |
| `totalSupply` | | `OUT=supply: n` |

### voting

One vote per account id, stored under `VT_<id>`.

| Call | Checks | Output lines |
|---|---|---|
| `construct` *S* | | `DBW=OWNER=<id>`, `DBW=OPEN=1`, `DBW=YES=0`, `DBW=NO=0` |
| `vote c` *S* (`c` is `yes` or `no`) | `OPEN` is `1` (`voting closed`); `VT_<id>` unset (`already voted`); chosen total `< MAX` (`overflow`) | `OUT=vote: c`, `DBW=VT_<id>=c`, `DBW=YES=…` or `DBW=NO=…` |
| `close` *S*, owner | `OPEN` is `1` (`voting closed`) | `OUT=result: yes=Y no=N`, `DBW=OPEN=0` |
| `tally` | | `OUT=result: yes=Y no=N` |

## Security limitation: the caller chooses what the contract can read

The chain sets `DB_<KEY>` only for the storage keys in the transaction's access
list, and the caller builds that list. A key that is left out looks the same as
a key that was never written. Pass every key a call reads with `qvmctl tx -r`.

A contract that only reads env vars cannot detect a missing key, so a caller can
make it see zero:

- `token`: leaving out `BAL_<to>` makes `transfer` or `mint` **overwrite** the
  recipient's balance with `amt`. Leaving out `SUPPLY` resets the supply.
- `voting`: leaving out `VT_<id>` allows a second vote. Leaving out `YES`/`NO`
  resets that total.
- `counter`: leaving out `COUNT` resets the count.

Owner and open/closed checks fail closed, because an unset value is rejected.
These contracts are samples and test workloads. Do not use this env-only pattern
to hold anything of value.
