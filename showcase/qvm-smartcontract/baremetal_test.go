package qvmsc

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"testing"
	"time"
)

// Bare-metal tests compile each contract with the QVM docker images, then run
// the binary directly on this host with the environment the chain would give
// it. No chain is needed. Docker is needed only to compile.
//
//	QVMSC_BAREMETAL=1        enable
//	QVMSC_LANGS              comma-separated language subset (default all)
//	QVMSC_CONTRACTS          comma-separated contract subset (default all)
//	QVMSC_CONTRACT_DIR       contract sources (default ./contracts)
//	QVMSC_COMPILER_DIR       directory holding the compiler repos (<lang>/VERSION);
//	                         default: newest local -nonroot compiler image tag
//	QVMSC_REGISTRY           image registry (default img.qan.dev)
//	QVMSC_PIPELINE           filtered (default): precompile, filter and decode
//	                         the source before compiling, like a deploy does.
//	                         source: compile the file as written.
//	QVMSC_BINDIR             keep the compiled binaries in this directory
//	QVMSC_PARALLEL=1         run the language subtests in parallel

const (
	senderOwner = "0xA1b2C3d4E5f60718293a4B5c6D7e8F9001122334"
	senderOther = "0xffeeddccbbaa99887766554433221100aabbccdd"
)

// accountID is the contract-side id of an address: its first 28 hex digits.
func accountID(addr string) string {
	return strings.ToLower(strings.TrimPrefix(addr, "0x"))[:28]
}

func expander(owner, other string) func(string) string {
	r := strings.NewReplacer("{owner}", accountID(owner), "{other}", accountID(other))
	return r.Replace
}

func expandAll(f func(string) string, in []string) []string {
	out := make([]string, len(in))
	for i, s := range in {
		out[i] = f(s)
	}
	return out
}

func selected(envKey string, all []string) []string {
	sel := os.Getenv(envKey)
	if sel == "" {
		return all
	}
	var out []string
	for _, s := range strings.Split(sel, ",") {
		out = append(out, strings.TrimSpace(s))
	}
	return out
}

func selectedLanguages(t *testing.T) []string {
	t.Helper()
	var all []string
	for l := range sources {
		all = append(all, l)
	}
	sort.Strings(all)
	picked := selected("QVMSC_LANGS", all)
	for _, l := range picked {
		if sources[l] == "" {
			t.Fatalf("QVMSC_LANGS: unknown language %q", l)
		}
	}
	return picked
}

func selectedScenarios(t *testing.T) []scenario {
	t.Helper()
	var names []string
	for _, s := range scenarios {
		names = append(names, s.contract)
	}
	var out []scenario
	for _, name := range selected("QVMSC_CONTRACTS", names) {
		i := slices.IndexFunc(scenarios, func(s scenario) bool { return s.contract == name })
		if i < 0 {
			t.Fatalf("QVMSC_CONTRACTS: unknown contract %q", name)
		}
		out = append(out, scenarios[i])
	}
	return out
}

func contractSource(t *testing.T, contract, lang string) string {
	t.Helper()
	p, err := filepath.Abs(filepath.Join(env("QVMSC_CONTRACT_DIR", "contracts"), contract, lang, sources[lang]))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(p); err != nil {
		t.Fatalf("contract source missing: %v", err)
	}
	return p
}

// dockerPipe runs an image with input on stdin and returns its stdout.
func dockerPipe(ctx context.Context, image string, input []byte, args ...string) ([]byte, error) {
	argv := append([]string{"run", "--platform=linux/amd64", "--hostname", "localhost",
		"--network=none", "--rm", "-i", image}, args...)
	cmd := exec.CommandContext(ctx, "docker", argv...)
	cmd.Stdin = bytes.NewReader(input)
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	if err := cmd.Run(); err != nil {
		return nil, fmt.Errorf("docker run %s %v: %w\n%s\n%s", image, args, err,
			tail(stderr.String(), 4000), tail(stdout.String(), 2000))
	}
	if stdout.Len() == 0 {
		return nil, fmt.Errorf("docker run %s %v: empty output\n%s", image, args, tail(stderr.String(), 4000))
	}
	return stdout.Bytes(), nil
}

