# k3s

k3s has a profile, so this is a one-liner. kubelet is embedded in the k3s process, and its arguments come from `/etc/rancher/k3s/config.yaml.d/`, which the installer writes for you.

## Install

```bash
helm upgrade --install harbor-credential-provider \
  oci://8gears.container-registry.com/8gcr/harbor-credential-provider \
  --namespace kube-system \
  --set profile=k3s \
  --set registry.host=harbor.example.com \
  --set registry.audience=harbor.example.com

kubectl rollout status daemonset/harbor-credential-provider -n kube-system
```

## What Gets Written

| Path on the node | Contents |
|------------------|----------|
| `/var/lib/rancher/credentialprovider/bin/harbor-credential-provider` | The binary |
| `/var/lib/rancher/credentialprovider/config.yaml` | The kubelet `CredentialProviderConfig` |
| `/etc/rancher/k3s/config.yaml.d/99-harbor-credential-provider.yaml` | The two `image-credential-provider-*` settings, as in [`../k3s-config.yaml`](../k3s-config.yaml) |

The installer then restarts the k3s service. It detects whether the node runs `k3s` or `k3s-agent`, so a mixed server and agent cluster needs no extra values.

## Harbor Side

Federated robot accounts are off until an admin enables the feature gate, and the Trusted Issuer needs its `audience` field. The commands are under [Harbor Setup](../README.md#harbor-setup), which uses the offline JWKS variant for k3s.

A Harbor on plain HTTP also needs `/etc/rancher/k3s/registries.yaml` on every node, or the pull fails. Restart the unit after writing it:

```yaml
mirrors:
  "<host:port>":
    endpoint:
      - "http://<host:port>"
```

A Harbor on TLS needs no such file.

### Online Validation

k3s starts kube-apiserver with `--anonymous-auth=false`. Harbor reads the issuer's discovery document and keys without credentials, so the API server answers `401` even with the `oidc-discovery-anonymous` binding from [Harbor Setup](../README.md#harbor-setup) in place, and validate answers `failed to fetch OpenID discovery document`. The offline JWKS variant needs none of this. For online validation, turn anonymous auth back on, on every server node, one node at a time:

```bash
sudo mkdir -p /etc/rancher/k3s/config.yaml.d
sudo tee /etc/rancher/k3s/config.yaml.d/50-anonymous-auth.yaml <<'EOF'
kube-apiserver-arg:
  - anonymous-auth=true
EOF
sudo systemctl restart k3s
```

A later file replaces a key set by an earlier one. If `config.yaml` or another drop-in also sets `kube-apiserver-arg`, write the key as `kube-apiserver-arg+` in each, so k3s adds to the list instead of replacing it.

Anonymous requests then reach RBAC and get whatever `system:unauthenticated` or `system:anonymous` is bound to: the discovery document and keys through that binding, and the health and version endpoints Kubernetes grants by default. A CIS benchmark check for `--anonymous-auth=false` fails after this change.

Rootless k3s (`k3s server --rootless`) runs with the same flag and gives the same `401`. The fix is the same drop-in, in the `.d` directory next to the config file the unit starts k3s with (`--config` or `K3S_CONFIG_FILE`), followed by `systemctl --user restart k3s-rootless`. [Rootless k3s](#rootless-k3s) shows that setup.

#### Only The Discovery Endpoints

k3s v1.32.5+k3s1, v1.33.1+k3s1 and later can allow anonymous requests on the two discovery paths only, with the rest of the API closed. When `kube-apiserver-arg` sets `authentication-config`, these releases leave out their own `--anonymous-auth=false` and log `Not setting kube-apiserver 'anonymous-auth' flag due to user-provided 'authentication-config' file.` Older releases still pass the flag, and kube-apiserver exits because that flag `cannot be set when anonymous field is configured in authentication configuration file`.

This replaces the `anonymous-auth=true` drop-in; with both present the API server exits with the same error. On every server node, one node at a time:

```bash
sudo mkdir -p /etc/rancher/k3s/config.yaml.d
sudo tee /etc/rancher/k3s/auth-config.yaml <<'EOF'
apiVersion: apiserver.config.k8s.io/v1   # v1beta1 on k3s 1.32 and 1.33
kind: AuthenticationConfiguration
anonymous:
  enabled: true
  conditions:
    - path: /.well-known/openid-configuration
    - path: /openid/v1/jwks
EOF
sudo rm -f /etc/rancher/k3s/config.yaml.d/50-anonymous-auth.yaml
sudo tee /etc/rancher/k3s/config.yaml.d/50-authentication-config.yaml <<'EOF'
kube-apiserver-arg:
  - authentication-config=/etc/rancher/k3s/auth-config.yaml
EOF
sudo systemctl restart k3s
```

k3s 1.32 and 1.33 only accept `apiserver.config.k8s.io/v1beta1`; `v1` needs 1.34. Anonymous requests to `/version`, `/healthz`, `/api` and every other path then get `401`, and k3s needs no other paths listed. The `oidc-discovery-anonymous` binding from [Harbor Setup](../README.md#harbor-setup) is still needed; without it the two paths answer `403`. The `+` suffix rule above applies to this drop-in too. On rootless k3s, put the drop-in in the `.d` directory next to the unit's config file, point `authentication-config` at a file under your home directory, and restart with `systemctl --user restart k3s-rootless`. The [Kubernetes page](../README.md#harbor-setup) covers the version requirements and kubeadm.

## Audience

The node has to be allowed to ask for a token with your Harbor audience. That permission is the node audience RBAC, which the chart creates by default, or apply it by hand from [`../rbac-audience.yaml`](../rbac-audience.yaml).

Nothing goes in `kube-apiserver-arg` for this. `--api-audiences` lists the audiences the API server accepts on tokens presented to it, and the same list becomes the audience of every token requested without one. It plays no part in kubelet's request for the registry audience. Putting the registry there makes Harbor tokens valid cluster credentials and stops keyless Flux pulls; see [The Three Things That Have To Line Up](../README.md#the-three-things-that-have-to-line-up).

## Check It Took

```bash
./scripts/verify-node-install.sh
```

Do not expect to see the flags in `ps` output. They come from `/etc/rancher/k3s/config.yaml.d/`, and k3s passes them to its embedded kubelet internally rather than on its own command line. Check the drop-in and the k3s log instead:

```bash
cat /etc/rancher/k3s/config.yaml.d/99-harbor-credential-provider.yaml
journalctl -u k3s -u k3s-agent | grep -i credential-provider
```

Server nodes run `k3s.service` and agent nodes run `k3s-agent.service`, so the log check names both units; naming only `k3s` returns nothing on an agent. The drop-in `cat` is the half that works the same everywhere.

## Rootless k3s

The installer does not support k3s started with `--rootless`, usually as the `k3s-rootless` user unit.

With the default `kubelet.restart=true` the installer pod crashloops. It calls `systemctl` on the host's system bus to reload and restart k3s, and rootless k3s cannot reach that bus, so the pod logs `Failed to connect to system scope bus via local transport: Operation not permitted` and exits. `kubelet.restart=false` stops the crashloop but does not get you a working node.

The installer's files also end up in the wrong place. Rootless k3s runs in its own namespaces, where `/etc` and `/var/lib` are in-memory copies of the host's. The installer writes its drop-in, binary and config into those copies. k3s does not read the drop-in from there, and a k3s restart throws the binary and config away.

Set the node up by hand instead, without the chart. Apply the node audience RBAC from [`../rbac-audience.yaml`](../rbac-audience.yaml), with your Harbor audience, the value of the Trusted Issuer's `audience` field, in place of `harbor.example.com`. Keep the binary and the [`CredentialProviderConfig`](../k8s_credential_provider_config.yaml) under your home directory, where they survive restarts:

```bash
mkdir -p ~/.config/harbor-credential-provider/bin
VERSION=v0.3.0   # a binary release, not a chart-v* one
curl -fLo ~/.config/harbor-credential-provider/bin/harbor-credential-provider \
  "https://github.com/container-registry/harbor-workload-identity-federation/releases/download/$VERSION/harbor-credential-provider-linux-amd64"
chmod +x ~/.config/harbor-credential-provider/bin/harbor-credential-provider
# Copy ../k8s_credential_provider_config.yaml to
# ~/.config/harbor-credential-provider/config.yaml. Set matchImages to your
# Harbor host and serviceAccountTokenAudience to the same audience as the RBAC.
```

Give k3s a config file you own, so it reads the `.d` directory next to it:

```bash
mkdir -p ~/.config/k3s/config.yaml.d
mkdir -p ~/.config/systemd/user/k3s-rootless.service.d
printf '[Service]\nEnvironment=K3S_CONFIG_FILE=%%h/.config/k3s/config.yaml\n' \
  > ~/.config/systemd/user/k3s-rootless.service.d/config.conf
cat > ~/.config/k3s/config.yaml.d/99-harbor-credential-provider.yaml <<EOF
image-credential-provider-bin-dir: "$HOME/.config/harbor-credential-provider/bin"
image-credential-provider-config: "$HOME/.config/harbor-credential-provider/config.yaml"
EOF
systemctl --user daemon-reload
systemctl --user restart k3s-rootless
```

If the unit already passes `--config`, skip the systemd override and put the drop-in in the `.d` directory next to that file. The anonymous-auth drop-in from [Online Validation](#online-validation) goes in the same directory, written without `sudo`.

The binary above is the x86-64 build; arm64 nodes take `harbor-credential-provider-linux-arm64`. To check that k3s picked the flags up:

```bash
journalctl --user -u k3s-rootless | grep -i credential-provider
```

To remove it, take the drop-in out and restart k3s before deleting the binary, for the reason given under [Uninstall](#uninstall):

```bash
rm -f ~/.config/k3s/config.yaml.d/99-harbor-credential-provider.yaml
systemctl --user restart k3s-rootless
rm -rf ~/.config/harbor-credential-provider
```

The node audience RBAC is cluster-wide: it lets every node ask for a token with that audience. Delete it only when no other node still pulls from Harbor with it, whether set up by hand or by the chart:

```bash
kubectl delete clusterrolebinding,clusterrole node-harbor-audience-token
```

Leave the `K3S_CONFIG_FILE` override in place while other drop-ins, such as the anonymous-auth one, still use that directory.

## Uninstall

```bash
helm uninstall harbor-credential-provider -n kube-system
```

The node half is a k3s config drop-in, not a systemd one.

Entry out, restart, then delete. Kubelet reads the config at startup, so it keeps exec'ing the provider until a restart; delete the binary first and pulls from Harbor fail against a missing file.

```bash
# 1. Remove the drop-in.
sudo rm -f /etc/rancher/k3s/config.yaml.d/99-harbor-credential-provider.yaml

# 2. Take the entry out of the providers list.
sudo "${EDITOR:-vi}" /var/lib/rancher/credentialprovider/config.yaml

# 3. Restart the unit this node runs, then delete.
sudo systemctl restart k3s        # k3s-agent on an agent node
sudo rm -f /var/lib/rancher/credentialprovider/bin/harbor-credential-provider
sudo rm -f /var/lib/harbor-credential-provider/install-marker
```

The provider directory outlives the binary. Once nothing else uses it, remove it too:

```bash
sudo rm -rf /var/lib/rancher/credentialprovider
```

Delete `config.yaml` outright where the provider is its only entry.

Reference: [Uninstalling](../../../deploy/helm/harbor-credential-provider/README.md#uninstalling). A node upgraded from the old `credential-provider-harbor` naming has legacy-named leftovers as well; [Nodes upgraded from the old name](../../../deploy/helm/harbor-credential-provider/README.md#nodes-upgraded-from-the-old-name) lists them.
