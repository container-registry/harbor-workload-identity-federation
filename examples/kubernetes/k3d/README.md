# k3d

k3d runs k3s in Docker. The chart's `k3d` profile writes the same files as [`k3s`](../k3s/). The difference is the restart: a k3d node is a container running k3s as PID 1 with no init system, so nothing inside it can restart k3s, and k3s reads its `config.yaml.d` drop-in only when it starts. The `k3d` profile therefore writes the files and leaves the restart to you, from the machine running k3d. This page covers that and the other parts specific to running it on a laptop.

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
  --set kubelet.restart=false \
  --set registry.host=harbor.example.com \
  --set registry.audience=harbor.example.com

kubectl rollout status daemonset/harbor-credential-provider -n kube-system
```

`kubelet.restart=false` is already the `k3d` default. It is spelled out because chart 0.4.0 and earlier default it to `true` for `k3d` as well, and there the installer tries `systemctl` on a node that has none and crash-loops ([#32](https://github.com/container-registry/harbor-workload-identity-federation/issues/32)).

The rollout completes once every node has the files. The installer log names the step left:

```bash
kubectl logs -n kube-system -l app.kubernetes.io/name=harbor-credential-provider | grep 'restart disabled'
```

Restart the cluster so k3s starts against the new config, then wait for the nodes:

```bash
k3d cluster stop credential-provider-test && k3d cluster start credential-provider-test
kubectl wait --for=condition=Ready nodes --all --timeout=5m
```

`docker restart k3d-credential-provider-test-server-0` does the same for one node. Restarting again is only needed after an upgrade that changes the files, and the installer log says so each time.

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

A Harbor that reaches the API server, such as one in the cluster, can validate online with the cluster CA as `ca_bundle`; see [Harbor Setup](../README.md#harbor-setup) for the issuer, the anonymous discovery binding and egress. k3s turns anonymous auth off, and validate answers `failed to fetch OpenID discovery document` until it is back on; the [k3s page](../k3s/README.md#online-validation) explains why.

The node is a container, so write the k3s drop-in inside the server container and restart the container:

```bash
docker exec k3d-credential-provider-test-server-0 sh -c \
  'mkdir -p /etc/rancher/k3s/config.yaml.d && printf "kube-apiserver-arg:\n  - anonymous-auth=true\n" > /etc/rancher/k3s/config.yaml.d/50-anonymous-auth.yaml'
docker restart k3d-credential-provider-test-server-0
```

A fresh k3d node has no other file in `config.yaml.d` that sets `kube-apiserver-arg`. If you added one, write the key as `kube-apiserver-arg+`, as the [k3s page](../k3s/README.md#online-validation) explains, so neither file drops the other's flags.

The `docker restart` above can move the node to a new IP; under rootless podman, every `docker restart` does. Harbor stores the `jwks_uri` from the discovery document when it creates the issuer, and on k3d that URL carries the node's IP, for example `https://10.89.1.6:6443/openid/v1/jwks` on a podman network. Once the cached keys expire, an hour by default, Harbor has to fetch them again and cannot reach the old address. Harbor 2.15.16, 2.16.1 and newer do not use keys past their `max-age`, so pulls with that issuer stop working at that point. Older releases log `JWKS fetch failed, using DB cache` and keep accepting tokens with the keys they already have, until the cluster's signing key changes, as it does when the cluster is recreated.

The `jwks_uri` cannot be edited (`400 cannot modify jwks_uri after creation`). To recover, record the robots and claim rules, delete the robots and then the issuer, and create all of them again, as described in [Upgrading Harbor to 2.15.12](../../../deploy/helm/harbor-credential-provider/README.md#upgrading-harbor-to-21512), or switch to inline JWKS, which has no URL to go stale. The egress allowlist has the same problem. On Harbor 2.15, or under `public_only`, list the issuer host and the network the JWKS host sits on, not that host's `/32`. The discovery document names the JWKS host:

```bash
kubectl get --raw /.well-known/openid-configuration | jq -r .jwks_uri
```

Use the CIDR of your own node network in place of `10.89.1.0/24`, the podman network in the example above.

### Only The Discovery Endpoints

To allow anonymous requests on the two discovery paths only, as the [k3s page](../k3s/README.md#only-the-discovery-endpoints) describes, mount an authentication configuration into the server node and pass it when you create the cluster. This takes k3s release v1.32.5+k3s1, v1.33.1+k3s1 or later (image tag `v1.32.5-k3s1` and so on), and replaces the `anonymous-auth=true` drop-in above:

```bash
cat > auth-config.yaml <<'EOF'
apiVersion: apiserver.config.k8s.io/v1   # v1beta1 on k3s 1.32 and 1.33
kind: AuthenticationConfiguration
anonymous:
  enabled: true
  conditions:
    - path: /.well-known/openid-configuration
    - path: /openid/v1/jwks
EOF
k3d cluster create --config examples/kubernetes/k3d-config.yaml \
  --volume "$PWD/auth-config.yaml:/etc/rancher/k3s/auth-config.yaml@server:*" \
  --k3s-arg "--kube-apiserver-arg=authentication-config=/etc/rancher/k3s/auth-config.yaml@server:*"
```

The `oidc-discovery-anonymous` binding from [Harbor Setup](../README.md#harbor-setup) is still needed. The volume source has to be an absolute path. A cluster that already exists cannot take a new mount, so delete it first with `k3d cluster delete credential-provider-test`.

## Cleanup

The cluster is disposable, so deleting it is the removal. The nodes were containers, so nothing is left behind:

```bash
k3d cluster delete credential-provider-test
```

Keeping the cluster: the k3s steps apply unchanged, and [Uninstalling](../../../deploy/helm/harbor-credential-provider/README.md#uninstalling) has the paths and the order.