// compilerTag picks the image tag of the language's compiler. With
// QVMSC_COMPILER_DIR set it reads <dir>/<lang>/VERSION; otherwise it uses the
// newest "-nonroot" tag of <registry>/compiler/<lang> found in the local Docker
// image store.
func compilerTag(registry, lang string) (string, error) {
	if dir := env("QVMSC_COMPILER_DIR", ""); dir != "" {
		ver, err := os.ReadFile(filepath.Join(dir, lang, "VERSION"))
		if err != nil {
			return "", err
		}
		return strings.TrimSpace(string(ver)) + "-nonroot", nil
	}
	out, err := exec.Command("docker", "images", "--format", "{{.Tag}}", registry+"/compiler/"+lang).Output()
	if err != nil {
		return "", fmt.Errorf("list local %s/compiler/%s images: %w", registry, lang, err)
	}
	var tags []string
	for _, tag := range strings.Fields(string(out)) {
		if strings.HasSuffix(tag, "-nonroot") {
			tags = append(tags, tag)
		}
	}
	if len(tags) == 0 {
		return "", fmt.Errorf("no local %s/compiler/%s:*-nonroot image; build it first or set QVMSC_COMPILER_DIR", registry, lang)
	}
	sort.Strings(tags)
	return tags[len(tags)-1], nil
}

func compile(t *testing.T, lang, src, bin string) {
	t.Helper()
	registry := env("QVMSC_REGISTRY", "img.qan.dev")
	tag, err := compilerTag(registry, lang)
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(src)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	defer cancel()
	stage := func(name, image string, input []byte, args ...string) []byte {
		out, err := dockerPipe(ctx, registry+"/"+image+"/"+lang+":"+tag, input, args...)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		return out
	}
	switch p := env("QVMSC_PIPELINE", "filtered"); p {
	case "filtered":
		pem := stage("precompile", "precompiler", code, "/dev/stdin")
		filtered := stage("filter", "precompiler", pem, "-filter", "/dev/stdin")
		code = stage("deprecompile", "precompiler", filtered, "-deprecompile", "/dev/stdin")
	case "source":
	default:
		t.Fatalf("QVMSC_PIPELINE: unknown value %q", p)
	}
	if err := os.WriteFile(bin, stage("compile", "compiler", code, "-binary"), 0o755); err != nil {
		t.Fatal(err)
	}
}

type result struct {
	code           int
	stdout, stderr string
}

// execute runs the binary with exactly the given environment.
func execute(t *testing.T, bin string, envs []string, args ...string) result {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, args...)
	cmd.Env = append([]string{}, envs...) // non-nil: never inherit the host env
	cmd.Dir = filepath.Dir(bin)
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	err := cmd.Run()
	var exit *exec.ExitError
	if err != nil && !errors.As(err, &exit) {
		t.Fatalf("run %v: %v", args, err)
	}
	return result{cmd.ProcessState.ExitCode(), stdout.String(), stderr.String()}
}

// check compares one run with the expected outcome. Set exactly one of lines
// and fail.
func check(t *testing.T, what string, got result, lines []string, fail string) {
	t.Helper()
	wantCode, wantOut, wantErr := 0, "", ""
	if fail != "" {
		wantCode, wantErr = 1, "error: "+fail+"\n"
	} else {
		for _, l := range lines {
			wantOut += l + "\n"
		}
	}
	if got.code != wantCode || got.stdout != wantOut || (fail != "" && got.stderr != wantErr) {
		t.Errorf("%s:\n  got  exit=%d stdout=%q stderr=%q\n  want exit=%d stdout=%q stderr=%q",
			what, got.code, got.stdout, got.stderr, wantCode, wantOut, wantErr)
	}
}

// vm is a minimal model of the chain's QVM storage rules.
type vm struct{ store map[string]string }

