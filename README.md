# dev-setup

## Prerequisites

Reference machine:

| Component | Version |
|-----------|---------|
| Ubuntu    | 24.04 LTS |
| Docker    | 29.x (Engine) |
| k3s       | v1.37.x |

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
