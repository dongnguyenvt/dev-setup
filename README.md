# QVM test setup private chain

A local private proof-of-stake chain for testing QVM smart contracts. It runs
on a single Kubernetes (k3s) node and consists of 7 participants, each an
execution layer (EL), consensus layer (CL) and validator client (VC) node
(`el-1..7`, `cl-1..7`, `vc-1..7`), plus the QVM manager and the xlink signers.

## Prerequisites

Reference machine:

| Component | Version |
|-----------|---------|
| Ubuntu    | 24.04 LTS |
| Docker    | 29.x (Engine) |
| k3s       | v1.37.x |

> **Note:** Ubuntu is the only tested platform. Other platforms (Alpine, macOS,
> etc.) are not tested and may not work.

Goal: Docker and k3s share **one image store**, so a locally built image is
immediately usable by Kubernetes. No `docker save` / `docker export` followed
by `ctr images import`.

### 1. Ubuntu

```sh
sudo apt update && sudo apt upgrade -y
sudo apt install -y curl ca-certificates git python3 gettext-base
```

`gettext-base` provides `envsubst`, used by `localize.sh`. `python3` (the standard library only, no packages) is used by the chain
operator scripts for mnemonic and EL node key derivation. Ubuntu 24.04 ships
Python 3.12. The showcase tests need no extra tools: they run from Docker
images (see the showcase test images).

cgroup v2 with the systemd cgroup driver is the default on 24.04. Keep it.

### 2. Docker

Install Docker Engine from the official apt repository:
<https://docs.docker.com/engine/install/ubuntu/>

```sh
sudo usermod -aG docker "$USER"   # log out and back in afterwards
```

#### Use the containerd image store

Enable the containerd snapshotter and set the containerd namespace to
`default`, so Docker stores images in the `default` namespace.

`/etc/docker/daemon.json`:

```json
{
  "features": {
    "containerd-snapshotter": true
  },
  "containerd-namespace": "default"
}
```

```sh
sudo systemctl restart docker
```

Switching the image store hides existing images and containers (they stay on
disk under the old `overlay2` store). Re-pull or rebuild what you need.

Verify:

```sh
docker info -f '{{ .DriverStatus }}'
# [[driver-type io.containerd.snapshotter.v1]]
sudo ctr -n default images ls     # Docker images appear here
```

### 3. k3s

Run k3s on the Docker runtime. The kubelet then pulls from Docker's own image
store, so images built with `docker build` are available to pods directly.

```sh
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server --docker" sh -
```

Or persist it in `/etc/rancher/k3s/config.yaml`:

```yaml
docker: true
```

Verify:

```sh
sudo k3s kubectl get nodes -o wide
# CONTAINER-RUNTIME column shows docker://
```

Use `imagePullPolicy: IfNotPresent` (or `Never`) on workloads that use local
images, otherwise Kubernetes tries to pull `:latest` tags from a registry.

### Quick check

```sh
docker build -t demo:local .
sudo k3s kubectl run demo --image=demo:local --image-pull-policy=Never
```

The pod should start without any export or import step.

## Build docker phase

Build every component image locally. Nothing is pushed: run each `build.sh`
without a push argument (`yes` / non-empty enables `docker push`).

Each repo is a sibling checkout. Git
submodules (`pkg`, `reverie`, `minijvm`, `gpython`, `qan_proxy`, nested
`compiler` / `sdk` / `contract` ...) are built as part of their parent repo and
are **not** built separately.

Each row maps a repo (`<git_org>/<git_project>`) to the image name it builds.
The registry defaults to `img.qan.dev` when `CI_REGISTRY` is unset.

### Core components

| Repo | Build | Output image (local) |
|------|-------|----------------------|
| `research/geth-integration` | `docker build -t img.qan.dev/research/geth-integration:latest --progress plain -f local.Dockerfile .` (its `build.sh` is CI-only, so use `local.Dockerfile`) | `img.qan.dev/research/geth-integration:latest` |
| `migrate/hermit` | `./build.sh` | `img.qan.dev/migrate/hermit:latest` |
| `qvmtest/qvm` | `./build.sh` | `qvmtest/qvm:local` (also tagged `img.qan.dev/qvmtest/qvm:latest`) |
| `qvm/qvmctl` | `./build.sh` | `img.qan.dev/qvm/qvmctl:latest` on `main`, else `:<branch>`; also tagged `qanplatform/qvmctl:<same tag>` |
| `qvmtest/xlink` | `./build.sh` | `img.qan.dev/qvmtest/xlink:latest` |

### Compiler images

Run `./build.sh` in each repo. Each language compiler builds `Dockerfile`,
then compiles sample contracts with the new image and checks their checksums
(needs Docker; the `*.Dockerfile` bases are pulled from the internet).
The tag is the repo's `VERSION` file plus `-nonroot`.

| Repo | Output image (local) |
|------|----------------------|
| `compiler/buildtools` | `img.qan.dev/compiler/buildtools` and `img.qan.dev/compiler/buildtools:cbase` |
| `compiler/qvm-compiler` | `img.qan.dev/compiler/qvm-compiler:v2` |
| `compiler/c` | `img.qan.dev/compiler/c:v2.4.0-nonroot` |
| `compiler/cxx` | `img.qan.dev/compiler/cxx:v3.4.0-nonroot` |
| `compiler/csharp` | `img.qan.dev/compiler/csharp:v4.4.0-nonroot` |
| `compiler/golang` | `img.qan.dev/compiler/golang:v1.4.0-nonroot` |
| `compiler/java` | `img.qan.dev/compiler/java:v5.4.0-nonroot` |
| `compiler/javascript` | `img.qan.dev/compiler/javascript:v6.4.0-nonroot` |
| `compiler/kotlin` | `img.qan.dev/compiler/kotlin:v7.4.0-nonroot` |
| `compiler/perl` | `img.qan.dev/compiler/perl:v8.4.0-nonroot` |
| `compiler/php` | `img.qan.dev/compiler/php:v9.4.0-nonroot` |
| `compiler/python` | `img.qan.dev/compiler/python:v10.4.0-nonroot` |
| `compiler/ruby` | `img.qan.dev/compiler/ruby:v11.4.0-nonroot` |
| `compiler/rust` | `img.qan.dev/compiler/rust:v12.4.0-nonroot` |
| `compiler/scala` | `img.qan.dev/compiler/scala:v13.4.0-nonroot` |
| `compiler/typescript` | `img.qan.dev/compiler/typescript:v14.4.0-nonroot` |

