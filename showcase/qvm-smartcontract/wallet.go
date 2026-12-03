package qvmsc

import (
	"context"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/FactomProject/btcutilecc"
	"github.com/tyler-smith/go-bip32"
	"github.com/tyler-smith/go-bip39"
	"golang.org/x/crypto/sha3"
)

const hardened = uint32(0x80000000)

// deriveKeyHex returns the hex secp256k1 private key (no 0x prefix) for
// BIP-44 path m/44'/60'/0'/0/<slot>, the same derivation the chain's
// xlink signers and eth_account use.
func deriveKeyHex(mnemonic string, slot uint32) (string, error) {
	mnemonic = strings.TrimSpace(mnemonic)
	if !bip39.IsMnemonicValid(mnemonic) {
		return "", fmt.Errorf("mnemonic is not a valid BIP-39 phrase")
	}
	master, err := bip32.NewMasterKey(bip39.NewSeed(mnemonic, ""))
	if err != nil {
		return "", err
	}
	path := []uint32{44 + hardened, 60 + hardened, hardened, 0, slot}
	k := master
	for _, idx := range path {
		if k, err = k.NewChildKey(idx); err != nil {
			return "", err
		}
	}
	return hex.EncodeToString(k.Key), nil
}

// addressOf returns the 0x-prefixed Ethereum address of a hex private key.
func addressOf(keyHex string) (string, error) {
	key, err := hex.DecodeString(keyHex)
	if err != nil {
		return "", err
	}
	x, y := btcutil.Secp256k1().ScalarBaseMult(key)
	var pub [64]byte
	x.FillBytes(pub[:32])
	y.FillBytes(pub[32:])
	h := sha3.NewLegacyKeccak256()
	h.Write(pub[:])
	return "0x" + hex.EncodeToString(h.Sum(nil)[12:]), nil
}

// writeKeyFile stores a private key in dir with owner-only permissions and
// returns its path. qvmctl reads keys from files, so the key never goes on
// a command line.
func writeKeyFile(dir string, slot uint32, keyHex string) (string, error) {
	p := filepath.Join(dir, fmt.Sprintf("wallet-%d.hex", slot))
	if err := os.WriteFile(p, []byte(keyHex+"\n"), 0o600); err != nil {
		return "", err
	}
	return p, nil
}

// wallet is one test account: a BIP-44 slot and its key file.
type wallet struct {
	slot    uint32
	address string
	keyPath string
}

// walletPool hands out wallets to tests. A test takes one with Acquire and
// returns it with Release, so at most len(wallets) tests run at a time, and
// no wallet is ever used by two tests at once (its nonce stays in order).
type walletPool struct {
	free chan *wallet
}

func newWalletPool(wallets []*wallet) *walletPool {
	p := &walletPool{free: make(chan *wallet, len(wallets))}
	for _, w := range wallets {
		p.free <- w
	}
	return p
}

// Acquire blocks until a wallet is free or ctx is done.
func (p *walletPool) Acquire(ctx context.Context) (*wallet, error) {
	select {
	case w := <-p.free:
		return w, nil
	case <-ctx.Done():
		return nil, fmt.Errorf("no wallet became free: %w", ctx.Err())
	}
}

// Release returns a wallet to the pool.
func (p *walletPool) Release(w *wallet) {
	p.free <- w
}
