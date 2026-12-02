# k3d

k3d runs k3s in Docker. The chart's `k3d` profile is the same as [`k3s`](../k3s/); this page covers the parts specific to running it on a laptop.

## Cluster

[`../k3d-config.yaml`](../k3d-config.yaml) creates a cluster with mount points for the provider files.

Drop the `volumes` block unless you have a reason to keep it, and let the chart install the binary. If you do keep it, build the binary first and point the mount at it, because Docker silently creates an empty directory for a bind-mount source that does not exist, and the provider then fails with nothing useful in the logs:

```bash
task build-all   # writes bin/harbor-credential-provider-linux-amd64 and -linux-arm64
```

Mount the artifact that matches the k3d node's architecture, which is your machine's: `linux-arm64` on an Apple Silicon or other arm64 laptop, `linux-amd64` on an x86_64 one. A node given the wrong one cannot execute it, and the pull fails with `exec format error`.

```bash
k3d cluster create --config examples/kubernetes/k3d-config.yaml
k3d kubeconfig merge credential-provider-test --kubeconfig-switch-context
```

The cluster needs nothing else at creation time for the audience. What lets kubelet ask for a Harbor token is the node audience RBAC, which the chart creates.

## Install

```bash
helm upgrade --install harbor-credential-provider \
  oci://8gears.container-registry.com/8gcr/harbor-credential-provider \
  --namespace kube-system \
  --set profile=k3d \
  --set registry.host=harbor.example.com \
  --set registry.audience=harbor.example.com

kubectl rollout status daemonset/harbor-credential-provider -n kube-system
```

## Test

```bash
kubectl apply -f examples/kubernetes/rbac-audience.yaml
kubectl apply -f examples/kubernetes/pod-example.yaml
kubectl get pod httpd -w
```

## Harbor Has To Reach the Issuer

A k3d cluster on your machine is not reachable from a hosted Harbor, so online validation will not work. Configure the Trusted Issuer with inline JWKS instead:

```bash
kubectl get --raw "$(kubectl get --raw /.well-known/openid-configuration | jq -r .jwks_uri)"
```

Paste that into the Trusted Issuer. The [Talos example](../../talos/) walks through the same offline setup in more detail.

A Harbor on the same machine or in the cluster can validate online with the cluster CA as `ca_bundle`; see [Harbor Setup](../README.md#harbor-setup). k3s turns anonymous auth off, and validate answers `failed to fetch OpenID discovery document` until it is back on; the [k3s page](../k3s/README.md#online-validation) explains why.

The node is a container, so write the k3s drop-in inside the server container and restart the container:

```bash
docker exec k3d-credential-provider-test-server-0 sh -c \
  'mkdir -p /etc/rancher/k3s/config.yaml.d && printf "kube-apiserver-arg:\n  - anonymous-auth=true\n" > /etc/rancher/k3s/config.yaml.d/50-anonymous-auth.yaml'
docker restart k3d-credential-provider-test-server-0
```

A fresh k3d node has no other file in `config.yaml.d` that sets `kube-apiserver-arg`. If you added one, write the key as `kube-apiserver-arg+`, as the [k3s page](../k3s/README.md#online-validation) explains, so neither file drops the other's flags.

## Cleanup

The cluster is disposable, so deleting it is the removal. The nodes were containers, so nothing is left behind:

```bash
k3d cluster delete credential-provider-test
```

Keeping the cluster: the k3s steps apply unchanged, and [Uninstalling](../../../deploy/helm/harbor-credential-provider/README.md#uninstalling) has the paths and the order.