`compiler/compiler` and `compiler/sdk` have no `build.sh` / image: they are
libraries consumed by the repos above.

#### Build order

1. `compiler/buildtools` and `compiler/qvm-compiler`
2. `compiler/javascript`
3. `compiler/typescript` and `compiler/kotlin` (after `javascript`)
4. The remaining language compilers (any order)

`compiler/buildtools` must come first: the `c`, `cxx`, `java`, `javascript`,
`kotlin`, `php`, `ruby` and `typescript` Dockerfiles use
`img.qan.dev/compiler/buildtools:cbase` as their base image.

### Precompiler images

Run `./build.sh` in each repo (it calls `pkg/build.sh <language>`, which builds
`cmd/Dockerfile`). The tag is `pkg/precompile/<language>/VERSION` plus
`-nonroot`, which matches the compiler version.

| Repo | Output image (local) |
|------|----------------------|
| `precompiler/c` | `img.qan.dev/precompiler/c:v2.4.0-nonroot` |
| `precompiler/cxx` | `img.qan.dev/precompiler/cxx:v3.4.0-nonroot` |
| `precompiler/csharp` | `img.qan.dev/precompiler/csharp:v4.4.0-nonroot` |
| `precompiler/golang` | `img.qan.dev/precompiler/golang:v1.4.0-nonroot` |
| `precompiler/java` | `img.qan.dev/precompiler/java:v5.4.0-nonroot` |
| `precompiler/javascript` | `img.qan.dev/precompiler/javascript:v6.4.0-nonroot` |
| `precompiler/kotlin` | `img.qan.dev/precompiler/kotlin:v7.4.0-nonroot` |
| `precompiler/perl` | `img.qan.dev/precompiler/perl:v8.4.0-nonroot` |
| `precompiler/php` | `img.qan.dev/precompiler/php:v9.4.0-nonroot` |
| `precompiler/python` | `img.qan.dev/precompiler/python:v10.4.0-nonroot` |
| `precompiler/ruby` | `img.qan.dev/precompiler/ruby:v11.4.0-nonroot` |
| `precompiler/rust` | `img.qan.dev/precompiler/rust:v12.4.0-nonroot` |
| `precompiler/scala` | `img.qan.dev/precompiler/scala:v13.4.0-nonroot` |
| `precompiler/typescript` | `img.qan.dev/precompiler/typescript:v14.4.0-nonroot` |

### External public image dependencies

These images are pulled from public registries, not built here. Images on
`img.qan.dev` are private and are built above.

| Image | Used for |
|-------|----------|
| `docker.io/sigp/lighthouse:v8.2.3` | Consensus layer (CL) and validator client (VC) |
| `docker.io/curlimages/curl:8.11.1` | CL init container |
| `ethpandaops/ethereum-genesis-generator:6.2.3` | Genesis generator |
| `ethpandaops/dora:v1.24.4-amd64` | Dora chain explorer |
| `alpine:3.21` | Install / init containers |
| `valkey/valkey:8-alpine` | Valkey (QVM) |
| `docker.io/library/python:3.12-slim` | Used by 3 manifests |

Pre-pull them to avoid pulling at deploy time:

```sh
docker pull docker.io/sigp/lighthouse:v8.2.3
docker pull docker.io/curlimages/curl:8.11.1
docker pull ethpandaops/ethereum-genesis-generator:6.2.3
docker pull ethpandaops/dora:v1.24.4-amd64
docker pull alpine:3.21
docker pull valkey/valkey:8-alpine
docker pull docker.io/library/python:3.12-slim
```

## Bootstrap the chain

The chain is deployed to the single-node k3s cluster set up above (namespace
`chaintest`, host data under `$HOME/data/pos`). The `chain/` directory holds
the operator scripts (`chain/scripts`) and the Kubernetes manifests
(`chain/k8s`). Steps 0 to 4 run from inside `chain/`.

Every manifest uses only images from the build phase or the public image list,
all with `imagePullPolicy: IfNotPresent`, so nothing is pulled at deploy time.
The EL runs `img.qan.dev/research/geth-integration:latest`, the QVM manager
`img.qan.dev/qvmtest/qvm:latest` and the xlink signers
`img.qan.dev/qvmtest/xlink:latest`.

### Chain parameters

