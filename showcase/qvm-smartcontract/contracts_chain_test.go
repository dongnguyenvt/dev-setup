package qvmsc

import (
	"context"
	"os"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"
)

// TestQVMContracts deploys each contract in contracts/qvm on a live chain and
// plays its scenario (scenarios_test.go). After every call, including calls
// that must revert, it compares the on-chain storage with the expected state.
//
// It uses the same QVMSC_* environment as TestQVMSmartContract, plus
// QVMSC_CONTRACTS (comma-separated subset) and QVMSC_CONTRACT_DIR.
//
// Each contract needs two wallets, one to own it and one other account.
// QVMSC_SLOTS is split into pairs, and one contract runs per pair at a time.
// With three slots the contracts run one after another.

var (
	callStdoutRe = regexp.MustCompile(`msg="contract called".*? stdout=("(?:[^"\\]|\\.)*"|\S+)`)
	txHashRe     = regexp.MustCompile(`\btx=(0x[0-9a-fA-F]{64})`)
)

type walletPair struct{ owner, other *wallet }

// call sends one contract transaction and returns qvmctl's output. reads
// seeds the access list: the contract sees DB_<key> only for listed keys.
func (r qvmctlRunner) call(ctx context.Context, keyPath, addr string, reads, args []string) (string, error) {
	argv := []string{"tx", "-loglevel", "debug"}
	if len(reads) > 0 {
		argv = append(argv, "-r", strings.Join(reads, ","))
	}
	argv = append(argv, "-privkey", keyPath, "-rpc", r.rpc, addr)
	return r.run(ctx, append(argv, args...)...)
}

// callOutput extracts the contract's OUT text from a successful call.
func callOutput(log string) (string, bool) {
	m := callStdoutRe.FindStringSubmatch(log)
	if m == nil {
		return "", false
	}
	if s, err := strconv.Unquote(m[1]); err == nil {
		return s, true
	}
	return m[1], true
}

// splitLines separates a scenario's expected stdout lines into the OUT text the
// receipt carries and the storage writes.
func splitLines(lines []string) (out string, writes map[string]string) {
	writes = map[string]string{}
	var outs []string
	for _, l := range lines {
		if text, ok := strings.CutPrefix(l, "OUT="); ok {
			outs = append(outs, text)
		} else if kv, ok := strings.CutPrefix(l, "DBW="); ok {
			k, v, _ := strings.Cut(kv, "=")
			writes[k] = v
		}
	}
	return strings.Join(outs, "\n"), writes
}

// assertState compares every key in want with the chain. "" means unset.
func assertState(t *testing.T, cfg config, ctx context.Context, addr string, want map[string]string) {
	t.Helper()
	keys := make([]string, 0, len(want))
	for k := range want {
		keys = append(keys, k)
	}
	slices.Sort(keys)
	for _, k := range keys {
		got, err := storageString(ctx, cfg.rpc, addr, k)
		if err != nil {
			t.Errorf("read %s: %v", k, err)
		} else if got != want[k] {
			t.Errorf("storage %s = %q, want %q", k, got, want[k])
		}
	}
}

func runChainScenario(t *testing.T, cfg config, r qvmctlRunner, pair walletPair, lang string, sc scenario) {
	src := contractSource(t, sc.contract, lang)
	sub := expander(pair.owner.address, pair.other.address)
	actors := map[string]*wallet{actorOwner: pair.owner, actorOther: pair.other}

	deployCtx, cancelDeploy := context.WithTimeout(context.Background(), 20*time.Minute)
	defer cancelDeploy()
	start := time.Now()
	addr, _, err := r.deploy(deployCtx, lang, pair.owner.keyPath, src)
	logStep(t, "deploy", start)
	if err != nil {
		t.Fatalf("deploy: %v", err)
	}
	t.Logf("deployed %s/%s at %s", lang, sc.contract, addr)

	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Minute)
	defer cancel()
	// state is the expected storage: every key the scenario has touched so far.
	_, state := splitLines(expandAll(sub, sc.construct))
	assertState(t, cfg, ctx, addr, state)
	if t.Failed() {
		t.Fatalf("storage is wrong after deploy")
	}

	for i, s := range sc.steps {
		args, reads := expandAll(sub, s.args), expandAll(sub, s.reads)
		wantOut, writes := splitLines(expandAll(sub, s.lines))
		for _, k := range reads {
			if _, seen := state[k]; !seen {
				state[k] = ""
			}
		}
		name := strconv.Itoa(i+1) + " " + s.as + " " + strings.Join(args, " ")

		start := time.Now()
		out, err := r.call(ctx, actors[s.as].keyPath, addr, reads, args)
		logStep(t, "call "+name, start)
		switch {
		case s.fail != "":
			if err == nil {
				t.Errorf("%s: succeeded, want revert %q\n%s", name, s.fail, tail(out, 3000))
			} else if !strings.Contains(out, s.fail) {
				// The reason must show up, so that an RPC or qvmctl failure
				// does not count as the expected revert.
				t.Errorf("%s: failed without revert reason %q: %v", name, s.fail, err)
			}
		case err != nil:
			t.Errorf("%s: %v", name, err)
		default:
			got, found := callOutput(out)
			if !found || got != wantOut {
				tx := ""
				if m := txHashRe.FindStringSubmatch(out); m != nil {
					tx = m[1]
				}
				t.Errorf("%s: output = %q (found=%v, tx=%s), want %q\n%s", name, got, found, tx, wantOut, tail(out, 3000))
			}
			for k, v := range writes {
				state[k] = v
			}
		}
		assertState(t, cfg, ctx, addr, state)
		if t.Failed() {
			t.FailNow() // later steps depend on this one
		}
	}
}

func TestQVMContracts(t *testing.T) {
	if os.Getenv("QVMSC_E2E") != "1" {
		t.Skip("set QVMSC_E2E=1 to run against a live chain")
	}
	cfg := loadConfig(t)
	langs := selectedLanguages(t)
	scs := selectedScenarios(t)
	if len(cfg.slots) < 2 {
		t.Fatalf("QVMSC_SLOTS needs at least two slots, got %d", len(cfg.slots))
	}
	checkChain(t, cfg)

	if err := os.MkdirAll(cfg.outdir, 0o755); err != nil {
		t.Fatal(err)
	}
	wallets := loadWallets(t, cfg)
	pairs := make(chan walletPair, len(wallets)/2)
	for i := 0; i+1 < len(wallets); i += 2 {
		pairs <- walletPair{wallets[i], wallets[i+1]}
	}
	runner := qvmctlRunner{bin: cfg.qvmctl, rpc: cfg.rpc, registry: cfg.registry, outdir: cfg.outdir}

	for _, lang := range langs {
		t.Run(lang, func(t *testing.T) {
			for _, sc := range scs {
				t.Run(sc.contract, func(t *testing.T) {
					if cap(pairs) > 1 {
						t.Parallel()
					}
					pair := <-pairs
					defer func() { pairs <- pair }()
					// Go prints the --- PASS lines of subtests only when the whole
					// test ends, so log each result as soon as it is known.
					defer func() {
						result := "PASS"
						if t.Failed() {
							result = "FAIL"
						}
						t.Logf("case %s/%s done: %s", lang, sc.contract, result)
					}()
					t.Logf("using wallet slots %d (owner) and %d", pair.owner.slot, pair.other.slot)
					runChainScenario(t, cfg, runner, pair, lang, sc)
				})
			}
		})
	}
}
