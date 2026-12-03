// Package qvmsc runs QVM smart-contract samples end to end against a live chain.
//
// For every language and every test wallet: deploy the stdout sample with
// qvmctl, send register(user1) and register(user2), and check the contract's
// stdout (prevname) and storage (TOTALUSERS, USER_CURRENT) after each call.
//
// Languages run sequentially, one subtest at a time. Each language subtest
// takes one wallet from a pool, runs the deploy and both registers with it,
// and returns it.
//
// The test is skipped unless QVMSC_E2E=1. Environment:
//
//	QVMSC_E2E=1                      enable the live test
//	QVMCTL_BIN                       qvmctl binary (default: qvmctl on PATH)
//	QVMSC_RPC                        JSON-RPC URL (default http://localhost:8545)
//	QVMSC_CHAIN_ID                   expected chain id (default 1121)
//	QVMSC_REGISTRY                   toolchain registry for qvmctl (default img.qan.dev)
//	QVMSC_SAMPLES                    qvmctl repo test/smart-contract directory (required)
//	QVMSC_OUTDIR                     source PEM output (default ./pem)
//	QVMSC_MNEMONIC_FILE              mnemonic file (default ../../chain/secrets/mnemonic)
//	QVMSC_SLOTS                      wallet slots and ranges, e.g. 7,1002-1004 (default 1-7)
//	QVMSC_LANGS                      comma-separated language subset (default all)
//	QVMSC_LOGLEVEL                   qvmctl deploy -loglevel (default debug; trace is most verbose)
package qvmsc

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

type language struct {
	name   string // qvmctl -language value and sample directory name
	source string // main file under stdout-smartcontract/
}

// Same set and main files as the qvmctl sample tests; solidity is excluded.
var languages = []language{
	{"c", "main.c"},
	{"cxx", "main.cpp"},
	{"csharp", "main.cs"},
	{"golang", "main.go"},
	{"java", "contract.java"},
	{"javascript", "main.js"},
	{"kotlin", "main-js.kt"},
	{"perl", "main.pl"},
	{"php", "main.php"},
	{"python", "main.py"},
	{"ruby", "main.rb"},
	{"rust", "main.rs"},
	{"scala", "Contract.scala"},
	{"typescript", "main.ts"},
}

type config struct {
	qvmctl   string
	rpc      string
	chainID  int64
	registry string
	samples  string
	outdir   string
	mnemonic string
	slots    []uint32
	langs    []language
}

func env(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

// parseSlots reads a comma-separated list of slots and slot ranges, such as
// "7,1002-1004". A slot listed twice is an error: two tests would share one
// wallet and its nonce.
func parseSlots(s string) ([]uint32, error) {
	var out []uint32
	seen := map[uint64]bool{}
	for _, part := range strings.Split(s, ",") {
		lo, hi, ok := strings.Cut(part, "-")
		if !ok {
			lo, hi = part, part
		}
		a, err := strconv.ParseUint(strings.TrimSpace(lo), 10, 32)
		if err != nil {
			return nil, err
		}
		b, err := strconv.ParseUint(strings.TrimSpace(hi), 10, 32)
		if err != nil {
			return nil, err
		}
		if b < a {
			return nil, fmt.Errorf("slot range %q is reversed", part)
		}
		for i := a; i <= b; i++ {
			if seen[i] {
				return nil, fmt.Errorf("slot %d is listed twice", i)
			}
			seen[i] = true
			out = append(out, uint32(i))
		}
	}
	return out, nil
}

func loadConfig(t *testing.T) config {
	t.Helper()
	slots, err := parseSlots(env("QVMSC_SLOTS", "1-7"))
	if err != nil {
		t.Fatalf("QVMSC_SLOTS: %v", err)
	}
	chainID, err := strconv.ParseInt(env("QVMSC_CHAIN_ID", "1121"), 10, 64)
	if err != nil {
		t.Fatalf("QVMSC_CHAIN_ID: %v", err)
	}
	cfg := config{
		qvmctl:   env("QVMCTL_BIN", "qvmctl"),
		rpc:      env("QVMSC_RPC", "http://localhost:8545"),
		chainID:  chainID,
		registry: env("QVMSC_REGISTRY", "img.qan.dev"),
		samples:  env("QVMSC_SAMPLES", ""),
		outdir:   env("QVMSC_OUTDIR", "pem"),
		mnemonic: env("QVMSC_MNEMONIC_FILE", "../../chain/secrets/mnemonic"),
		slots:    slots,
		langs:    languages,
	}
	if sel := os.Getenv("QVMSC_LANGS"); sel != "" {
		want := map[string]bool{}
		for _, l := range strings.Split(sel, ",") {
			want[strings.TrimSpace(l)] = true
		}
		var picked []language
		for _, l := range languages {
			if want[l.name] {
				picked = append(picked, l)
			}
		}
		cfg.langs = picked
	}
	if cfg.samples == "" {
		t.Fatal("QVMSC_SAMPLES is required: the qvmctl repo's test/smart-contract directory")
	}
	if !strings.Contains(cfg.qvmctl, "/") {
		path, err := exec.LookPath(cfg.qvmctl)
		if err != nil {
			t.Fatalf("qvmctl not found on PATH (set QVMCTL_BIN): %v", err)
		}
		cfg.qvmctl = path
	}
	for _, p := range []*string{&cfg.qvmctl, &cfg.samples, &cfg.outdir, &cfg.mnemonic} {
		abs, err := filepath.Abs(*p)
		if err != nil {
			t.Fatal(err)
		}
		*p = abs
	}
	return cfg
}

// checkChain confirms the RPC answers and reports the expected chain id, so
// a bad port-forward fails early instead of inside every subtest.
func checkChain(t *testing.T, cfg config) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	got, err := jsonRPC[string](ctx, cfg.rpc, "eth_chainId")
	if err != nil {
		t.Fatalf("RPC %s: %v", cfg.rpc, err)
	}
	if n, _ := strconv.ParseInt(strings.TrimPrefix(got, "0x"), 16, 64); n != cfg.chainID {
		t.Fatalf("RPC chain id %d, want %d", n, cfg.chainID)
	}
}