| Item | Value |
|------|-------|
| Chain id | `1121` |
| Slot duration | 6 s |
| Participants | 7 |
| Validators per participant | 16 (minimum 16), 112 in total |
| Fee recipient / withdrawal address | `0xeFcCD032b1e7FD0379337034abb59d98C84beb8d` |
| Gas limit | `60000000` |
| Genesis time | seed time + 60 s (override with `GENESIS_OFFSET_SECONDS`; see [Genesis time offset](#genesis-time-offset)) |

### 0. Prepare

The manifests pin pods to one node and mount host data from one directory.
Point them at this machine once (defaults: the single Ready node reported by
`kubectl`, and `$HOME/data/pos`):

```sh
export KUBECONFIG=/absolute/path/to/kubeconfig
cd chain
./scripts/localize.sh                       # or: ./scripts/localize.sh <node> <host-data-dir>
```

It rewrites the node name and host data path in `k8s/` and `scripts/`, and
creates the host data directory as you (otherwise kubelet creates it, and
its parents, as root), and fills in the user and group the pods run as with
`envsubst`. The manifests carry
`${QVM_UID}`, `${QVM_GID}` and `${DOCKER_GID}` placeholders for them. Defaults:
the current user's uid and gid, and the group that owns `/var/run/docker.sock`
(the EL joins it to reach Docker). Override with environment variables:

```sh
QVM_UID=1001 QVM_GID=1001 DOCKER_GID=999 ./scripts/localize.sh
```

The pods (EL, CL, VC, Dora) then run as that user, and the host data belongs to
it. The script has nothing left to change on a second run; `git checkout chain/`
resets the bundle.

Create the chain mnemonic (24 BIP-39 words, one line, mode 600). `01-seed.sh`
also accepts an existing mnemonic file, and creates one itself if none is
given:

```sh
python3 scripts/mnemonic_gen.py -o secrets/mnemonic
```

Keep it: the same mnemonic derives the validators, EL node keys, xlink signers
and test wallets. `chain/secrets/` is git-ignored.

### 1. Generate genesis

Always use local prebuilt images (see the build phase and the public image
list); nothing is pulled from a registry. This step needs: `img.qan.dev/qvmtest/xlink:latest`,
`ethpandaops/ethereum-genesis-generator:6.2.3`, `alpine:3.21`.

**Seed.** Creates the namespace and the Secrets / ConfigMaps genesis reads
(mnemonic, JWT, keystore password, EL node keys, chain parameters):

```sh
export KUBECONFIG=/absolute/path/to/kubeconfig
kubectl config current-context        # must print: default
kubectl get nodes

./scripts/01-seed.sh secrets/mnemonic
```

Prompts:

| Prompt | Default |
|--------|---------|
| Mnemonic file | the path argument; 12/15/18/21/24 BIP-39 words |
| JWT file | `secrets/jwt`; created with `openssl rand -hex 32` if absent |
| Keystore password | `secrets/keystore-pass`; empty input generates a random one |
| Registry credentials | server `img.qan.dev`, user and password `dummy` (override with `REGISTRY_SERVER`, `REGISTRY_USERNAME`, `REGISTRY_PASSWORD`). No registry is contacted: all images are the local prebuilt ones |
| Genesis time | now + 60 s (see [Genesis time offset](#genesis-time-offset)) |

Without a TTY, seed keeps existing objects, reads defaults from the
environment (`MNEMONIC_FILE`, `JWT_FILE`, `KEYSTORE_PASSWORD_FILE`,
`GENESIS_OFFSET_SECONDS`) and exits 1 if a required value (the mnemonic) is
missing.

**Run the genesis Job.** Generates the execution and consensus genesis and the
BLS enrollment of all genesis validators:

```sh
kubectl -n chaintest delete job genesis-1 --ignore-not-found --wait=true
kubectl apply -f k8s/jobs/genesis-1.yaml
kubectl -n chaintest wait --for=condition=complete job/genesis-1 --timeout=1800s
```

Do not run the all-in-one apply script yet: it also starts the whole chain.

### 2. Verify genesis

```sh
kubectl -n chaintest get job genesis-1        # Complete 1/1
kubectl -n chaintest logs job/genesis-1 | tail   # ends with GENESIS_OK

ls $HOME/data/pos/shared/genesis
cat $HOME/data/pos/shared/READY               # equals the genesis timestamp
```

Expected in `$HOME/data/pos/shared/genesis`: `genesis.json`, `genesis.ssz`,
`config.yaml`, `validators-bls-pubkeys.txt`, plus `parsed/`.

#### Genesis time offset

The genesis timestamp is an absolute time, fixed when seed runs:
`seed time + GENESIS_OFFSET_SECONDS` (default 60). It is stored and reused, so
it does not move when the genesis Job starts later.

The offset is the head start for generating genesis and bringing the chain up
before the chain's own clock reaches that timestamp. It should be long enough
for the genesis Job to finish, so the nodes do not start after genesis time.

- Default 60 s suits an average machine.
- On a strong machine the Job finishes sooner, so a shorter offset such as
  30 s is fine: `GENESIS_OFFSET_SECONDS=30 ./scripts/01-seed.sh`.
- On a slow machine, or if the Job is slow to start (e.g. images not yet
  local), raise it.
- If you wait long between seed and the Job, the timestamp is already in the
  past. Re-seed with a fresh timestamp (wipe host data first if genesis was
  already generated).

### Re-running

Generation is idempotent per genesis timestamp:

- `READY` matches the seeded timestamp: the Job reuses the existing genesis.
- `READY` differs from the seeded timestamp: the Job exits 1.
- Genesis files without `READY`: the Job exits 1.

To start over with a new genesis, tear down and wipe the host data, then seed
again:

```sh
./scripts/remove_cluster.sh --host-data --force
```

### 3. Start the chain

Bring up the validator keys, 7 execution/consensus/validator nodes, Valkey, the
QVM manager, the Dora explorer and the xlink signers on the local k3s
cluster. Run it from the bundle with a clean environment:

```sh
env -i PATH="$PATH" HOME="$HOME" KUBECONFIG="${KUBECONFIG:-}" ./scripts/02-apply.sh
```

If `$HOME/data/pos` still holds data from an earlier run, wipe it first
(`./scripts/remove_cluster.sh --host-data --force`), then
seed again: new genesis cannot be generated on top of old data.

What the script does, in order, stopping on the first failure:

1. Re-applies the `genesis-1` Job (idempotent: reuses the genesis already
   generated for the seeded timestamp).
2. Creates the `vc-keys-1..7` Jobs and waits for all to complete (validator
   keystores).
3. Starts Valkey, then participants 1 to 7 one at a time (EL, CL and VC
   StatefulSets, 3 s apart).
4. Waits for every VC to roll out, then runs the `vc-import-1..7` Jobs to load
   the validator keys.
5. Starts the QVM manager, Dora and the xlink signers `xlink-1..7` and
   `xlink-1000..1004`. The showcase apps are not started here (see
   [Showcase apps](#showcase-apps)).
6. Runs the `validator-enrollment-check` Job: every beacon validator must be
   enrolled in the XLINK contract, otherwise the script exits 1.

On a fast machine the whole run takes about 3 minutes. It ends with:

```
02-apply.sh: chain, Dora explorer and xlink signers applied.
```

(The message says "explorers" for the Dora explorer.)

### 4. Verify the chain is running

```sh
kubectl -n chaintest get pods          # all Running; jobs Completed
kubectl -n chaintest get jobs          # genesis-1, vc-keys-*, vc-import-*, validator-enrollment-check Complete

kubectl -n chaintest run dbg --rm -i --restart=Never \
  --image=curlimages/curl:8.11.1 --image-pull-policy=Never -- sh -c '
    curl -s -X POST http://el-1:8545 -H "Content-Type: application/json" \
      --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_blockNumber\",\"params\":[]}"; echo
    curl -s http://cl-1:4000/eth/v1/node/syncing; echo
    curl -s -o /dev/null -w "dora %{http_code}\n" http://dora:8080/'
```

Healthy output:

- `eth_blockNumber` returns a block number that grows over time.
- The beacon node reports `"is_syncing":false` and `"sync_distance":"0"`, with
  `head_slot` advancing (one slot per 6 s).
- Dora answers `dora 200`.

Open the explorer:

```sh
kubectl -n chaintest port-forward service/dora 8080:8080
# http://localhost:8080
```

### Tear down

```sh
./scripts/remove_cluster.sh              # delete all chaintest resources
./scripts/remove_cluster.sh --host-data  # also wipe $HOME/data/pos (asks first)
./scripts/remove_cluster.sh --host-data --force   # same, no prompts (uses sudo if needed)
```

## Showcase apps

Two optional apps run against the live chain. They are not part of the chain
bring-up: deploy them yourself once the chain is running (all steps above done,
`validator-enrollment-check` complete), watch their output, and remove them
when done. Run from `chain/`.

Both install their Python packages when the pod starts (`eth-account` from
PyPI; `xlink-contract-eoa` also downloads `solc` 0.8.26), so the node needs
internet access at that point. They use the chain mnemonic from Secret
`mnemonic`.

### send-fund: continuous transfers

Sends 1 to 5 transfers of 1 ETH per round (one round every 6 s) from funded
wallets (slots 0-6) to the test wallets (slots 1000-1004). A round may also
send one transfer that is expected to fail (to a wallet in slots 2000-2004) and
one to the burn address `0x000000000000000000000000000000000000dEaD` that is
expected to pass.

```sh
kubectl apply -f k8s/apps/send-fund.yaml
kubectl -n chaintest rollout status deployment/send-fund
kubectl -n chaintest logs deployment/send-fund -f --tail=20
```

Healthy output: a start line (`chain 1121 via http://el-1:8545; sender slots
0-6; recipient slots 1000-1004`), then `round: N tx` lines followed by one
`tx 0x... <from> -> <to> 1 ETH: ok (...)` line per transfer. An `ERROR tx from
slot ... failed: ... invalid xlink` line is a sender that is not registered in
the XLINK contract; it is a rejected transfer, not a crash.

Check the effect on a wallet balance (replace `0x...` with a recipient address
from the log):

```sh
kubectl -n chaintest run dbg --rm -i --restart=Never --image=curlimages/curl:8.11.1 \
  --image-pull-policy=Never -- sh -c 'curl -s -X POST http://el-1:8545 \
  -H "Content-Type: application/json" \
  --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_getBalance\",\"params\":[\"0x...\",\"latest\"]}"'
```

Remove it:

```sh
kubectl delete -f k8s/apps/send-fund.yaml
```

### xlink-contract-eoa: XLINK rule check

Deploys a small probe contract and checks the XLINK rules for contract calls
and transfers to externally owned accounts (registered and unregistered
senders and recipients, with and without value). It reruns every 15 minutes
(`XLINK_EOA_INTERVAL_SECONDS`, default 900).

Its sender (wallet slot 1000) spends about 5 ETH per run and is funded only by
`send-fund`. Run `send-fund` for a few minutes first and keep it running
alongside (they use different sender slots); otherwise the two cases that
transfer 1 and 2 ETH to a fresh account fail with `insufficient funds` instead
of the XLINK rejection, and the run ends `9/11`.

```sh
kubectl apply -f k8s/apps/xlink-contract-eoa.yaml
kubectl -n chaintest rollout status deployment/xlink-contract-eoa
kubectl -n chaintest logs deployment/xlink-contract-eoa -f
```

After the tool setup, one run prints a `probe deployed at 0x...` line, a `PASS`
or `FAIL` row per case and a summary. A good run ends with:

```
11/11 cases matched expectations
```

A `FAIL` row names the case whose outcome differed from its expectation
(`expected=` against `actual=`). Remove it:

```sh
kubectl delete -f k8s/apps/xlink-contract-eoa.yaml
```

Both apps send transactions from wallet slots that the contract showcase below
also uses (see its slot table). Delete both before running that showcase,
otherwise two senders share a nonce.

## Showcase test images

The showcase tests below run in Docker containers, so the test machine needs
only Docker and `kubectl`: no Go, no Python packages, no `qvmctl` binary.

- **Go tests (QVM contract suites):** one image, `qvm-showcase-go:local`, built
  once after the build phase. It holds the compiled test binary on top of
  `img.qan.dev/qvm/qvmctl:latest` (`qvmctl`, Docker CLI, `solc`) plus the sample
  contracts. Go modules download at build time.

  ```sh
  ./showcase/build.sh
  ```

- **Python tests (`xlink-bls`, key derivation):** no image to build. They run
  in a stock `python:3.12-slim` container that installs `eth-account` at start
  (needs internet) and mounts the test scripts and `xlink-cli-bls` (taken from
  the xlink image).
  Mounting a file out of an image (`--mount type=image`) needs Docker Engine 28
  or newer; the reference machine runs 29.

Both use the host Docker daemon (`/var/run/docker.sock`, to run the toolchain
images) or the host network (to reach the RPC port-forward). Two wrappers set
this up: `showcase/run-go.sh` and `showcase/run-py.sh`. Both read the chain
mnemonic from `chain/secrets/mnemonic`, or from `MNEMONIC_FILE`.

Reach the RPC from the host for everything below:

```sh
kubectl -n chaintest port-forward svc/el-1 8545:8545 &
```

## QVM contract deploy & test showcase

Deploy a QVM smart contract to the running chain and exercise it. The sample is
the `stdout` contract: `register <user>` stores the user name, counts users and
prints the previous user name on stdout.

Prerequisites:

- The chain from the bootstrap phase is running and producing blocks, and the
  RPC port-forward above is up.
- The image `img.qan.dev/qvm/qvmctl:latest` (build phase) and the stock
  `python:3.12-slim` (public image list).
- The local precompiler and compiler images of the language you deploy
  (`img.qan.dev/precompiler/<lang>` and `img.qan.dev/compiler/<lang>`, build
  phase). The toolchain images are local, so nothing is pulled. This showcase
  uses `c`.

`qvmctl` runs from its image. Define a helper (it shares your current
directory as `/ws`, `/tmp` for key files, the Docker socket for the toolchain
images, and the host network for the RPC):

```sh
qvmctl() {
  docker run --rm --network host -v /var/run/docker.sock:/var/run/docker.sock \
    -v /tmp:/tmp -v "$PWD":/ws img.qan.dev/qvm/qvmctl:latest "$@"
}
```

### 1. Pick a wallet

Wallets are derived from the chain mnemonic with the BIP-44 path
`m/44'/60'/0'/0/<slot>`. A wallet must be funded and registered in the XLINK
contract: deploying from an unregistered account (for example slot 0) fails
with `invalid xlink`.

| Slots | State | Use |
|-------|-------|-----|
| `0-6` | funded | used by the `send-fund` app as senders, when it is deployed |
| `1-7` | XLINK-registered | used by the validator signers |
| `1000`, `1001` | funded, XLINK-registered | used by the `xlink-contract-eoa` app (every 15 min), when it is deployed |
| `1002-1004` | funded, XLINK-registered | free: use these |

Avoid the slots used by the other workloads: two senders on one account collide
on nonces and a deploy or call is replaced and never mined.

Derive the key for slot 1002 into a file (a private key; keep it out of git):

```sh
umask 077
docker run --rm -i -v "$PWD/chain/secrets/mnemonic":/mnemonic:ro \
  -e PIP_ROOT_USER_ACTION=ignore -e PIP_DISABLE_PIP_VERSION_CHECK=1 python:3.12-slim \
  sh -c 'pip install -q --no-cache-dir eth-account==0.13.7 >&2 && python -' <<'PY' > /tmp/key1002.txt
from eth_account import Account
Account.enable_unaudited_hdwallet_features()
a = Account.from_mnemonic(open("/mnemonic").read().strip(), account_path="m/44'/60'/0'/0/1002")
print(a.key.hex())
PY
```

### 2. Deploy

```sh
qvmctl deploy -rpc http://localhost:8545 -privkey /tmp/key1002.txt \
  -language c -registry img.qan.dev \
  showcase/qvm-smartcontract/samples/c/stdout-smartcontract/main.c
```

Subcommand flags go after the subcommand. `qvmctl` precompiles and compiles the
source in the local images, runs a local pretest, then sends the deploy
transaction. A successful run logs a `contract deployed` line carrying the contract address
(followed by a dump of the contract PEM; pipe through `grep deployed` to see
only the line) and takes about 20 s (a few 6 s slots). Note the address:

```sh
ADDR=0x...   # address from the "contract deployed" line
```

### 3. Call the contract

`-r` lists the storage keys the contract reads; without it the contract sees no
stored values and every `register` reverts.

```sh
qvmctl tx -rpc http://localhost:8545 -privkey /tmp/key1002.txt \
  -r QVM_INIT_MAXUSER,TOTALUSERS,USER_CURRENT "$ADDR" register user1
```

The `contract called` log line shows the contract's stdout. Each call takes
about 20 s. Register a second user the same way (`register user2`).

Dry-run without sending a transaction:

```sh
qvmctl query -rpc http://localhost:8545 -privkey /tmp/key1002.txt \
  -r QVM_INIT_MAXUSER,TOTALUSERS,USER_CURRENT "$ADDR" register user3
```

### 4. Check the storage

Contract storage is read with `eth_getStorageAt`; the slot is the key name
left-padded with zero bytes to 32 bytes.

```sh
for k in TOTALUSERS USER_CURRENT; do
  slot=$(python3 -c "print('0x' + '$k'.encode().rjust(32, b'\0').hex())")
  curl -s -X POST localhost:8545 -H 'Content-Type: application/json' \
    --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_getStorageAt\",\"params\":[\"$ADDR\",\"$slot\",\"latest\"]}" \
  | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print('$k =', bytes.fromhex(r[2:]).lstrip(b'\0').decode())"
done
```

Expected after `register user1` then `register user2`:

| Step | Contract stdout (previous user) | `TOTALUSERS` | `USER_CURRENT` |
|------|---------------------------------|--------------|----------------|
| `register user1` | `unknown` | `1` | `user1` |
| `register user2` | `user1` | `2` | `user2` |

Result on the reference machine: deploy and both registers pass with the `c`
toolchain on slot 1002, each step about 20 s.

## Showcase tests

Test programs that run against the live chain, from the images above. Run them
one at a time: they send transactions from shared wallet slots. Deploy the
chain first (the in-cluster apps are in the apps section). The RPC
port-forward must be up. Run from the repo root.

### xlink-bls: BLS set/get check

Checks the built-in XLINK contract's BLS Link flow: builds a BLS Link payload,
solves the proof of work, sends `set`, then reads the record back four ways
(`checkBlsPub`, `checkBlsPubHashSHA3`, `getByBlsPub`, `getByBlsPubHashSHA3`)
and runs the negative cases (unknown key not found, tampered payload reverts,
`qan_xlinkGet` rejects a 48-byte key). The sender is wallet slot 1001; the BLS
key comes from derivation index 2000.

```sh
./showcase/run-py.sh python xlink-bls/validate_bls_set_get.py
```

Add `--offline` to check the payload code without a chain. Passing run: one
`PASS` row per check, ending with

```
14/14 checks passed
```

The script exits 1 if any check differs from its expectation. Do not run it
while the `xlink-contract-eoa` app is deployed: both send from slot 1001.

### xlink-spam: link many signers

Generates a fresh mnemonic, then repeatedly starts a batch of xlink signer pods
(one per wallet slot, from slot 0 up) from the chain's own xlink image. It
waits for each pod to confirm its Link and BLS Link transactions, deletes the
batch, and continues until `TOTAL` signers were linked. Needs `kubectl` and the
`python3` that Ubuntu ships (standard library only, for the mnemonic).

```sh
TOTAL=20 BATCH=10 ./showcase/xlink-spam/spam.sh
```

Environment (all optional): `NAMESPACE` (`chaintest`), `BATCH` (`10`), `TOTAL`
(`1000`), `TIMEOUT` seconds per batch (`300`), `RPC` (`http://el-1:8545`),
`MNEMONIC_FILE` to reuse a mnemonic instead of generating one.

Passing run: per batch `batch ok=N bad=0`, and at the end

```
done: sent=20 failed=0 (mnemonic at /tmp/tmp.XXXX, secret xlink-spam-mnemonic in chaintest)
```

A slot that does not confirm in time is reported as `!! slot N timeout` with
its last log lines. Clean up when done: the Secret and the generated mnemonic
file are left behind.

```sh
kubectl -n chaintest delete secret xlink-spam-mnemonic
rm /tmp/tmp.XXXX          # the mnemonic path printed at the end
```

### QVM contract suites

Go tests, packaged in `qvm-showcase-go:local`, deploy and call QVM contracts
in 14 languages. They use the `qvmctl` from that image and the local toolchain
images of the languages you test (build phase). Narrow every run with
`QVMSC_LANGS` (for example `c,golang`).

`./showcase/run-go.sh` passes your `QVMSC_*` environment variables into the
container. Variables for the live tests:

| Variable | Meaning | Default |
|----------|---------|---------|
| `QVMSC_E2E=1` | enable the live tests | off |
| `QVMSC_RPC` | JSON-RPC URL | `http://localhost:8545` |
| `QVMSC_SLOTS` | wallet slots, e.g. `7,1002-1004` | `1-7` (use `1002-1004`) |
| `QVMSC_LANGS` | language subset | all |
| `QVMSC_CONTRACTS` | contract subset (`counter`, `storage`, `token`, `voting`) | all |
| `QVMSC_REGISTRY` | toolchain image registry | `img.qan.dev` |
| `QVMSC_LOGLEVEL` | `qvmctl deploy` log level | `debug` |

Wallet slots 1002-1004 are the free ones (see the slot table in the contract
showcase). Each language takes one wallet, so one test runs at a time.

**Register sample, per language.** Deploys the `stdout` sample, calls
`register user1` and `register user2`, and checks the contract's stdout and its
`TOTALUSERS` and `USER_CURRENT` storage after each call:

```sh
QVMSC_E2E=1 QVMSC_SLOTS=1002-1004 QVMSC_LANGS=c \
  ./showcase/run-go.sh -test.run '^TestQVMSmartContract$' -test.timeout 60m -test.v
```

On the reference machine, `c` passes in 60 to 85 s (deploy about 20 to 26 s,
each register about 20 to 40 s).

**Sample contracts with a scenario.** Four contracts (`counter`, `storage`,
`token`, `voting`), each written in all 14 languages. The test deploys each
one and plays a scenario with an owner and a second wallet, checking the
on-chain storage after every call, including calls that must revert. It needs
two wallets per contract, so give it three slots:

```sh
QVMSC_E2E=1 QVMSC_SLOTS=1002-1004 QVMSC_LANGS=c QVMSC_CONTRACTS=counter \
  ./showcase/run-go.sh -test.run '^TestQVMContracts$' -test.timeout 40m -test.v
```

`c/counter` passes in about 75 to 105 s. The full set (4 contracts x 14
languages) is 56 deploys with many calls at about 12 to 20 s per transaction:
hours, so narrow it.

**Bare metal (no chain).** Compiles each contract with the toolchain images,
then runs the binary on the host with the environment the chain would give it,
against an in-memory store: the scenario first, then edge cases (validation,
injection, limits). Needs no chain and no port-forward:

```sh
QVMSC_BAREMETAL=1 QVMSC_LANGS=c QVMSC_CONTRACTS=counter \
  ./showcase/run-go.sh -test.run TestBareMetal -test.v
```

The compiler image tag is the newest local `-nonroot` tag of
`img.qan.dev/compiler/<lang>`. `c/counter` passes in about 2 s.

Stop the port-forward when done: `kill %1`.

### Alternative: run the tests on the host

Instead of the containers, run the tests directly on the test machine. This
needs the tools the containers carry: Python with `eth-account`, Go and a
`qvmctl` binary. Docker is still needed (the toolchain images run in it), and
the RPC port-forward must be up for the live tests. Run from the repo root.

**Install the tools**

```sh
sudo apt install -y python3-venv python3-pip
python3 -m venv /tmp/qvm-venv && /tmp/qvm-venv/bin/pip install eth-account==0.13.7
```

Go 1.26 or newer (`showcase/qvm-smartcontract/go.mod` requires it; the Ubuntu
24.04 package is older): install it from <https://go.dev/dl/> and check
`go version`.

`qvmctl` and `xlink-cli-bls` come out of the images built in the build phase:

```sh
mkdir -p /tmp/qvm-bin
id=$(docker create img.qan.dev/qvm/qvmctl:latest)
docker cp "$id":/app/qvmctl /tmp/qvm-bin/qvmctl && docker rm "$id"
id=$(docker create img.qan.dev/qvmtest/xlink:latest)
docker cp "$id":/usr/local/bin/xlink-cli-bls /tmp/qvm-bin/xlink-cli-bls && docker rm "$id"
```

**xlink-bls**

```sh
MNEMONIC_FILE=$PWD/chain/secrets/mnemonic RPC_URL=http://127.0.0.1:8545 \
XLINK_CLI_BLS=/tmp/qvm-bin/xlink-cli-bls \
  /tmp/qvm-venv/bin/python showcase/xlink-bls/validate_bls_set_get.py
```

**QVM contract suites.** Same tests and `QVMSC_*` variables as above, run with
`go test` from `showcase/qvm-smartcontract`, with `QVMCTL_BIN` pointing at the
extracted binary and the mnemonic given explicitly:

```sh
cd showcase/qvm-smartcontract
export QVMCTL_BIN=/tmp/qvm-bin/qvmctl QVMSC_MNEMONIC_FILE=$PWD/../../chain/secrets/mnemonic

# register sample (live)
QVMSC_E2E=1 QVMSC_SLOTS=1002-1004 QVMSC_LANGS=c \
  go test -count=1 -run '^TestQVMSmartContract$' -timeout 60m -v .

# sample contracts with a scenario (live)
QVMSC_E2E=1 QVMSC_SLOTS=1002-1004 QVMSC_LANGS=c QVMSC_CONTRACTS=counter \
  go test -count=1 -run '^TestQVMContracts$' -timeout 40m -v .

# bare metal (no chain)
QVMSC_BAREMETAL=1 QVMSC_LANGS=c QVMSC_CONTRACTS=counter \
  go test -count=1 -run TestBareMetal -v .
```

On the reference machine the `c` register sample passes in about 45 s and the
bare-metal `c/counter` in about 2 s this way.

Clean up the temporary files when done: `rm -r /tmp/qvm-bin /tmp/qvm-venv`.

## Appendix: component parameters

Namespace `chaintest`; `N` is the participant index 1..7; `$DATA` is the host
data directory `$HOME/data/pos`. The chain, genesis and key Jobs, Valkey, Dora
and the xlink signers are pinned to the single node; images use
`imagePullPolicy: IfNotPresent`.

### Host paths

| Host path | Mounted by | Container path | Mode |
|-----------|------------|----------------|------|
| `$DATA/el/N` | `el-N` | `/data/private` | rw |
| `$DATA/cl/N` | `cl-N` | `/data/lighthouse/beacon-data` | rw |
| `$DATA/vc/N` | `vc-N` | `/data/vc` | rw |
| `$DATA/shared/genesis` | `el-N`, `cl-N`, `vc-N`, `dora`, `vc-import-N` | `/shared/genesis` (`/host/shared/genesis` in `vc-import-N`) | `dora` and `vc-import-N`: ro; others rw |
| `$DATA` (whole) | `genesis-1`, `vc-keys-N`, `vc-import-N` | `/host` | `genesis-1`, `vc-keys-N`: ro in the generating step, rw in the install step; `vc-import-N`: rw |
| `$DATA/dora` | `dora` | `/data/dora` | rw |
| `/var/run/docker.sock` | `el-N` | `/var/run/docker.sock` | rw |
| `/run/containerd` | `qvmm` | `/run/containerd` | rw |
| `/var/lib/containerd` | `qvmm` | `/var/lib/containerd` | rw |
| `/tmp` | `qvmm` | `/tmp` | rw |
| `/etc/resolv.conf` | `qvmm` | `/etc/qvm-resolv.conf` | rw |

`$DATA/shared/READY` holds the genesis timestamp and marks genesis as
complete. The data directories, genesis, EL, CL, VC and Dora data belong to
`QVM_UID:QVM_GID`. One file is still root-owned (the `vc/N/.validators-imported` marker), so wiping
may need `sudo` (`remove_cluster.sh --host-data --force` handles it).

### Secrets and ConfigMaps

| Object | Contents | Used by |
|--------|----------|---------|
| Secret `mnemonic` | BIP-39 mnemonic (key `mnemonic`) | `genesis-1`, `vc-keys-N`, `xlink-*`, `send-fund`, `xlink-contract-eoa` |
| Secret `jwt` | Engine API JWT secret (`jwtsecret`) | `el-N`, `cl-N` at `/shared/jwt` (ro) |
| Secret `keystore-pass` | Validator keystore password (key `password`) | `vc-keys-N` at `/secret-keystore` (ro) |
| Secret `nodekeys` | EL node keys `node-N` | `el-N` at `/data/private/nodekey` (ro) |
| Secret `valkey` | `redis-password` | `valkey`, `qvmm` |
| Secret `regcred` | Docker registry config (dummy here) | `qvmm` at `/app/docker.json` (ro) |
| ConfigMap `chain-env` | Chain parameters (table below) | `el-N`, `genesis-1` |
| ConfigMap `el-peers` | `ENODE_1..7` | `el-N` |
| ConfigMap `dora-config` | Dora `config.yaml` | `dora` at `/config` |

### `chain-env`

| Key | Value |
|-----|-------|
| `CHAIN_ID` | `1121` |
| `SLOT_DURATION_SECONDS` | `6` |
| `NUM_PARTICIPANTS` / `VALIDATORS_PER_NODE` | `7` / `16` |
| `GAS_LIMIT` | `60000000` |
| `GENESIS_TIMESTAMP` / `GENESIS_DELAY` | seed time + offset / `0` |
| `SUGGESTED_FEE_RECIPIENT` | `0xeFcCD032b1e7FD0379337034abb59d98C84beb8d` |
| `HOST_DATA_DIR` | `$HOME/data/pos` |
| `GETH_SYNCMODE` / `GETH_GCMODE` | `full` / `archive` |
| `GETH_HTTP_API` / `GETH_WS_API` | `eth,net,web3,qan,engine,debug,txpool` |
| `GETH_MINER_RECOMMIT` | `2s` |
| `GETH_BOOTNODES` | `,` (peers come from `el-peers` instead) |
| `GETH_GENESIS_VALIDATORS_PUBKEY` | `/shared/genesis/validators-bls-pubkeys.txt` |
| `QAN_GENESIS_CONFIG` | `/shared/genesis/genesis.json` |
| `QAN_DATADIR` | `/data/private/db` |
| `QAN_JWT_SECRET_PATH` | `/shared/jwt/jwtsecret` |
| `QAN_SIGNER_KEYFILE_NODE` | `/data/private/nodekey` |
| `QAN_RPC_LISTEN_ADDR` / `QAN_RPC_LISTEN_HOSTNAME` | `0.0.0.0:8545` / `*` |
| `QAN_WS_RPC_ENABLE` | `true` |
| `QAN_ALLOW_INSECURE_UNLOCK` | `true` |
| `QAN_NAT_EXTIP` | `true` |
| `QAN_LOGLEVEL` | `debug` |
| `QAN_QVM_MGR_ENDPOINT` | `qvmm:50006` |

### EL: `el-N` (`img.qan.dev/research/geth-integration:latest`)

Configured only through environment variables (no CLI args).

Runs as `QVM_UID:QVM_GID` (`fsGroup` `QVM_GID`) with the host docker group
(`DOCKER_GID`) as a supplemental group, for `/var/run/docker.sock`. CL, VC and
Dora run as `QVM_UID:QVM_GID` too.

| Variable | Source / value |
|----------|----------------|
| `GETH_*`, `QAN_*` | the `chain-env` keys above; `QAN_GENESIS_CHAINID` = `CHAIN_ID`, `QAN_GENESIS_SLOT_DURATION_SECONDS` = `SLOT_DURATION_SECONDS`, `QAN_GENESIS_TIMESTAMP` = `GENESIS_TIMESTAMP` |
| `QAN_STATIC_PEER_NODE_1..7` | `el-peers` `ENODE_1..7` |

Ports: `8545` HTTP RPC, `8546` / `8549` WS, `8551` Engine API, `30303` and
`30304` p2p (TCP and UDP), `42069`, `8080`, `9090`, `6060`, `4222`, `6222`,
`40001`.

### CL: `cl-N` (`docker.io/sigp/lighthouse:v8.2.3`)

Runs `lighthouse beacon_node` with:

| Flag | Value |
|------|-------|
| `--enr-address` | the pod IP |
| `--boot-nodes` | ENR of `cl-1`, fetched by the init container (not on `cl-1`) |
| `--datadir` | `/data/lighthouse/beacon-data` |
| `--testnet-dir` | `/shared/genesis` |
| `--listen-address` / `--port` | `0.0.0.0` / `9000` |
| `--quic-port` / `--enr-quic-port` | `9001` |
| `--enr-tcp-port` / `--enr-udp-port` | `9000` |
| `--http`, `--http-address`, `--http-port` | `0.0.0.0`, `4000` |
| `--execution-endpoints` | `http://el-N:8551` |
| `--jwt-secrets` | `/shared/jwt/jwtsecret` |
| `--suggested-fee-recipient` | the fee recipient address |
| `--target-peers` | `6` |
| `--prepare-payload-lookahead` | `5000` |
| `--archive`, `--disable-packet-filter`, `--disable-enr-auto-update`, `--enable-private-discovery`, `--allow-insecure-genesis-sync` | enabled |

Environment: `RUST_BACKTRACE=full`; `CL_BOOTSTRAP=cl-1:4000` on `cl-2..7` (read
by the init container `fetch-enr`, `curlimages/curl:8.11.1`, which waits up to
30 s for `cl-1` and writes its ENR to a shared `emptyDir` at `/enr`).

### VC: `vc-N` (`docker.io/sigp/lighthouse:v8.2.3`)

`lighthouse vc` with `--testnet-dir=/shared/genesis`,
`--validators-dir=/data/vc/keys`, `--secrets-dir=/data/vc/secrets`,
`--init-slashing-protection`, `--beacon-nodes=http://cl-N:4000`,
`--suggested-fee-recipient=<fee recipient>`, `--http`, `--http-address=0.0.0.0`,
`--http-port=5062`, `--unencrypted-http-transport`. Environment:
`RUST_BACKTRACE=full`.

### Jobs

| Job | Image | Parameters |
|-----|-------|------------|
| `genesis-1` | `ethereum-genesis-generator:6.2.3`, `qvmtest/xlink:latest`, `alpine:3.21` | Init containers `xlink-keys`, `xlink-payloads`, `genesis`, `install`; reads `chain-env`; fork versions and the preset are fixed in the Job; Secret `mnemonic` at `/secret`; writes `$DATA/shared/genesis` and `READY` |
| `vc-keys-N` | `lighthouse:v8.2.3`, `alpine:3.21` | Env `PARTICIPANT_INDEX=N`; Secrets `mnemonic` (`/secret`), `keystore-pass` (`/secret-keystore`); writes keystores to `$DATA/vc/N` |
| `vc-import-N` | `lighthouse:v8.2.3` | Env `PARTICIPANT_INDEX=N`; imports validators into the live `vc-N` |
| `validator-enrollment-check` | `python:3.12-slim` | Env `BEACON_URL=http://cl-1:4000`, `EL_RPC_URL=http://el-1:8545`, `EXPECTED_VALIDATORS=112`, `WAIT_SECONDS=900` |

### QVM manager: `qvmm` (`img.qan.dev/qvmtest/qvm:latest`, DaemonSet)

Command `/app/qvmm` with:

| Flag | Value |
|------|-------|
| `-loglevel` | `debug` |
| `-noVM` | `4` |
| `-p` | `50006` (service `qvmm:50006`) |
| `-registry` | `img.qan.dev` |
| `-m` | `1073741824` |
| `-credFile` | `/app/docker.json` |
| `-containerdSocket` | `/run/containerd/containerd.sock` |
| `-prePull` | `golang,c,cxx,javascript,typescript,python` |
| `-redisAddr` / `-redisDB` | `valkey:6379` / `0` |
| `-redisCacheTTL` | `2h` |

Environment: `QAN_QVMM_REDIS_PASSWORD` (Secret `valkey`),
`QVM_RESOLV_CONF=/etc/qvm-resolv.conf`.

### Valkey: `valkey` (`valkey/valkey:8-alpine`)

`valkey-server --port 6379 --bind 0.0.0.0 --requirepass $VALKEY_PASSWORD --save
--appendonly no --maxmemory 512mb --maxmemory-policy allkeys-lru`.
`VALKEY_PASSWORD` comes from Secret `valkey`. No host path: data is not
persisted across pod restarts.

### Xlink signers: `xlink-*` (`img.qan.dev/qvmtest/xlink:latest`)

| Variable | Value |
|----------|-------|
| `QAN_MNEMO` | `/run/secrets/fmnemonic` (Secret `mnemonic`) |
| `QAN_INDEX` | `1..7` for validators, `1000..1004` for test accounts |
| `QAN_CHAIN_ID` | `1121` |
| `QAN_RPC` | `http://el-1:8545` |
| `DEBUG` | `1` |

### Test workloads (`docker.io/library/python:3.12-slim`)

| Deployment | Environment |
|------------|-------------|
| `send-fund` | `RPC_URL=http://el-1:8545`, `MNEMONIC_FILE=/run/secrets/fmnemonic`, `SENDER_SLOTS=0-6`, `RECIPIENT_SLOTS=1000-1004` |
| `xlink-contract-eoa` | `RPC_URL=http://el-1:8545`, `MNEMONIC_FILE=/run/secrets/fmnemonic` |

### Dora: `dora` (`ethpandaops/dora:v1.24.4-amd64`)

Arg `-config /config/config.yaml`. The config points at beacon endpoints
`cl-1..7:4000` (all archive), the chain config
`/shared/genesis/config.yaml` and serves on `0.0.0.0:8080`. Mounts: `dora-config`
at `/config`, `$DATA/shared/genesis` (ro), `$DATA/dora` at `/data/dora`.
