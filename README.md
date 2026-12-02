# QVM test setup private chain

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
sudo apt install -y curl ca-certificates git
```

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

All commands run from the generated chain bundle directory, against the
single-node k3s cluster set up above (namespace `chaintest`, host data under
`$HOME/data/pos`).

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

./scripts/01-seed.sh [/path/to/mnemonic.txt]
```

Prompts:

| Prompt | Default |
|--------|---------|
| Mnemonic file | the path argument; 12/15/18/21/24 BIP-39 words |
| JWT file | `secrets/jwt`; created with `openssl rand -hex 32` if absent |
| Keystore password | `secrets/keystore-pass`; empty input generates a random one |
| Registry credentials | The script requires `REGISTRY_PASSWORD`; use a dummy value (e.g. `dummy`). No registry is contacted: all images are the local prebuilt ones |
| Genesis time | now + 60 s (see [Genesis time offset](#genesis-time-offset)) |

Without a TTY, seed keeps existing objects, reads defaults from the
environment (`MNEMONIC_FILE`, `JWT_FILE`, `KEYSTORE_PASSWORD_FILE`,
`REGISTRY_PASSWORD`, `GENESIS_OFFSET_SECONDS`) and exits 1 if a required value
is missing.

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
./scripts/remove_cluster.sh --host-data
```

### 3. Start the chain

> **TODO:** the script details in this step (the `sed`-stripped copy of the
> apply script and the ordered list below) are provisional. Rewrite them once
> the actual scripts are checked into this repo.

Bring up the validator keys, 7 execution/consensus/validator nodes, Valkey, the
QVM manager, the Dora explorer, the xlink signers and the test workloads on
the local k3s cluster.

The apply script also deploys the Librescan explorer, which this setup does
not use and whose images are not built here. Strip those lines into a lean
copy and run that instead (run from the bundle directory, with a clean
environment):

```sh
sed -e '/librescan/d' -e "s|^cd .*|cd $PWD|" scripts/02-apply.sh > /tmp/02-apply-lean.sh
env -i PATH="$PATH" HOME="$HOME" KUBECONFIG="${KUBECONFIG:-}" bash /tmp/02-apply-lean.sh
```

If `$HOME/data/pos` still holds data from an earlier run, wipe it first
(`sudo find $HOME/data/pos -mindepth 1 -maxdepth 1 -exec rm -rf {} +`), then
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
5. Starts the QVM manager, Dora, the xlink signers `xlink-1..7` and
   `xlink-1000..1004`, and the `send-fund` and `xlink-contract-eoa`
   workloads.
6. Runs the `validator-enrollment-check` Job: every beacon validator must be
   enrolled in the XLINK contract, otherwise the script exits 1.

On a fast machine the whole run takes about 3 minutes. It ends with:

```
02-apply.sh: chain, explorers, xlink signers, and send-fund applied.
```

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
```
