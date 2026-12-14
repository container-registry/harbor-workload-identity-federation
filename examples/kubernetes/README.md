# Kubernetes

Install `harbor-credential-provider` on your nodes so pods pull Harbor images with service account tokens instead of `imagePullSecrets`.

Pick your distribution. The pages differ because distributions disagree about where a kubelet's arguments come from, and that is the part that decides whether any of this works.

## Distributions

| Distribution | How it goes | Page |
|--------------|-------------|------|
| kubeadm and other systemd nodes | One `helm install` | [`kubeadm/`](kubeadm/) |
| Amazon EKS | One `helm install`; the AMI already sets the kubelet flags | [`eks/`](eks/) |
| k3s | One `helm install` | [`k3s/`](k3s/) |
| k3d | One `helm install` | [`k3d/`](k3d/) |
| kind | One `helm install`, sometimes plus an `ExecStart` override | [`kind/`](kind/) |
| GKE Standard | One `helm install`, but nodes lose it on replacement | [`gke/`](gke/) |
| RKE2 | One `helm install` | [`rke2/`](rke2/) |
| MicroK8s | One `helm install`; a snap refresh undoes it | [`microk8s/`](microk8s/) |
| AKS | One `helm install` | [`aks/`](aks/) |
| Exoscale SKS | One `helm install` | [`sks/`](sks/) |
| Talos Linux | System extension, not the chart | [`../talos/`](../talos/) |
| OpenShift | Not supported; the page explains what it would take | [`openshift/`](openshift/) |
| GKE Autopilot | Not possible. No privileged host access, no kubelet control | — |

Deploying with Flux? [`../flux/`](../flux/) builds on this: Flux pulls its `OCIRepository` and scans its `ImageRepository` with a ServiceAccount token too.

## The Three Things That Have To Line Up

Most failures are one of these, and they are easier to check than to debug.

**1. kubelet has the flags.** Installing the binary and the config is not enough. kubelet has to be running with `--image-credential-provider-bin-dir` and `--image-credential-provider-config`. If it is not, pulls fail with `no basic auth credentials` and the provider is never called at all.

```bash
./scripts/verify-node-install.sh
```

**2. The node may ask for the audience.** A node gets a token for your Harbor audience only if the node audience RBAC grants `request-serviceaccounts-token-audience` on it to `system:nodes`. The chart creates that RBAC; [`rbac-audience.yaml`](rbac-audience.yaml) is the standalone version. Nothing has to be added to the API server for it.

Leave your registry out of the API server's `--api-audiences`. If you set this up from an earlier version of these pages, it is in there; take it out. Kubelet and Flux pulls both work without it (checked on k3s 1.34 and 1.35), and with it two things go wrong:

- The flag lists the audiences the API server accepts on tokens presented to it. With the registry listed, a token Harbor is given also works as a cluster credential. Without it, the API server answers such a token with `401`.
- Default ServiceAccount tokens then carry the registry audience as well, Flux's own included. Flux 2.10 refuses to request a token for an audience its own token holds, so keyless Flux pulls fail with `audience '<registry>' is not allowed as it is intended for the local kubernetes cluster`. See [`../flux/`](../flux/).

**3. Harbor expects the same audience string.** The audience is just an agreed identifier. It does not have to be a domain. What matters is that the same value appears in the kubelet config, the RBAC, and the Harbor Trusted Issuer. Using the registry hostname makes it obvious who the token is for, which is why the examples do that.

## Harbor Setup

The flow below is the one tested against Harbor 2.15.12. Run it once per cluster with an admin account. The examples set these variables:

```bash
H=harbor.example.com                  # your Harbor host, with :port if it is not 443
AUD=harbor.example.com                # the audience; same value as registry.audience in the chart
A=(-u 'admin:<password>' -H "Content-Type: application/json")
```

