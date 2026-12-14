# Examples

This directory contains copy-paste starting points for Harbor Federated Robot Accounts.

## Available Examples

| Directory | Purpose |
|-----------|---------|
| [`github-actions`](github-actions/) | Push and pull images from GitHub Actions using GitHub OIDC tokens. |
| [`gitlab-ci`](gitlab-ci/) | Push images from GitLab CI using GitLab `id_tokens`. |
| [`circleci`](circleci/) | Push and pull images from CircleCI using CircleCI OIDC tokens. |
| [`forgejo-actions`](forgejo-actions/) | Push and pull images from Forgejo Actions (Codeberg) using Forgejo OIDC tokens. |
| [`kubernetes`](kubernetes/) | Install and test the kubelet credential provider for secretless Kubernetes image pulls. Has a page per distribution: kubeadm, EKS, GKE, AKS, k3s, k3d, kind, RKE2, MicroK8s, Exoscale SKS, OpenShift. |
| [`flux`](flux/) | Keyless GitOps with Flux 2.10: `OCIRepository` and `ImageRepository` authenticate with a ServiceAccount token, and the deployed workload pulls through the kubelet credential provider. |
| [`spire`](spire/) | Log in, push and pull with a SPIFFE JWT-SVID from SPIRE, validated through the SPIRE OIDC Discovery Provider and matched on the SPIFFE ID. |
| [`talos`](talos/) | Install the kubelet credential provider on Talos Linux via the official `siderolabs/harbor-credential-provider` system extension for secretless image pulls. |

## Scripts

| Script | Purpose |
|--------|---------|
| [`../scripts/verify-node-install.sh`](../scripts/verify-node-install.sh) | Check whether nodes are actually set up: the live kubelet flags first, then the files. Works on any distribution. |

AKS nodes used to need a per-node script to add the provider flags to `KUBELET_FLAGS`. The `aks` profile writes them now, on every node that joins; see [`kubernetes/aks`](kubernetes/aks/).

## Before You Start

Add the workload issuer to Harbor as a Trusted Issuer, then create a federated robot account with pull or push permissions for the target project. The Harbor side is documented at [Federated Identity Provider for Workload Authentication](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/); [Authenticating a Workload with Federated Identity](https://container-registry.com/docs/2.16/user-manual/images/authenticating-a-workload-with-federated-identity/) covers presenting the token.

Use the same audience value in both places:

```text
Harbor Trusted Issuer audience == token request audience
```

From Harbor 2.15.12, the audience is a field of the Trusted Issuer, not a claim rule, and Harbor rejects `aud` and `iss` claim rules. Match the workload with other claims, such as `sub`. A Trusted Issuer created before 2.15.12 without an issuer-level `aud` claim rule has no audience after the upgrade and rejects every token; [Upgrading Harbor to 2.15.12](../deploy/helm/harbor-credential-provider/README.md#upgrading-harbor-to-21512) has the fix.

For registry publishing in this repository's CI/release workflows, set these GitHub repository variables and secret:

```text
REGISTRY_ADDRESS=8gears.container-registry.com
PROJECT_NAME=8gcr
REGISTRY_USERNAME=<robot-or-user-with-push-access>
REGISTRY_PASSWORD=<secret>
```

The resulting image path is:

```text
8gears.container-registry.com/8gcr/harbor-credential-provider-deployer
```
