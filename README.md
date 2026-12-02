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
