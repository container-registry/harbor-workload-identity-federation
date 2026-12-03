# Forgejo Actions Example

This example uses a Forgejo Actions OIDC token to push and pull images from Harbor without storing a registry password in Forgejo. It runs on Codeberg's hosted runners and works the same on any Forgejo instance whose Actions issue OIDC tokens.

A working copy runs at [codeberg.org/container-registry/harbor-wif-forgejo-example](https://codeberg.org/container-registry/harbor-wif-forgejo-example).

## Harbor Setup

The issuer is the Forgejo instance URL followed by `/api/actions`. For Codeberg, create a Harbor trusted issuer with:

```text
OpenID configuration URL: https://codeberg.org/api/actions/.well-known/openid-configuration
Issuer: https://codeberg.org/api/actions
Audience: <your-registry-domain-or-url>
```

Every repository on the instance gets tokens from this one issuer, so the robot's claim rule has to name your repository. Create a federated robot account with push and pull permission on the target project and a rule on the numeric repository ID:

```text
repository_id == <repository-id>
```

The repository ID is shown by `GET /api/v1/repos/<owner>/<repo>` as `id`. It stays the same when the repository is renamed or moved, and a new repository with the old name gets a different ID. A rule on `repository`, which holds `owner/name`, would match whoever owns that name later.

To restrict pushes to one branch, add a second rule, for example `ref == refs/heads/main`.

## Use The Example

1. Make sure Actions is enabled for the repository (**Settings > Units**). Codeberg's hosted runners only run jobs for public repositories under a free license.
2. Copy [`harbor-wif.yml`](harbor-wif.yml) to `.forgejo/workflows/harbor-wif.yml` in your repository.
3. Replace these values:

```text
8gcr.container-registry.dev -> <your-registry-domain>
forgejo-wif/hello -> <your-project>/<your-image>
codeberg-small -> a runner label available on your instance
```

The workflow has to opt in to OIDC tokens:

```yaml
enable-openid-connect: true
```

It takes the place of `permissions: id-token: write` in GitHub Actions. The job requests a token with an audience that must exactly match the audience of the Harbor trusted issuer, and the token is in the `value` field of the response:

```bash
curl -sf -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=<your-registry-domain-or-url>"
```

According to the Forgejo docs, without the `audience` parameter `aud` is the instance URL followed by the owner, for example `https://codeberg.org/container-registry`.

## Building Images on Codeberg

Codeberg's hosted runners have no Docker daemon. The example runs the job in the `quay.io/buildah/stable` image and builds with Buildah, using `chroot` isolation and the `vfs` storage driver. It is pinned to Buildah 1.43 because of a bug in 1.44 ([buildah Issue#6892](https://github.com/podman-container-tools/buildah/issues/6892)), the same pin [actions/buildah-simple](https://codeberg.org/actions/buildah-simple) uses.

The `codeberg-small` runner allows 5 minutes per job. Jobs can wait in the queue before a runner picks them up; the test run waited about 12 minutes.

On a self-hosted runner with Docker, you can replace the Buildah steps with `docker login`, `docker build` and `docker push`.

## Example Token Payload

```json
{
  "actor": "vad1mo",
  "aud": "8gcr.container-registry.dev",
  "event_name": "push",
  "iss": "https://codeberg.org/api/actions",
  "ref": "refs/heads/main",
  "ref_type": "branch",
  "repository": "container-registry/harbor-wif-forgejo-example",
  "repository_id": "2983513",
  "repository_owner": "container-registry",
  "repository_owner_id": "1708282",
  "sub": "repo:container-registry-1708282/harbor-wif-forgejo-example-2983513:ref:refs/heads/main",
  "workflow": "harbor-wif.yml",
  "workflow_ref": "container-registry/harbor-wif-forgejo-example/.forgejo/workflows/harbor-wif.yml@refs/heads/main"
}
```

Numeric claims such as `repository_id` are strings. According to the Forgejo docs, `sub` includes the owner and repository IDs for repositories that enabled Actions on Forgejo 16 or later, and older repositories use `repo:owner/name:ref:...`.

## Notes

The example prints only the decoded JWT payload for debugging. Do not print the raw token in real pipelines.
