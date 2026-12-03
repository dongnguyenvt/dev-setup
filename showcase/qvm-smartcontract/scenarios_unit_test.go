package qvmsc

import (
	"slices"
	"strings"
	"testing"
)

// These tests need no docker or chain.

// The well-known development mnemonic and its first two accounts.
func TestDeriveAddress(t *testing.T) {
	const mnemonic = "test test test test test test test test test test test junk"
	for slot, want := range []string{
		"0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266",
		"0x70997970C51812dc3A010C7d01b50e0d17dc79C8",
	} {
		key, err := deriveKeyHex(mnemonic, uint32(slot))
		if err != nil {
			t.Fatal(err)
		}
		got, err := addressOf(key)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.EqualFold(got, want) {
			t.Errorf("slot %d: address %s, want %s", slot, got, want)
		}
	}
}

func TestParseSlots(t *testing.T) {
	got, err := parseSlots("7, 1002-1004")
	if err != nil || !slices.Equal(got, []uint32{7, 1002, 1003, 1004}) {
		t.Errorf("parseSlots = %v, %v", got, err)
	}
	for _, bad := range []string{"", "7,", "4-1", "1-3,2", "a"} {
		if _, err := parseSlots(bad); err == nil {
			t.Errorf("parseSlots(%q) succeeded", bad)
		}
	}
}

func TestCallOutput(t *testing.T) {
	log := `time="x" level=info msg="contract called" blockNumber=7 contract=0xabc stdout="result: yes=1 no=1" tx=0x1`
	if got, ok := callOutput(log); !ok || got != "result: yes=1 no=1" {
		t.Errorf("callOutput = %q, %v", got, ok)
	}
}

// Every DBW the scenarios expect must satisfy the chain's limits, and every key
// a successful step reads or writes must be consistent with the spec's access
// list rule.
func TestScenariosFitChainLimits(t *testing.T) {
	sub := expander(senderOwner, senderOther)
	m := &vm{store: map[string]string{}}
	for _, sc := range scenarios {
		lines := expandAll(sub, sc.construct)
		for _, s := range sc.steps {
			if (s.fail == "") == (len(s.lines) == 0) {
				t.Errorf("%s %v: set exactly one of lines and fail", sc.contract, s.args)
			}
			lines = append(lines, expandAll(sub, s.lines)...)
			for _, k := range expandAll(sub, s.reads) {
				if len(k) > 32 {
					t.Errorf("%s: key %q longer than 32 bytes", sc.contract, k)
				}
			}
		}
		if err := m.apply(strings.Join(lines, "\n")); err != nil {
			t.Errorf("%s: %v", sc.contract, err)
		}
	}
}