// envs mirrors the node: tx and block data, one DB_<key> for each non-empty
// key in the access list, and DB_QVM_INITIALIZED after deploy.
func (m *vm) envs(sender string, reads []string, deployed bool) []string {
	envs := []string{
		"MSG_SENDER=" + sender, "MSG_VALUE=0", "TX_ORIGIN=" + sender, "TX_GASPRICE=1",
		"BLOCK_NUMBER=1", "BLOCK_TIMESTAMP=1700000000", "BLOCK_CHAINID=1121", "BLOCK_GASLIMIT=3000000",
	}
	for _, k := range reads {
		if v := m.store[k]; v != "" {
			envs = append(envs, "DB_"+k+"="+v)
		}
	}
	if deployed {
		envs = append(envs, "DB_QVM_INITIALIZED=true")
	}
	return envs
}

// apply stores the DBW lines, enforcing the node parser's limits.
func (m *vm) apply(stdout string) error {
	for _, line := range strings.Split(stdout, "\n") {
		kv, isWrite := strings.CutPrefix(line, "DBW=")
		if !isWrite {
			continue
		}
		parts := strings.Split(kv, "=")
		if len(parts) != 2 {
			return fmt.Errorf("invalid DBW line %q", line)
		}
		for _, s := range parts {
			if len(s) > 32 || strings.HasPrefix(strings.ToLower(s), "0x") {
				return fmt.Errorf("DBW key or value %q is longer than 32 bytes or starts with 0x", s)
			}
		}
		m.store[parts[0]] = parts[1]
	}
	return nil
}

// runScenario plays a scenario against a native binary, with the storage kept
// in memory.
func runScenario(t *testing.T, bin string, sc scenario) {
	t.Helper()
	sub := expander(senderOwner, senderOther)
	actors := map[string]string{actorOwner: senderOwner, actorOther: senderOther}
	m := &vm{store: map[string]string{}}

	// The pretest and the deploy both run `construct`.
	deploy := execute(t, bin, m.envs(senderOwner, nil, false), "construct")
	check(t, "construct", deploy, expandAll(sub, sc.construct), "")
	if err := m.apply(deploy.stdout); err != nil || t.Failed() {
		t.Fatalf("construct failed (apply: %v)", err)
	}
	for i, s := range sc.steps {
		args := expandAll(sub, s.args)
		what := fmt.Sprintf("step %d: %s %v", i+1, s.as, args)
		got := execute(t, bin, m.envs(actors[s.as], expandAll(sub, s.reads), true), args...)
		check(t, what, got, expandAll(sub, s.lines), s.fail)
		if got.code == 0 {
			if err := m.apply(got.stdout); err != nil {
				t.Fatalf("%s: %v", what, err)
			}
		}
		if t.Failed() {
			t.FailNow() // later steps depend on this one
		}
	}
}

func TestBareMetal(t *testing.T) {
	if os.Getenv("QVMSC_BAREMETAL") != "1" {
		t.Skip("set QVMSC_BAREMETAL=1 to compile and run the contracts on this host")
	}
	langs := selectedLanguages(t)
	scs := selectedScenarios(t)
	for _, lang := range langs {
		t.Run(lang, func(t *testing.T) {
			if os.Getenv("QVMSC_PARALLEL") == "1" {
				t.Parallel()
			}
			for _, sc := range scs {
				t.Run(sc.contract, func(t *testing.T) {
					dir := t.TempDir()
					if keep := os.Getenv("QVMSC_BINDIR"); keep != "" {
						dir = keep
						if err := os.MkdirAll(dir, 0o755); err != nil {
							t.Fatal(err)
						}
					}
					bin, err := filepath.Abs(filepath.Join(dir, lang+"-"+sc.contract))
					if err != nil {
						t.Fatal(err)
					}
					compile(t, lang, contractSource(t, sc.contract, lang), bin)
					t.Run("scenario", func(t *testing.T) { runScenario(t, bin, sc) })
					t.Run("edge", func(t *testing.T) { runEdges(t, bin, sc.contract) })
				})
			}
		})
	}
}
