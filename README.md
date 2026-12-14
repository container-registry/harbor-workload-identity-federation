# Federated Robot Accounts Examples to Push/Pull container Images Without Secrets

Repository with examples demonstrating how to use Harbor/8gears Container Registry with Federated Robot Accounts, eliminating the need for static secrets in CI/CD pipelines and Kubernetes.

![Kubernetes credential provider: secretless image pull flow](images/kubernetes-credential-provider-secretless-image-pull-flow.svg)

## Overview

**Federated Robot Accounts** allow Harbor to authenticate clients using short-lived JWTs instead of static robot account secrets. By establishing a trust relationship with an external Identity Provider (like GitHub Actions, GitLab CI, or Kubernetes), Harbor can validate tokens and map them to internal robot accounts based on specific claims.

### Benefits

- **No static secrets**: Eliminate the operational burden of managing pull secrets
- **Enhanced security**: Use ephemeral, workload-specific credentials
- **Simplified rotation**: No secret rotation required since tokens are short-lived
- **Audit trail**: Better traceability of which workload accessed the registry

## Documentation

The Harbor side of this feature is documented at https://container-registry.com/docs/:

- [Federated Identity Provider for Workload Authentication](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/) — configuring the Trusted Issuer, JWKS validation and key rotation, claim rules
- [Authenticating a Workload with Federated Identity](https://container-registry.com/docs/2.16/user-manual/images/authenticating-a-workload-with-federated-identity/) — presenting a token as a registry credential

This repository holds the runnable parts: the kubelet credential provider, the installer, the Helm chart, the per-distribution guides, and the GitHub Actions and GitLab CI examples.

The repository used to be called `federated-idp-examples`. GitHub redirects the old URLs. Workflows, tokens and claim rules see the current name, `container-registry/harbor-workload-identity-federation`.

## Supported Identity Providers

- GitHub Actions
- GitLab CI
- CircleCI (see [`examples/circleci/`](examples/circleci/))
- Kubernetes 1.34+ (via Service Account tokens)
- FluxCD 2.10+ (`OCIRepository` and `ImageRepository` with Kubernetes ServiceAccount tokens, see [`examples/flux/`](examples/flux/))
- Forgejo Actions, including Codeberg (see [`examples/forgejo-actions/`](examples/forgejo-actions/))
- SPIFFE/SPIRE JWT-SVIDs through the SPIRE OIDC Discovery Provider (see [`examples/spire/`](examples/spire/))

---

## harbor-credential-provider

`harbor-credential-provider` is a Kubernetes kubelet credential provider plugin (KEP-4412) that uses Service Account tokens directly as Harbor registry passwords via Federated Robot Accounts.

The kubelet calls this binary via stdin/stdout protocol: it receives a `CredentialProviderRequest` containing a service account token and returns a `CredentialProviderResponse` with Basic Auth credentials (`jwt:<SA-token>`).

### Installation

The recommended install path is the Helm chart. It runs a privileged DaemonSet on every node, copies the credential provider binary onto the host, writes or merges the kubelet credential provider config, creates the node audience RBAC, configures kubelet where the selected profile supports it, and restarts kubelet by default.

Set these values first:

```bash
export REGISTRY_ADDRESS=8gears.container-registry.com
export PROJECT_NAME=8gcr
export INSTALLER_IMAGE="${REGISTRY_ADDRESS}/${PROJECT_NAME}/harbor-credential-provider-deployer"

# Harbor registry that workloads pull from.
export HARBOR_REGISTRY=harbor.example.com

# Audience Harbor expects in service account tokens. Use the exact value in the `audience` field of the Harbor Trusted Issuer.
export HARBOR_AUDIENCE=harbor.example.com
```

Install from a local checkout:

```bash
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"
```

Install a released OCI chart:

```bash
helm upgrade --install harbor-credential-provider \
  "oci://${REGISTRY_ADDRESS}/${PROJECT_NAME}/harbor-credential-provider" \
  --namespace kube-system \
  --create-namespace \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"
```

Pods go ready once their node is set up and kubelet has restarted, which it does by default (`kubelet.restart=true`). So the rollout tells you when the cluster is done:

```bash
kubectl rollout status daemonset/harbor-credential-provider -n kube-system
```

Select a platform profile when the default generic kubelet paths are not right for your cluster:

| Profile | Use case | Host config path |
|---------|----------|------------------|
| `generic` | kubeadm/systemd nodes | `/etc/kubernetes/credential-providers/config.yaml` |
| `eks` or `aws` | Amazon EKS AL2023 nodes | `/etc/eks/image-credential-provider/config.json` |
| `k3s` or `k3d` | k3s/k3d nodes | `/var/lib/rancher/credentialprovider/config.yaml` |
| `rke2` | RKE2 server and agent nodes | `/var/lib/rancher/credentialprovider/config.yaml` |
| `kind` | KIND node containers | `/var/lib/kubelet/credential-provider-config.yaml` |
| `gke` | GKE Standard best-effort | generic kubelet paths |
| `aks` | AKS nodes | generic kubelet paths, wired through `/etc/default/kubelet` |
| `microk8s` | MicroK8s nodes | `/var/snap/microk8s/common/credentialprovider/config.yaml` |
| `sks` | Exoscale SKS nodes | generic kubelet paths, wired through a drop-in that replaces the `ExecStart` from `sks.conf` |
| `custom` | Explicit paths via values | user-provided |

Examples:

```bash
# Generic kubeadm/systemd nodes.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=generic \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# EKS AL2023. Preserves the existing ECR credential provider entry.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=eks \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# k3s/k3d.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=k3s \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# kind.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=kind \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# kind fallback. Enable only if the live kubelet command line is missing the provider flags.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=kind \
  --set kubelet.forceExecStartOverride=true \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# GKE Standard best effort. GKE Autopilot is unsupported. On Container-Optimized
# OS nodes use profile=custom instead: /usr is noexec there, so the binary
# cannot go in the usual place. examples/kubernetes/gke/ covers both node images.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=gke \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# Custom host paths.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set profile=custom \
  --set credentialProvider.binDir=/opt/kubelet/credential-providers \
  --set credentialProvider.configPath=/etc/kubernetes/credential-providers/config.yaml \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}"

# Install files but do not restart kubelet.
helm upgrade --install harbor-credential-provider \
  deploy/helm/harbor-credential-provider/ \
  --namespace kube-system \
  --create-namespace \
  --set image.repository="${INSTALLER_IMAGE}" \
  --set registry.host="${HARBOR_REGISTRY}" \
  --set registry.audience="${HARBOR_AUDIENCE}" \
  --set kubelet.restart=false
```

GKE Autopilot is not supported because it does not allow the privileged host access required to install kubelet credential provider binaries.

#### Direct Binary

You can also install the binary manually on each node.

Download the binary from [GitHub Releases](https://github.com/container-registry/harbor-workload-identity-federation/releases) and place it on each node. Binaries are on the `vX.Y.Z` releases. The chart has its own `chart-vX.Y.Z` releases with no binaries, and GitHub can mark one of those as the latest release, so the URL has to name a version.

```bash
# Download the binary (choose your architecture)
VERSION=v0.3.0
ARCH=amd64   # or arm64
curl -fLo harbor-credential-provider \
  "https://github.com/container-registry/harbor-workload-identity-federation/releases/download/$VERSION/harbor-credential-provider-linux-$ARCH"

chmod +x harbor-credential-provider

# Place it in the credential provider directory
sudo mkdir -p /usr/local/bin/credential-providers
sudo mv harbor-credential-provider /usr/local/bin/credential-providers/
```

Create the credential provider config:

```yaml
# /etc/kubernetes/credential-providers/config.yaml
kind: CredentialProviderConfig
apiVersion: kubelet.config.k8s.io/v1
providers:
- name: harbor-credential-provider
  apiVersion: credentialprovider.kubelet.k8s.io/v1
  tokenAttributes:
    requireServiceAccount: true
    serviceAccountTokenAudience: "<your-registry-domain>"
    cacheType: Token
  matchImages:
  - "<your-registry-domain>"
  defaultCacheDuration: "1h"
  args:
  - "--username=jwt"
```

Configure kubelet flags:

```text
--image-credential-provider-bin-dir=/usr/local/bin/credential-providers
--image-credential-provider-config=/etc/kubernetes/credential-providers/config.yaml
```

The [chart README](deploy/helm/harbor-credential-provider/README.md) covers the values you are likely to change; [`values.yaml`](deploy/helm/harbor-credential-provider/values.yaml) is the full list. `values.schema.json` catches the usual mistakes when you run `helm install`, rather than leaving you to find them on a node: no `registry.host`, an unknown profile, `profile=custom` with no paths set, a relative host path, a bad cache duration, a marker file on tmpfs, a path with characters the kubelet argument files cannot hold, and a `securityContext` that takes away privileges the installer needs.

`helm uninstall` removes the DaemonSet, the ServiceAccount and the RBAC. It does not clean the nodes. The binary, the config, the kubelet drop-in and the marker file stay where the installer put them, and kubelet goes on calling the provider. [Uninstalling](deploy/helm/harbor-credential-provider/README.md#uninstalling) lists what to delete to put a node back.

### Building from Source

```bash
# Install task runner: https://taskfile.dev/installation/
# Build for current platform
task build

# Cross-compile for linux/amd64 and linux/arm64
task build-all

# Build Docker image
task docker-build

# Push Docker image to REGISTRY_ADDRESS/PROJECT_NAME
REGISTRY_ADDRESS=8gears.container-registry.com PROJECT_NAME=8gcr task docker-push

# Package and push the Helm chart to OCI
REGISTRY_ADDRESS=8gears.container-registry.com PROJECT_NAME=8gcr task helm-push

# Build the release binaries and checksums into dist/
task release-assets VERSION=v0.1.0

# Run tests
task test

# Run linter
task lint

# Run every check CI runs except the ones that need a cluster
task check
```

### Releases

Releases are cut by [release-please](https://github.com/googleapis/release-please) from conventional commits. The binaries and the deployer image share one version line (`vX.Y.Z`); the Helm chart has its own (`chart-vX.Y.Z`). [RELEASES.md](RELEASES.md) covers the process, the repository variables that decide where artifacts are published, and how to re-run a publish by hand.

Each train publishes only its own artifacts, so with the defaults:

```text
a vX.Y.Z release        binaries for linux/amd64 and linux/arm64 on the GitHub Release
                        8gears.container-registry.com/8gcr/harbor-credential-provider-deployer:vX.Y.Z
a chart-vX.Y.Z release  oci://8gears.container-registry.com/8gcr/harbor-credential-provider:X.Y.Z
```

---

## GitHub Actions Example

This example demonstrates how to authenticate to Harbor from a GitHub Actions workflow using OIDC tokens. For the Harbor-side configuration, see [Federated Identity Provider for Workload Authentication](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/).

### Prerequisites

1. **Harbor Setup**: Create a Trusted Issuer in Harbor (`POST /api/v2.0/trusted-issuers`):
   - Issuer: `https://token.actions.githubusercontent.com` (`issuer`), exactly as the token's `iss` claim has it, with no trailing slash
   - Audience: `<your-registry-domain>` (e.g., `macfly4200.8gears.ch`), required
   - JWKS URI: Harbor reads it from the discovery document at `https://token.actions.githubusercontent.com/.well-known/openid-configuration`. `POST /api/v2.0/trusted-issuers/validate` runs the same checks without saving anything. Harbor releases older than 2.15.16 and 2.16.1 answer `openid_config_url is required for online validation` and need that discovery URL as `openid_config_url`.

   The screenshot below predates Harbor 2.15, so its labels may differ from the current form.

   ![Harbor Trusted Issuer Setup](images/harbor-federated-idp-setup.png)

2. **Robot Account**: Turn on the federated robot account feature gate once (admin), then create a federated robot account tied to the Trusted Issuer, with a claim rule matching your GitHub repository. The `iss` and `aud` claims are not claim rules: the issuer and the `audience` field on the Trusted Issuer cover them, and Harbor rejects both as claim paths. The audience can be any string, but using your registry domain keeps tokens scoped to your registry. The full API flow is in [`examples/github-actions/`](examples/github-actions/).
   - `repository`: `<owner>/<repo>`

### Workflow Configuration

See a [successful run example](https://github.com/container-registry/harbor-workload-identity-federation/actions/runs/19678450809). It ran before the rename, under the old name `federated-idp-examples`.

```yaml
name: Create Image and Push Using Federated Robot Account

on:
  workflow_dispatch:

jobs:
  build-and-push:
    runs-on: ubuntu-latest
    permissions:
      id-token: write   # Required for OIDC JWT
      contents: read
    env:
      REGISTRY: <your-registry-domain>
      AUDIENCE: <your-registry-domain>
      IMAGE: <your-registry-domain>/<your-project>/<your-image>:${{ github.sha }}

    steps:
      - name: Checkout
        uses: actions/checkout@v4

      # A GitHub token expires 5 minutes after it is minted, so the token is
      # minted right before each login, after the build.
      - name: Build and Push Image
        run: |
          docker build -t "$IMAGE" .
          TOKEN=$(curl -sSfG --data-urlencode "audience=$AUDIENCE" \
            -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
            "$ACTIONS_ID_TOKEN_REQUEST_URL" | jq -er '.value')
          echo "::add-mask::$TOKEN"
          echo "$TOKEN" | docker login -u not-relevant --password-stdin "$REGISTRY"
          docker push "$IMAGE"

      - name: Pull Image from Registry
        run: |
          TOKEN=$(curl -sSfG --data-urlencode "audience=$AUDIENCE" \
            -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
            "$ACTIONS_ID_TOKEN_REQUEST_URL" | jq -er '.value')
          echo "::add-mask::$TOKEN"
          echo "$TOKEN" | docker login -u not-relevant --password-stdin "$REGISTRY"
          docker pull "$IMAGE"
```

See full example workflow: [`examples/github-actions/example_1.yml`](examples/github-actions/example_1.yml)

### Key Points

1. **Permissions**: The workflow must have `id-token: write` permission to request OIDC tokens.

2. **Audience**: The `audience` parameter in the token request must match the audience configured in your Harbor Trusted Issuer (typically your registry domain).

3. **Username**: The username for `docker login` is not used for authentication (can be any value like `not-relevant`). Authentication is based solely on the JWT token.

4. **Token lifetime**: A GitHub token expires 5 minutes after it is minted, and Harbor accepts it for at most one more minute. `docker push` and `docker pull` send the token stored by `docker login` to Harbor when they start, so mint the token and log in right before them, after any long build. A token minted in the first step and passed on through `GITHUB_ENV` is refused once those six minutes have passed.

5. **Token Claims**: GitHub Actions OIDC tokens include claims such as:
   - `iss`: Issuer (always `https://token.actions.githubusercontent.com`)
   - `aud`: Audience (your registry domain)
   - `sub`: Subject. Its shape differs between repositories and triggers; see [Example JWT Token](#example-jwt-token)
   - `repository`: Repository name
   - `repository_owner`: Repository owner
   - `actor`: User who triggered the workflow
   - `ref`: Git reference
   - `sha`: Commit SHA

### Debugging JWT Tokens

To inspect the JWT token contents during workflow execution:

```yaml
- name: Debug JWT Token
  run: |
    TOKEN=$(curl -sSfG --data-urlencode "audience=$AUDIENCE" \
      -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
      "$ACTIONS_ID_TOKEN_REQUEST_URL" | jq -er '.value')
    echo "::add-mask::$TOKEN"
    # JWT segments are unpadded base64url; base64 -d wants padded standard base64.
    jwt_part() {
      p=$(echo "$TOKEN" | cut -d'.' -f"$1" | tr '_-' '/+')
      case $(( ${#p} % 4 )) in 2) p="$p==" ;; 3) p="$p=" ;; esac
      echo "$p" | base64 -d | jq .
    }
    echo "=== JWT Header ==="
    jwt_part 1
    echo ""
    echo "=== JWT Payload ==="
    jwt_part 2
```

### Example JWT Token

Here's an example of what a GitHub Actions OIDC token looks like. It comes from the run linked above, which ran before the rename; the repository name in `sub`, `repository` and the workflow refs is updated to the current one, which is what GitHub puts in tokens now. IDs, timestamps and SHAs are from the original run. Claim rules match exactly, so take the values from a token your own workflow mints.

**JWT Header:**
```json
{
  "alg": "RS256",
  "kid": "38826b17-6a30-5f9b-b169-8beb8202f723",
  "typ": "JWT",
  "x5t": "ykNaY4qM_ta4k2TgZOCEYLkcYlA"
}
```

**JWT Payload:**
```json
{
  "actor": "Vad1mo",
  "actor_id": "1492007",
  "aud": "macfly4200.8gears.ch",
  "base_ref": "",
  "check_run_id": "56363837828",
  "event_name": "workflow_dispatch",
  "exp": 1764090768,
  "head_ref": "",
  "iat": 1764090468,
  "iss": "https://token.actions.githubusercontent.com",
  "job_workflow_ref": "container-registry/harbor-workload-identity-federation/.github/workflows/example_1.yml@refs/heads/main",
  "job_workflow_sha": "15a5ebfa3fb5ddf10c4b4250e14496bec7f03a56",
  "jti": "6cf8862b-b832-4372-9998-22026ecd21a1",
  "nbf": 1764090168,
  "ref": "refs/heads/main",
  "ref_protected": "false",
  "ref_type": "branch",
  "repository": "container-registry/harbor-workload-identity-federation",
  "repository_id": "1104004353",
  "repository_owner": "container-registry",
  "repository_owner_id": "46576199",
  "repository_visibility": "public",
  "run_attempt": "1",
  "run_id": "19677834613",
  "run_number": "4",
  "runner_environment": "github-hosted",
  "sha": "15a5ebfa3fb5ddf10c4b4250e14496bec7f03a56",
  "sub": "repo:container-registry/harbor-workload-identity-federation:ref:refs/heads/main",
  "workflow": "Create Image and Push Using Federated Robot Account",
  "workflow_ref": "container-registry/harbor-workload-identity-federation/.github/workflows/example_1.yml@refs/heads/main",
  "workflow_sha": "15a5ebfa3fb5ddf10c4b4250e14496bec7f03a56"
}
```

**Key claims in the token.** `iss` and `aud` are set on the Trusted Issuer, so only the others can be claim rules:

| Claim | Description | Example Value |
|-------|-------------|---------------|
| `iss` | Token issuer (set on the Trusted Issuer, not a rule) | `https://token.actions.githubusercontent.com` |
| `aud` | Target audience (the issuer's `audience` field, not a rule) | `macfly4200.8gears.ch` |
| `sub` | Subject identifier | `repo:container-registry/harbor-workload-identity-federation:ref:refs/heads/main` |
| `repository` | Full repository name | `container-registry/harbor-workload-identity-federation` |
| `repository_owner` | Organization or user | `container-registry` |
| `ref` | Git reference | `refs/heads/main` |
| `actor` | User who triggered the workflow | `Vad1mo` |

`sub` does not have the same shape on every repository. The token above has `repo:<owner>/<repo>:ref:refs/heads/main`. Tokens for some repositories carry the owner and repository IDs as well, as in `repo:<owner>@<owner_id>/<repo>@<repo_id>:ref:refs/heads/main`. The part after the repository also changes with the trigger, for example `:environment:<name>` or `:pull_request`, and organizations and repositories can customize the claim. A `sub` rule copied from the example above therefore may match nothing, and the login gets `401 Unauthorized`.

Match on `repository_id` or `repository` instead. `repository_id` is the safer one: it stays with the repository through a rename, and a repository that later takes over the old name gets a different ID. `repository` has the same `<owner>/<repo>` form on every repository and is easier to read. Neither one limits the branch, so add a second rule on `ref`, such as `refs/heads/main`, to keep that restriction; a robot matches only when all of its rules match. If you do need a `sub` rule, copy the value from a token your own workflow mints, as shown under [Debugging JWT Tokens](#debugging-jwt-tokens).

---

## GitLab CI Example

This example demonstrates how to authenticate to Harbor from a GitLab CI pipeline using OIDC tokens.

### Prerequisites

1. **Harbor Setup**: Create a Trusted Issuer in Harbor (`POST /api/v2.0/trusted-issuers`):
   - Issuer: `https://gitlab.com` (`issuer`), exactly as the token's `iss` claim has it, with no trailing slash
   - Audience: `<your-registry-domain>` (e.g., `macfly4200.8gears.ch`), required
   - JWKS URI: Harbor reads it from the discovery document at `https://gitlab.com/.well-known/openid-configuration`. `POST /api/v2.0/trusted-issuers/validate` runs the same checks without saving anything. Harbor releases older than 2.15.16 and 2.16.1 answer `openid_config_url is required for online validation` and need that discovery URL as `openid_config_url`.

2. **Robot Account**: Turn on the federated robot account feature gate once (admin), then create a federated robot account tied to the Trusted Issuer, with a claim rule matching your GitLab project. The `iss` and `aud` claims are not claim rules: the issuer and the `audience` field on the Trusted Issuer cover them, and Harbor rejects both as claim paths. The audience can be any string, but using your registry domain keeps tokens scoped to your registry. The full API flow is in [`examples/gitlab-ci/`](examples/gitlab-ci/).
   - `project_path`: `<namespace>/<project>`

### Pipeline Configuration

```yaml
stages:
  - build

build-and-push:
  stage: build
  image: docker:latest
  services:
    - docker:dind
  id_tokens:
    ID_TOKEN:
      aud: <your-registry-domain>  # audience claim matching your registry
  variables:
    DOCKER_HOST: tcp://docker:2375
    DOCKER_TLS_CERTDIR: ""
  script:
    # Login to registry using JWT token
    - echo "$ID_TOKEN" | docker login -u not-relevant --password-stdin <your-registry-domain>

    # Build and push image
    - docker build -t <your-registry-domain>/library/image:$CI_COMMIT_SHA .
    - docker push <your-registry-domain>/library/image:$CI_COMMIT_SHA
  rules:
    - when: manual
```

See full example pipeline: [`examples/gitlab-ci/.gitlab-ci.yml`](examples/gitlab-ci/.gitlab-ci.yml)

### Key Points

1. **id_tokens**: GitLab CI uses the `id_tokens` keyword to request OIDC tokens. The token is automatically available as `$ID_TOKEN`.

2. **Audience**: The `aud` field under `id_tokens` must match the audience configured in your Harbor Trusted Issuer.

3. **Username**: The username for `docker login` is not used for authentication (can be any value like `not-relevant`). Authentication is based solely on the JWT token.

4. **Token Claims**: GitLab CI OIDC tokens include claims such as:
   - `iss`: Issuer (always `https://gitlab.com` for gitlab.com)
   - `aud`: Audience (your registry domain)
   - `sub`: Subject (e.g., `project_path:8gears/container-registry/harbor-workload-identity-federation:ref_type:branch:ref:main`)
   - `project_path`: Full project path
   - `namespace_path`: Group/namespace path
   - `ref`: Git reference
   - `user_login`: User who triggered the pipeline

### Example JWT Token

Here's an example of what a GitLab CI OIDC token looks like:

**JWT Header:**
```json
{
  "kid": "4i3sFE7sxqNPOT7FdvcGA1ZVGGI_r-tsDXnEuYT4ZqE",
  "typ": "JWT",
  "alg": "RS256"
}
```

** GitLab JWT Payload:**
```json
{
  "project_id": "76366029",
  "project_path": "8gears/container-registry/harbor-workload-identity-federation",
  "namespace_id": "1087575",
  "namespace_path": "8gears/container-registry",
  "user_id": "907142",
  "user_login": "vad1mo",
  "user_email": "vaba@gmail.com",
  "user_access_level": "owner",
  "pipeline_id": "2179265456",
  "pipeline_source": "push",
  "job_id": "12217223061",
  "ref": "main",
  "ref_type": "branch",
  "ref_path": "refs/heads/main",
  "ref_protected": "true",
  "runner_id": 47561171,
  "runner_environment": "self-hosted",
  "sha": "de7a8b6e3892321ac9d2305f26332dcdc775f1c2",
  "project_visibility": "public",
  "ci_config_ref_uri": "gitlab.com/8gears/container-registry/harbor-workload-identity-federation//.gitlab-ci.yml@refs/heads/main",
  "ci_config_sha": "de7a8b6e3892321ac9d2305f26332dcdc775f1c2",
  "jti": "aeb1491b-8988-49b5-ada0-2e372973b18e",
  "iat": 1764098080,
  "nbf": 1764098075,
  "exp": 1764101680,
  "iss": "https://gitlab.com",
  "sub": "project_path:8gears/container-registry/harbor-workload-identity-federation:ref_type:branch:ref:main",
  "aud": "macfly4200.8gears.ch"
}
```

**Key claims in the token.** `iss` and `aud` are set on the Trusted Issuer, so only the others can be claim rules:

| Claim | Description | Example Value |
|-------|-------------|---------------|
| `iss` | Token issuer (set on the Trusted Issuer, not a rule) | `https://gitlab.com` |
| `aud` | Target audience (the issuer's `audience` field, not a rule) | `macfly4200.8gears.ch` |
| `sub` | Subject identifier | `project_path:8gears/container-registry/harbor-workload-identity-federation:ref_type:branch:ref:main` |
| `project_path` | Full project path | `8gears/container-registry/harbor-workload-identity-federation` |
| `namespace_path` | Group/namespace path | `8gears/container-registry` |
| `ref` | Git reference | `main` |
| `user_login` | User who triggered the pipeline | `vad1mo` |

---

## CircleCI Example

CircleCI issues an OIDC token per job on every cloud plan, including Free. Each CircleCI organization has its own issuer, `https://oidc.circleci.com/org/<org-id>`, so create one Harbor Trusted Issuer per CircleCI organization. Match the federated robot on `oidc.circleci.com/project-id`. The job requests a token whose audience matches the Trusted Issuer:

```bash
TOKEN=$(circleci run oidc get --aud "<your-registry-domain>")
echo "$TOKEN" | docker login -u circleci --password-stdin <your-registry-domain>
```

[`examples/circleci/`](examples/circleci/) has the Harbor setup, the token claims and the full config.

---

## Forgejo Actions Example

Forgejo Actions issues OIDC tokens when a workflow sets `enable-openid-connect: true`. The issuer is the instance URL followed by `/api/actions`, for Codeberg `https://codeberg.org/api/actions`. Every repository on the instance shares that issuer, so pin the federated robot on `repository_id`. The job requests a token whose audience matches the Trusted Issuer:

```bash
curl -sf -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=<your-registry-domain>"
```

[`examples/forgejo-actions/`](examples/forgejo-actions/) has the Harbor setup, the token claims and a workflow that builds with Buildah on Codeberg's hosted runners.

---

## SPIFFE/SPIRE Example

SPIRE issues JWT-SVIDs to attested workloads, and its OIDC Discovery Provider publishes the signing keys. Add the discovery provider's `jwt_issuer` to Harbor as a Trusted Issuer, over https, with `ca_bundle` if the certificate is not publicly trusted. Match the federated robot on `sub`, which holds the SPIFFE ID, for example `spiffe://example.org/ns/demo/sa/harbor-client`. The workload fetches a JWT-SVID with the Trusted Issuer's audience and uses it as the password. Run this inside the workload, where the agent socket is mounted:

```bash
spire-agent api fetch jwt -audience <your-registry-domain> -socketPath /run/spire/sockets/agent.sock -output json \
  | jq -r '.[0].svids[0].svid' | docker login -u spiffe --password-stdin <your-registry-domain>
```

[`examples/spire/`](examples/spire/) has a SPIRE deployment, the Harbor setup and the token claims.

---

## How It Works

1. **Token Request**: The CI/CD platform (GitHub Actions, GitLab CI) provides an OIDC token to the job. GitHub uses environment variables and a curl request, while GitLab provides the token directly via `id_tokens`.

2. **Token Validation**: Harbor validates the JWT by:
   - Verifying the signature using the provider's JWKS
   - Checking the `iss` (issuer) claim matches the configured provider
   - Validating `exp` (expiration) and `aud` (audience) claims

3. **Robot Account Matching**: Harbor matches the token's claims against configured claim rules to identify the appropriate robot account.

4. **Authorization**: Once matched, the request is authorized based on the robot account's permissions.

---

## Kubernetes (k3s/k3d) Setup

This section describes how to set up a local k3s/k3d cluster with Kubernetes Image Credential Provider (KEP-4412) to pull images using Service Account tokens (Federated Robot Accounts).

> For other distributions, [`examples/kubernetes/`](examples/kubernetes/) has a page each for kubeadm, EKS, GKE, AKS, k3s, k3d, kind, RKE2, MicroK8s and Exoscale SKS, covering where each one keeps its kubelet arguments. OpenShift has a page too, saying why it is not supported. [`scripts/verify-node-install.sh`](scripts/verify-node-install.sh) checks whether a node is actually set up.
>
> kind is tested end to end on Kubernetes 1.34, and k3d on k3s 1.35 together with the [Flux example](examples/flux/), installed with `kubelet.restart=false` and a node restart until [#32](https://github.com/container-registry/harbor-workload-identity-federation/issues/32) is fixed. The other pages come from each distribution's docs and from what the installer writes. The paths and the mechanisms are right, but nobody has watched a pull succeed on them yet. Run the verify script after installing, and tell us if a page is wrong.

### How It Works

In Kubernetes 1.34+, the kubelet can automatically request Service Account tokens with custom audiences for image credential providers. This eliminates the need for static image pull secrets:

<!--
```SVGBob
    .-----------.                   .------------------.          .------------------------------.            .--------------.                      .----------.
    | "kubelet" |                   | "kube-apiserver" |          | "harbor-credential-provider" |            | "containerd" |                      | "Harbor" |
    '-----+-----'                   '---------+--------'          '---------------+--------------'            '-------+------'                      '-----+----'
          |                                   |                                   |                                   |                                   |
          | "1  TokenRequest: pod SA, aud=<registry>"                             |                                   |                                   |
          +---------------------------------–>|                                   |                                   |                                   |
          | "2  bound SA token, short-lived"  |                                   |                                   |                                   |
          |<-- - - - - - - - - - - - - - - - -+                                   |                                   |                                   |
          |                                   |                                   |                                   |                                   |
          | "3  stdin: image + SA token"      |                                   |                                   |                                   |
          +---------------------------------------------------------------------–>|                                   |                                   |
          | "4  stdout: username jwt, password SA token"                          |                                   |                                   |
          |<-- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -+                                   |                                   |
          |                                   |                                   |                                   |                                   |
          | "5  CRI PullImage + credentials"  |                                   |                                   |                                   |
          +---------------------------------------------------------------------------------------------------------–>|                                   |
          |                                   |                                   |                                   | "6  /v2/ Basic jwt:<SA token>"    |
          |                                   |                                   |                                   +---------------------------------–>|
          |                                   |                                   |                                   | "7  Trusted Issuer by iss+aud"    |
          |                                   |                                   |                                   |    "signature checked via JWKS"   |
          |                                   |                                   |                                   |    "claims (sub, ...) -> robot"   |
          |                                   |                                   |                                   |                                   |
          |                                   |                                   |                                   | "8  manifest + layers"            |
          |                                   |                                   |                                   |<-- - - - - - - - - - - - - - - - -+
          |                                   |                                   |                                   |                                   |
```
Edit the diagram here, then run `task svgbob` to regenerate the image link below.
-->
![Kubernetes credential provider image pull sequence](https://kroki.io/svgbob/svg/eNrlVsuO0zAU3c9XHHkTUOqMGJ6qSiVgQ2GDZpBYO8mlNU3j4mtnVIkF_8Af8iW4mVcfgXYxqjviWoqs3BPn5Nwc-wJAJu8iw3as5rdhHVn5twWzf-Q6UdnJ8sYPiKnPqSInwnw7rvNSzTWTbciuwUJ2omxurCwslVQ7rSo5t6bR5QayxRamdkrXZMvul12h3rcrBkRLMGnJpu016Xgguf2g9GaSdGU3MHJ7wWQdk3QTXOGTnKzy3h0HxaxxE0-Az2ZK9Tl998Suj7kpcfGmB-XL1wNLY83OLobi4NxSuSt-__w1jKjcGZAbXy_VgltK2ANPjHWy0g2F_zheVQdSYsdIo-l21G54CrArdd2HnqkxIb0trojLbbcb9ol7dcy6cs9a5YwPO4gP50GtZoRvl66HuWK-NLbcVPKY3LDPSP8_NzwH3p2P8MlX1ejaDnenOYuH7oZ7dUy0qooXwGlzdoq3inWx9Fx_cGO1q2M7Frc9T_B4yr0MvY_17KjEiNmTRb6AZk5D7yOie1WwHtfKeUsoJlRMA8tGK3z48vFCROdWVErPGI_Y5z1kWfYYcghrcuPEg9rjDvq_vQJmqtZfQ58dttJKLciyOApu-3SMx1zTPy9Of0k=)

### Prerequisites

- Docker installed
- k3d installed (`brew install k3d` or see [k3d.io](https://k3d.io))
- kubectl installed
- The `harbor-credential-provider` binary for your architecture (linux-amd64 or linux-arm64)

### Quick Start

```bash
# 1. Create the cluster
k3d cluster create --config examples/kubernetes/k3d-config.yaml

# 2. Get kubeconfig
k3d kubeconfig get credential-provider-test > kubeconfig.yaml
export KUBECONFIG=kubeconfig.yaml

# 3. Apply RBAC for audience token requests
kubectl apply -f examples/kubernetes/rbac-audience.yaml

# 4. Harbor side: feature gate, Trusted Issuer with the JWKS, robot account, sub rule.
#    H is your Harbor host, AUD the audience (same value as registry.audience).
H=harbor.example.com
AUD=harbor.example.com
A=(-u 'admin:<password>' -H "Content-Type: application/json")

# Feature gate. On Harbor 2.15 use PUT /api/v2.0/configurations with
# {"enable_commercial_federated_robot_accounts":true} instead.
curl -s "${A[@]}" -X PUT "https://$H/api/v2.0/features/enable_commercial_federated_robot_accounts" \
  -d '{"enabled":true}'

JWKS=$(kubectl get --raw "$(kubectl get --raw /.well-known/openid-configuration | jq -r .jwks_uri)")
ISS=$(kubectl get --raw /.well-known/openid-configuration | jq -r .issuer)
TI=$(jq -n --argjson k "$JWKS" --arg iss "$ISS" --arg a "$AUD" --arg n k3d \
  '{name:$n,issuer:$iss,offline_validation:true,jwks_keys:$k,audience:$a}' \
  | curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d @- | jq -r '.id // empty')

# 5. Robot account tied to the issuer, then its claim rule
RB=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/robots" \
  -d '{"name":"k3d","level":"system","duration":-1,"trusted_issuer_id":'$TI',"permissions":[{"kind":"project","namespace":"library","access":[{"resource":"repository","action":"pull"}]}]}' | jq -r '.id // empty')
curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/$TI/claims" \
  -d '{"rules":[{"claim_path":"sub","value":"system:serviceaccount:default:default","robot_id":'$RB'}]}'

# 6. Deploy test pod
kubectl apply -f examples/kubernetes/pod-example.yaml
kubectl get pod httpd -w
```

### Configuration Files

#### k3d-config.yaml

```yaml
apiVersion: k3d.io/v1alpha5
kind: Simple
metadata:
  name: credential-provider-test
servers: 1
agents: 0
image: rancher/k3s:v1.34.2-k3s1
volumes:
  # Mount the credential provider binary to k3s default path
  - volume: /path/to/harbor-credential-provider:/var/lib/rancher/credentialprovider/bin/harbor-credential-provider
    nodeFilters:
      - all
  # Mount the credential provider config to k3s default path
  - volume: /path/to/k8s_credential_provider_config.yaml:/var/lib/rancher/credentialprovider/config.yaml
    nodeFilters:
      - all
options:
  k3s:
    extraArgs:
      - arg: --disable=traefik
        nodeFilters:
          - server:*
```

See example files in [`examples/kubernetes/`](examples/kubernetes/), and [`examples/kubernetes/k3d/`](examples/kubernetes/k3d/) for the k3d walkthrough.

For kind clusters, also verify kubelet is started with the credential provider flags. If the live kubelet command line is missing `--image-credential-provider-bin-dir` and `--image-credential-provider-config` after install, enable the optional Helm setting `kubelet.forceExecStartOverride=true`. It resets kind kubelet `ExecStart` and appends the provider flags directly; leave it disabled unless `KUBELET_EXTRA_ARGS` is not reflected in the live process.

#### k8s_credential_provider_config.yaml

```yaml
kind: CredentialProviderConfig
apiVersion: kubelet.config.k8s.io/v1
providers:
  - name: harbor-credential-provider
    apiVersion: credentialprovider.kubelet.k8s.io/v1
    tokenAttributes:
      requireServiceAccount: true
      serviceAccountTokenAudience: "<your-registry-domain>"
      cacheType: Token
    matchImages:
      - "<your-registry-domain>"
    defaultCacheDuration: "1h"
    args:
      - "--username=jwt"
```

#### rbac-audience.yaml

This RBAC configuration authorizes kubelets to request tokens with your registry's audience. Required by the `ServiceAccountNodeAudienceRestriction` feature gate (enabled by default in Kubernetes 1.34+).

```yaml
# ClusterRole that allows requesting SA tokens with the harbor audience
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: node-harbor-audience-token
rules:
  - verbs: ["request-serviceaccounts-token-audience"]
    apiGroups: [""]
    resources: ["<your-registry-domain>"]
---
# Bind to system:nodes group so all kubelets can use it
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: node-harbor-audience-token
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: node-harbor-audience-token
subjects:
  - apiGroup: rbac.authorization.k8s.io
    kind: Group
    name: system:nodes
```

#### pod-example.yaml

With KEP-4412, pods don't need projected volumes. The kubelet handles token generation automatically:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: httpd
  namespace: default
spec:
  serviceAccountName: default
  containers:
  - name: httpd
    # change this to an image you actually have in Harbor
    image: <your-registry-domain>/library/httpd
    imagePullPolicy: Always
```

### Harbor Configuration

The commands are in the Quick Start above. In short:

1. **Turn on the feature gate** (admin, once): `PUT /api/v2.0/features/enable_commercial_federated_robot_accounts` with `{"enabled":true}`, or on Harbor 2.15 `PUT /api/v2.0/configurations` with `enable_commercial_federated_robot_accounts` set to `true`. Every federated robot call returns 403 until then. The robot here is system-level; a project-level robot (`level: project`) also needs `enable_project_federated_robot_accounts`.

2. **Create a Trusted Issuer in Harbor:**
   - Issuer: the value of `kubectl get --raw /.well-known/openid-configuration | jq -r .issuer`
   - Audience: `<your-registry-domain>`, a required field on the issuer
   - JWKS: the output of `kubectl get --raw "$(kubectl get --raw /.well-known/openid-configuration | jq -r .jwks_uri)"`, with `offline_validation` set to `true`

3. **Create the robot account** with `trusted_issuer_id` set to the issuer's ID and pull permission on the target project.

4. **Add a claim rule** through `POST /api/v2.0/trusted-issuers/<id>/claims`, with the robot's real `robot_id`. A rule without one is stored as an issuer-wide rule that every token from the issuer has to match; see [Harbor Setup](examples/kubernetes/README.md#harbor-setup):
   - `sub` equals `system:serviceaccount:default:default`

   Matching is exact. `system:serviceaccount:*:*` does not match every service account; the token is rejected with 401. Each service account needs its own robot and rule, for example one for `system:serviceaccount:default:default` and another for `system:serviceaccount:team-a:builder`: a robot takes one rule per claim path, and a second `sub` rule on the same robot is refused with `409 robot <id> already has claim_path 'sub'`. To admit a whole namespace, pin on a nested claim such as `kubernetes.io.namespace` instead.

   Do not add `iss` or `aud` rules. Both belong to the issuer, and Harbor answers `400 claim_path 'iss' is not accepted`.

A Harbor on plain HTTP also needs a containerd registry entry on each node; see [Plain HTTP and non-standard ports](examples/kubernetes/README.md#plain-http-and-non-standard-ports).

### Example JWT Token

```json
{
  "aud": ["macfly4200.8gears.ch"],
  "exp": 1764290604,
  "iat": 1764287004,
  "iss": "https://kubernetes.default.svc.cluster.local",
  "jti": "a8c1d9f4-ded3-42b8-9377-402f6cc34f5e",
  "kubernetes.io": {
    "namespace": "default",
    "node": {
      "name": "k3d-credential-provider-test-server-0",
      "uid": "c922a6dd-d8af-4877-8a09-922898d7ddb5"
    },
    "pod": {
      "name": "httpd",
      "uid": "375b30f1-ef29-4477-b46a-aa80607b6cfc"
    },
    "serviceaccount": {
      "name": "default",
      "uid": "c871d5a5-d81d-4ce7-8c4b-2dd62dbde226"
    }
  },
  "nbf": 1764287004,
  "sub": "system:serviceaccount:default:default"
}
```

**Key claims in the token.** `iss` and `aud` are set on the Trusted Issuer, so only the others can be claim rules:


| Claim | Description | Example Value |
|-------|-------------|---------------|
| `iss` | Token issuer (set on the Trusted Issuer, not a rule) | `https://kubernetes.default.svc.cluster.local` |
| `aud` | Target audience (the issuer's `audience` field, not a rule) | `macfly4200.8gears.ch` |
| `sub` | Subject identifier | `system:serviceaccount:default:default` |
| `kubernetes.io.namespace` | Kubernetes namespace | `default` |
| `kubernetes.io.serviceaccount.name` | Service account name | `default` |
| `kubernetes.io.pod.name` | Pod requesting the image | `httpd` |

### Key Points

1. **No Projected Volumes Required**: KEP-4412 handles token generation automatically. Pods don't need projected volumes.

2. **RBAC for Audiences**: The `request-serviceaccounts-token-audience` verb authorizes which audiences kubelets can request tokens for.

3. **JWKS Rotation**: Recreating the cluster generates new signing keys. Update Harbor's Trusted Issuer with the new JWKS.

4. **Kubernetes 1.33**: You have to turn on the `ServiceAccountNodeAudienceRestriction` and `KubeletServiceAccountTokenForCredentialProviders` feature gates yourself. The chart sets `kubeVersion: ">=1.34.0-0"` and will not install below 1.34, so on 1.33 install the binary and config by hand; see [Direct Binary](#direct-binary).

### Troubleshooting

| Error | Cause | Solution |
|-------|-------|----------|
| `audience not found in pod spec volume` | Missing RBAC for audience | Apply `rbac-audience.yaml` |
| `no robots matched your token` | No robot with matching claims | Add an exact `sub` claim rule through the issuer's `/claims` endpoint |
| `403` from the trusted issuer or robot API | Federated robot account feature gate is off | Set `enable_commercial_federated_robot_accounts` to `true`; a project-level robot also needs `enable_project_federated_robot_accounts` |
| `409 robot <id> already has claim_path 'sub'` | A second `sub` rule on the same robot | One robot per service account |
| `400 audience is required` | Trusted Issuer created without `audience` | Add the `audience` field |
| `400 claim_path 'iss' is not accepted` | `iss` or `aud` sent as a claim rule | Remove it; both belong to the issuer |
| `401 Unauthorized` | JWKS mismatch, wrong audience, or a `sub` rule that is not an exact match | Verify JWKS, the issuer's audience and the exact `sub` value |
| `400 failed to fetch OpenID discovery document` on create or validate | Harbor cannot read `<issuer>/.well-known/openid-configuration`: no route, a certificate Harbor does not trust, or a cluster that refuses anonymous discovery requests | harbor-core logs the reason at warning level. Check the route from harbor-core. For a private CA, set the issuer's `ca_bundle`. For a cluster issuer, allow anonymous discovery; see [Harbor Setup](examples/kubernetes/README.md#harbor-setup) |
| `400 the URL's host is not allowed by the trusted issuer egress policy` | Harbor's egress policy blocks the issuer or JWKS address, for example a private address under `public_only`, or the host does not resolve from harbor-core | Add the hosts to `HARBOR_TRUSTED_ISSUER_EGRESS_ALLOWLIST` on harbor-core, and check they resolve there |
| `400 issuer "<a>" in the OpenID discovery document does not match the expected issuer "<b>"` | The configured issuer differs from the discovery document's, often by a trailing slash | Use the document's `issuer` exactly |
| `400 openid_config_url is required for online validation` | Harbor 2.15.15 and older, and 2.16.0, which cannot derive the discovery URL from the issuer | Add `openid_config_url`: the issuer without a trailing slash, followed by `/.well-known/openid-configuration` |
| `400 enable_commercial_federated_robot_accounts is a feature toggle` | Harbor 2.16 or newer, gate set through `/configurations` | `PUT /api/v2.0/features/enable_commercial_federated_robot_accounts` with `{"enabled":true}` |
| `trusted issuer <name> has no audience` in the harbor-core log, `401` on pull | Trusted Issuer created before Harbor 2.15.12 without an issuer-level `aud` rule | Set its audience once; see [Upgrading Harbor to 2.15.12](deploy/helm/harbor-credential-provider/README.md#upgrading-harbor-to-21512) |

Flux errors (`serviceaccounts/token`, the audience refusal, a ServiceAccount that is not opted in) are in the [Flux example](examples/flux/#troubleshooting).

### References

- [KEP-4412: Service Account Tokens for Image Credential Providers](https://github.com/kubernetes/enhancements/tree/master/keps/sig-auth/4412-projected-service-account-tokens-for-kubelet-image-credential-providers)
- [Kubernetes v1.34 Release Notes](https://kubernetes.io/blog/2025/08/27/kubernetes-v1-34-release/)

---

## Security Considerations

See also the security notes on the [Federated Identity Provider page](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/).

- Tokens are short-lived (typically 5-10 minutes)
- Each pipeline/workflow run gets a unique token
- Claims provide fine-grained control over which workflows can access which resources
- No secrets need to be stored in CI/CD settings

## References

### GitHub Actions
- [GitHub OIDC Documentation](https://docs.github.com/en/actions/deployment/security-hardening-your-deployments/about-security-hardening-with-openid-connect)
- [GitHub OIDC Token Claims](https://docs.github.com/en/actions/deployment/security-hardening-your-deployments/about-security-hardening-with-openid-connect#understanding-the-oidc-token)

### CircleCI
- [CircleCI OIDC Tokens](https://circleci.com/docs/guides/permissions-authentication/openid-connect-tokens/)
- [CircleCI OIDC Tokens With Custom Claims](https://circleci.com/docs/guides/permissions-authentication/oidc-tokens-with-custom-claims/)

### Forgejo Actions
- [Forgejo Actions OpenID Connect](https://forgejo.org/docs/next/user/actions/security-openid-connect/)
- [Codeberg hosted Forgejo Actions](https://codeberg.org/actions/meta)

### SPIFFE/SPIRE
- [SPIRE JWT-SVIDs](https://spiffe.io/docs/latest/deploying/svids/)
- [SPIRE OIDC Discovery Provider](https://github.com/spiffe/spire/tree/main/support/oidc-discovery-provider)

### GitLab CI
- [GitLab OIDC Documentation](https://docs.gitlab.com/ci/yaml/#id_tokens)
- [GitLab OIDC Token Claims](https://docs.gitlab.com/ci/secrets/id_token_authentication.html)

---

## Project

- [Contributing](CONTRIBUTING.md) — development setup, commit conventions, DCO
- [Support](SUPPORT.md) — where to ask questions and how to report a bug
- [Security policy](SECURITY.md) — how to report a vulnerability privately
- [Releases](RELEASES.md) — how a release is cut and where artifacts are published
- [Roadmap](ROADMAP.md) — what is planned and where it is tracked
- [Code of Conduct](CODE_OF_CONDUCT.md)