Upgrading from a Harbor older than 2.15.12 with an existing Trusted Issuer? Check its audience first: [Upgrading Harbor to 2.15.12](../../deploy/helm/harbor-credential-provider/README.md#upgrading-harbor-to-21512).

**1. Turn on the feature gate.** Federated robot accounts are off by default, and every call below returns 403 until you enable them. You do it once per Harbor. Harbor 2.16 and newer keep it with the other feature toggles:

```bash
curl -s "${A[@]}" -X PUT "https://$H/api/v2.0/features/enable_commercial_federated_robot_accounts" \
  -d '{"enabled":true}'
```

Harbor 2.15 keeps it in the system configuration, and 2.16 answers this call with `400 ... is a feature toggle`:

```bash
curl -s "${A[@]}" -X PUT "https://$H/api/v2.0/configurations" \
  -d '{"enable_commercial_federated_robot_accounts":true}'
```

That is enough for system-level robots like the one below. A project-level robot (`level: project`) also needs `enable_project_federated_robot_accounts`; without it Harbor answers `403 project-level federated robot accounts feature is not enabled`.

**2. Create the Trusted Issuer.** Find the cluster's service account issuer:

```bash
ISS=$(kubectl get --raw /.well-known/openid-configuration | jq -r .issuer)
echo "$ISS"
```

`audience` is a field on the Trusted Issuer, and Harbor refuses the issuer without it (`400 audience is required`). If Harbor cannot reach the issuer, as with a hosted Harbor and a cluster on a laptop or a private network, use offline validation and pass the cluster's public keys inline. Paste public keys only: Harbor refuses a key that carries private parts. Offline keys do not follow rotation: when the cluster's signing key changes, update `jwks_keys` on the issuer.

```bash
JWKS=$(kubectl get --raw "$(kubectl get --raw /.well-known/openid-configuration | jq -r .jwks_uri)")
TI=$(jq -n --argjson k "$JWKS" --arg iss "$ISS" --arg a "$AUD" --arg n my-cluster \
  '{name:$n,issuer:$iss,offline_validation:true,jwks_keys:$k,audience:$a}' \
  | curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d @- | jq -r '.id // empty')
```

If the issuer is publicly reachable, as on EKS, GKE and AKS, let Harbor validate online instead. Give it the issuer URL and no keys. `ISS` is the issuer URL from the command above, and it has to stay exactly that: Harbor fetches the discovery document under the issuer (`/.well-known/openid-configuration`) and refuses the issuer unless the document's `issuer` is the same string, so a trailing slash makes it a different issuer. Harbor reads the keys and the supported claims from the discovery document.

Check it first. `validate` runs every check of the create and saves nothing, so a firewall, an untrusted certificate or an issuer mismatch shows up here with Harbor's own message. It needs Harbor 2.15.16, 2.16.1 or newer:

```bash
TI_BODY=$(jq -n --arg iss "$ISS" --arg a "$AUD" --arg n my-cluster \
  '{name:$n,issuer:$iss,audience:$a}')
curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/validate" -d "$TI_BODY" \
  | jq '{issuer, supported_algorithms, claims_supported, errors}'
```

Create the issuer once `errors` is `null`. Harbor 2.15.15 and older, and 2.16.0, have no `validate` call and answer the create with `openid_config_url is required for online validation`. There, skip the check and add `openid_config_url:(($iss|sub("/$";""))+"/.well-known/openid-configuration")` to the body:

```bash
TI=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d "$TI_BODY" | jq -r '.id // empty')
```

**A private cluster Harbor can reach.** When Harbor runs in the same cluster, or on a network that reaches the API server, it can validate online and follow key rotation itself, with no copy of the keys to keep current. Four things have to hold:

- The issuer URL resolves and connects from harbor-core. The default issuer, `https://kubernetes.default.svc.cluster.local`, does when Harbor runs in the cluster it trusts. Otherwise set the API server's `--service-account-issuer` to a URL Harbor can reach and the API server certificate covers. Harbor also fetches the `jwks_uri` named in the discovery document, which is usually the API server's own address.
- Anonymous requests can read the discovery document and the keys. Kubernetes grants that to authenticated service accounts only, and Harbor does not authenticate. The built-in `system:service-account-issuer-discovery` role covers the two public discovery endpoints and nothing else. The binding needs the API server's anonymous auth, which some hardened profiles turn off with `--anonymous-auth=false`:

  ```bash
  kubectl create clusterrolebinding oidc-discovery-anonymous \
    --clusterrole=system:service-account-issuer-discovery --group=system:unauthenticated
  ```

  k3s turns anonymous auth off by default, and k3d inherits that. Validate then answers `failed to fetch OpenID discovery document` with the binding in place, and harbor-core logs `unexpected status 401`. The [k3s page](k3s/README.md#online-validation) shows how to turn it back on, and the [k3d page](k3d/README.md#harbor-has-to-reach-the-issuer) does the same inside the node container.

  On Kubernetes 1.32 and later, the API server can allow anonymous requests on chosen paths only, so the rest of the API stays closed. Write a structured authentication configuration and pass it with `--authentication-config`:

  ```yaml
  # /etc/kubernetes/auth-config.yaml
  apiVersion: apiserver.config.k8s.io/v1   # v1beta1 on 1.32 and 1.33
  kind: AuthenticationConfiguration
  anonymous:
    enabled: true
    conditions:
      - path: /.well-known/openid-configuration
      - path: /openid/v1/jwks
      # kubeadm only: its probes and token-based join run without credentials.
      - path: /livez
      - path: /readyz
      - path: /api/v1/namespaces/kube-public/configmaps/cluster-info
  ```

  ```text
  --authentication-config=/etc/kubernetes/auth-config.yaml
  ```

  Remove `--anonymous-auth` from the command line, whatever its value. The API server refuses to start with both and logs that the flag `cannot be set when anonymous field is configured in authentication configuration file`. Anonymous requests to any other path get `401`, and the binding above still decides what the two discovery paths return. If the API server already reads an authentication configuration file, add the `anonymous` block to it.

  Kubernetes 1.32 and 1.33 only accept `v1beta1` and exit with `no kind "AuthenticationConfiguration" is registered for version "apiserver.config.k8s.io/v1"` on `v1`; `v1` works from 1.34. Path conditions need the `AnonymousAuthConfigurableEndpoints` feature gate, which is beta and on by default in 1.32 and 1.33 and GA from 1.34. Leave the last three paths out unless the cluster runs on kubeadm. kubeadm probes `/livez` and `/readyz` without credentials, and `kubeadm join` with a token reads `cluster-info` the same way; without them the API server never turns ready and joins fail with `401 Unauthorized`. On kubeadm, put the file on every control-plane node and pass the flag and the mount through the `ClusterConfiguration`:

  ```yaml
  apiVersion: kubeadm.k8s.io/v1beta4
  kind: ClusterConfiguration
  apiServer:
    extraArgs:
      - name: authentication-config
        value: /etc/kubernetes/auth-config.yaml
    extraVolumes:
      - name: auth-config
        hostPath: /etc/kubernetes/auth-config.yaml
        mountPath: /etc/kubernetes/auth-config.yaml
        readOnly: true
        pathType: File
  ```

  That applies at `kubeadm init`. On a running cluster, edit `/etc/kubernetes/manifests/kube-apiserver.yaml` on each control-plane node: add the flag to the container's `command`, a `hostPath` volume for the file, and a matching `volumeMount`. Without the mount the API server cannot read the file and does not start. The [k3s page](k3s/README.md#only-the-discovery-endpoints) and the [k3d page](k3d/README.md#only-the-discovery-endpoints) show the k3s setup, which needs only the two discovery paths.

- Harbor's egress policy lets harbor-core reach those addresses. Trusted issuer fetches follow `HARBOR_TRUSTED_ISSUER_EGRESS_POLICY` and `HARBOR_TRUSTED_ISSUER_EGRESS_ALLOWLIST`, and fall back to the webhook egress settings when those are unset. The Harbor 2.16 chart sets the webhook policy to `block_restricted`, which allows private networks. With the 2.15 chart defaults, or under `public_only`, Harbor answers `the URL's host is not allowed by the trusted issuer egress policy` until the issuer and JWKS hosts are allowlisted, as host names or CIDRs separated by commas, through `core.extraEnv`:

  ```yaml
  core:
    extraEnv:
      - name: HARBOR_TRUSTED_ISSUER_EGRESS_ALLOWLIST
        value: kubernetes.default.svc.cluster.local,<jwks_uri host>
  ```

  `<jwks_uri host>` is a placeholder. Read the real host from the discovery document with `kubectl get --raw /.well-known/openid-configuration | jq -r .jwks_uri`.

- Harbor trusts the API server certificate. Give the cluster CA as the issuer's `ca_bundle`. Harbor then trusts that CA alone for this issuer's requests, in place of the system roots, so nothing has to be mounted into harbor-core. Without it, validate answers `failed to fetch OpenID discovery document`.

```bash
kubectl get configmap kube-root-ca.crt -n default -o jsonpath='{.data.ca\.crt}' > cluster-ca.pem
TI_BODY=$(jq -n --arg iss "$ISS" --arg a "$AUD" --arg n my-cluster --rawfile ca cluster-ca.pem \
  '{name:$n,issuer:$iss,audience:$a,ca_bundle:$ca}')
curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/validate" -d "$TI_BODY" \
  | jq '{issuer, supported_algorithms, errors}'
```

`ca_bundle` and `validate` need Harbor 2.15.16, 2.16.1 or newer. On 2.15.15 and older, and 2.16.0, use the offline keys above. Create the issuer once `errors` is `null`:

```bash
TI=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d "$TI_BODY" | jq -r '.id // empty')
```

**3. Create the federated robot account.** It points at the issuer with `trusted_issuer_id` and carries the permissions. This one can pull from the `wif` project:

```bash
RB=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/robots" \
  -d '{"name":"my-cluster","level":"system","duration":-1,"trusted_issuer_id":'$TI',"permissions":[{"kind":"project","namespace":"wif","access":[{"resource":"repository","action":"pull"}]}]}' | jq -r '.id // empty')
```

**4. Add the claim rule.** Claim rules attach through the issuer's `/claims` endpoint, with the `robot_id` they belong to:

```bash
curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/$TI/claims" \
  -d '{"rules":[{"claim_path":"sub","value":"system:serviceaccount:default:default","robot_id":'$RB'}]}'
```

Send the robot's real ID. Harbor stores a rule without `robot_id` as an issuer-wide rule that every token from the issuer has to match, with a `201` and no warning, so a failed robot create followed by this call locks out every other service account of the cluster. The snippets read IDs with `jq -r '.id // empty'`: a failed create leaves the variable empty, the claim body becomes invalid JSON, and Harbor rejects it with `422` instead of storing that rule. Stop and fix the failed create before going on.

The `iss` and `aud` claims are not rules. Both belong to the issuer, and Harbor rejects them as claim paths (`400 claim_path 'iss' is not accepted`). Rules cover the other claims in the token, such as `sub`, `repository`, or a nested path like `kubernetes.io.namespace`. On a Trusted Issuer using online validation, each claim path has to appear in the issuer's `claims_supported`.

Matching is exact. `sub` takes the full string, `system:serviceaccount:<namespace>:<service-account>`, and `*` is not a wildcard. One robot and one rule per service account you want to allow: a robot takes one rule per claim path, and a second `sub` rule on the same robot is refused with `409 robot <id> already has claim_path 'sub'`.

The UI path for these steps was not rechecked against 2.15, so this page uses the API. The screenshots in the root README may show older labels.

### Plain HTTP and non-standard ports

A Harbor served over TLS on 443 needs nothing here. If your Harbor speaks plain HTTP, or sits on another port without TLS, containerd needs to be told, or the pull fails even with a good token:

- kind: write `/etc/containerd/certs.d/<host:port>/hosts.toml` on every node container:

  ```toml
  server = "http://<host:port>"

  [host."http://<host:port>"]
    capabilities = ["pull", "resolve"]
  ```

- k3s and RKE2: write `/etc/rancher/k3s/registries.yaml` or `/etc/rancher/rke2/registries.yaml`, then restart the unit:

  ```yaml
  mirrors:
    "<host:port>":
      endpoint:
        - "http://<host:port>"
  ```

Use `http://` in the endpoint and keep `<host:port>` identical to the registry host in the image name and in `registry.host`. The `curl` calls above also need `http://` in place of `https://`.

The Harbor side is documented in full: [Federated Identity Provider for Workload Authentication](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/) covers the Trusted Issuer, the JWKS handling and the claim rules, and [Authenticating a Workload with Federated Identity](https://container-registry.com/docs/2.16/user-manual/images/authenticating-a-workload-with-federated-identity/) covers presenting the token.

## Shared Files

| File | Purpose |
|------|---------|
| [`k8s_credential_provider_config.yaml`](k8s_credential_provider_config.yaml) | A kubelet `CredentialProviderConfig`, for when you install by hand instead of with the chart |
| [`rbac-audience.yaml`](rbac-audience.yaml) | The node audience RBAC, standalone |
| [`pod-example.yaml`](pod-example.yaml) | A pod that pulls from Harbor with no `imagePullSecrets` |
| [`k3d-config.yaml`](k3d-config.yaml) | k3d cluster config with the provider mount points |
| [`k3s-config.yaml`](k3s-config.yaml) | The k3s config drop-in the installer writes |
| [`rke2/config.yaml`](rke2/config.yaml) | The RKE2 config drop-in the installer writes |
| [`kind-kubelet-systemd-dropin.conf`](kind-kubelet-systemd-dropin.conf) | The kind `ExecStart` override, for reference |

The first three use `harbor.example.com` as the registry host and the audience; replace it with yours. The other four are cluster and kubelet wiring only and contain no registry reference. `pod-example.yaml` also needs an image that exists in your Harbor, or the pod sits in `ImagePullBackOff` and looks like a credential provider failure.