// loadWallets derives one wallet per configured slot. The key files live in a
// temp directory that is removed when the test finishes.
func loadWallets(t *testing.T, cfg config) []*wallet {
	t.Helper()
	mnemonic, err := os.ReadFile(cfg.mnemonic)
	if err != nil {
		t.Fatalf("read mnemonic: %v", err)
	}
	keyDir := t.TempDir()
	wallets := make([]*wallet, 0, len(cfg.slots))
	for _, slot := range cfg.slots {
		keyHex, err := deriveKeyHex(string(mnemonic), slot)
		if err != nil {
			t.Fatalf("derive slot %d: %v", slot, err)
		}
		address, err := addressOf(keyHex)
		if err != nil {
			t.Fatalf("address of slot %d: %v", slot, err)
		}
		keyPath, err := writeKeyFile(keyDir, slot, keyHex)
		if err != nil {
			t.Fatal(err)
		}
		wallets = append(wallets, &wallet{slot: slot, address: address, keyPath: keyPath})
	}
	return wallets
}

func TestQVMSmartContract(t *testing.T) {
	if os.Getenv("QVMSC_E2E") != "1" {
		t.Skip("set QVMSC_E2E=1 to run against a live chain")
	}
	cfg := loadConfig(t)
	checkChain(t, cfg)

	if err := os.MkdirAll(cfg.outdir, 0o755); err != nil {
		t.Fatal(err)
	}

	wallets := loadWallets(t, cfg)
	pool := newWalletPool(wallets)
	runner := qvmctlRunner{bin: cfg.qvmctl, rpc: cfg.rpc, registry: cfg.registry, outdir: cfg.outdir}

	// Languages run one after another. Each language subtest takes one wallet
	// from the pool, runs deploy and the two registers, then returns it.
	for _, lang := range cfg.langs {
		t.Run(lang.name, func(t *testing.T) {
			acqCtx, cancel := context.WithTimeout(context.Background(), 2*time.Hour)
			w, err := pool.Acquire(acqCtx)
			cancel()
			if err != nil {
				t.Fatal(err)
			}
			defer pool.Release(w)
			t.Logf("using wallet slot %d", w.slot)
			runSample(t, cfg, runner, w.keyPath, lang)
		})
	}
}

func runSample(t *testing.T, cfg config, r qvmctlRunner, keyPath string, lang language) {
	src := filepath.Join(cfg.samples, lang.name, "stdout-smartcontract", lang.source)
	if _, err := os.Stat(src); err != nil {
		t.Fatalf("sample missing: %v", err)
	}

	deployCtx, cancelDeploy := context.WithTimeout(context.Background(), 20*time.Minute)
	defer cancelDeploy()
	start := time.Now()
	addr, _, err := r.deploy(deployCtx, lang.name, keyPath, src)
	logStep(t, "deploy", start)
	if err != nil {
		t.Fatalf("deploy: %v", err)
	}
	t.Logf("deployed %s at %s", lang.name, addr)

	txCtx, cancelTx := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancelTx()

	// First registration: no previous user, one user total.
	start = time.Now()
	prev, err := r.register(txCtx, keyPath, addr, "user1")
	logStep(t, "register user1", start)
	if err != nil {
		t.Fatalf("register user1: %v", err)
	}
	if prev != "unknown" {
		t.Errorf("after user1: prevname = %q, want %q", prev, "unknown")
	}
	assertStorage(t, cfg, txCtx, addr, "TOTALUSERS", "1")
	assertStorage(t, cfg, txCtx, addr, "USER_CURRENT", "user1")

	// Second registration: previous user is user1, two users total.
	start = time.Now()
	prev, err = r.register(txCtx, keyPath, addr, "user2")
	logStep(t, "register user2", start)
	if err != nil {
		t.Fatalf("register user2: %v", err)
	}
	if prev != "user1" {
		t.Errorf("after user2: prevname = %q, want %q", prev, "user1")
	}
	assertStorage(t, cfg, txCtx, addr, "TOTALUSERS", "2")
	assertStorage(t, cfg, txCtx, addr, "USER_CURRENT", "user2")
}

// logStep reports how long a named step took. Call it right after the step
// returns, before checking its error, so failed steps are timed too.
func logStep(t *testing.T, name string, start time.Time) {
	t.Helper()
	t.Logf("step %q took %s", name, time.Since(start).Round(time.Millisecond))
}

func assertStorage(t *testing.T, cfg config, ctx context.Context, addr, key, want string) {
	t.Helper()
	start := time.Now()
	got, err := storageString(ctx, cfg.rpc, addr, key)
	logStep(t, "read "+key, start)
	if err != nil {
		t.Errorf("read %s: %v", key, err)
		return
	}
	if got != want {
		t.Errorf("storage %s = %q, want %q", key, got, want)
	}
}
