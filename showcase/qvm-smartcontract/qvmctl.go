package qvmsc

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

// qvmctlRunner drives the qvmctl binary as an external process. It does not
// import any qvmctl package.
type qvmctlRunner struct {
	bin      string
	rpc      string
	registry string
	outdir   string
}

var (
	deployedRe = regexp.MustCompile(`msg="contract deployed".*?contract=(0x[0-9a-fA-F]{40})`)
	stdoutRe   = regexp.MustCompile(`stdout="prevname: ([^"\\]*)"`)
)

func (r qvmctlRunner) run(ctx context.Context, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, r.bin, args...)
	var buf bytes.Buffer
	cmd.Stdout = &buf
	cmd.Stderr = &buf
	err := cmd.Run()
	out := buf.String()
	if err != nil {
		return out, fmt.Errorf("qvmctl %s: %w\n%s", args[0], err, tail(out, 4000))
	}
	return out, nil
}

// deploy compiles and deploys sourcePath, returning the contract address.
// The original source PEM is written to outdir.
func (r qvmctlRunner) deploy(ctx context.Context, lang, keyPath, sourcePath string) (string, string, error) {
	out, err := r.run(ctx,
		"deploy", "-loglevel", env("QVMSC_LOGLEVEL", "debug"),
		"-language", lang,
		"-privkey", keyPath,
		"-registry", r.registry,
		"-rpc", r.rpc,
		"-outdir", r.outdir,
		sourcePath,
	)
	if err != nil {
		return "", out, err
	}
	m := deployedRe.FindStringSubmatch(out)
	if m == nil {
		return "", out, fmt.Errorf("no 'contract deployed' line with address in deploy output:\n%s", tail(out, 4000))
	}
	return m[1], out, nil
}

// register sends `register <user>` to the contract and returns the previous
// user name printed by the contract on stdout.
func (r qvmctlRunner) register(ctx context.Context, keyPath, addr, user string) (string, error) {
	out, err := r.run(ctx,
		"tx", "-loglevel", "debug",
		// -r seeds the access list with the storage slots the contract
		// reads; without it the VM gets no DB_* values and every register
		// reverts with "exceeded max user".
		"-r", "QVM_INIT_MAXUSER,TOTALUSERS,USER_CURRENT",
		"-privkey", keyPath,
		"-rpc", r.rpc,
		addr, "register", user,
	)
	if err != nil {
		return "", err
	}
	m := stdoutRe.FindStringSubmatch(out)
	if m == nil {
		return "", fmt.Errorf("no 'prevname:' on contract stdout:\n%s", tail(out, 4000))
	}
	return m[1], nil
}

// storageString reads a QVM storage key stored under its ASCII name. qvmctl
// -r is not used for this because it does not return values on the QVM path.
func storageString(ctx context.Context, rpcURL, addr, name string) (string, error) {
	if len(name) > 32 {
		return "", fmt.Errorf("key %q longer than 32 bytes", name)
	}
	var slot [32]byte
	copy(slot[32-len(name):], name)
	raw, err := jsonRPC[string](ctx, rpcURL, "eth_getStorageAt",
		addr, "0x"+hex.EncodeToString(slot[:]), "latest")
	if err != nil {
		return "", err
	}
	b, err := hex.DecodeString(strings.TrimPrefix(raw, "0x"))
	if err != nil {
		return "", err
	}
	return strings.TrimLeft(string(b), "\x00"), nil
}

func jsonRPC[T any](ctx context.Context, rpcURL, method string, params ...any) (T, error) {
	var zero T
	body, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 1, "method": method, "params": params})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, rpcURL, bytes.NewReader(body))
	if err != nil {
		return zero, err
	}
	req.Header.Set("Content-Type", "application/json")
	client := &http.Client{Timeout: 30 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return zero, err
	}
	defer resp.Body.Close()
	var env struct {
		Result T `json:"result"`
		Error  *struct {
			Message string `json:"message"`
		} `json:"error"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&env); err != nil {
		return zero, err
	}
	if env.Error != nil {
		return zero, fmt.Errorf("%s: %s", method, env.Error.Message)
	}
	return env.Result, nil
}

func tail(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return "..." + s[len(s)-n:]
}
