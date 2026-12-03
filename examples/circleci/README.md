# CircleCI Example

This example uses CircleCI OIDC tokens to push and pull images from Harbor without storing a registry password in CircleCI. OIDC tokens are available on every CircleCI cloud plan, including Free.

## Harbor Setup

CircleCI has one issuer per organization. Find your organization ID under **Organization Settings > Overview** in CircleCI, then create a Harbor trusted issuer:

```text
OpenID configuration URL: https://oidc.circleci.com/org/<org-id>/.well-known/openid-configuration
Issuer: https://oidc.circleci.com/org/<org-id>
Audience: <your-registry-domain-or-url>
```

Create a federated robot account with push and pull permission on the target project, and a claim rule matching your CircleCI project. The project ID is under **Project Settings > Overview**:

```text
oidc.circleci.com/project-id == <project-id>
```

The project ID is a better match than `sub`, because `sub` contains the ID of the user who triggered the pipeline. To restrict pushes to one branch, add a second rule on `oidc.circleci.com/vcs-ref`, for example `refs/heads/main`.

## Use The Example

Copy [`config.yml`](config.yml) to `.circleci/config.yml` in your repository, or point a CircleCI pipeline definition at this file.

Replace these values in the config:

```text
8gcr.container-registry.dev -> <your-registry-domain>
circleci-wif/credential-provider-harbor-deployer -> <your-project>/<your-image>
```

The job requests a token with a custom audience. It must exactly match the audience of the Harbor trusted issuer:

```bash
TOKEN=$(circleci run oidc get --aud "<your-registry-domain-or-url>")
echo "$TOKEN" | docker login -u circleci --password-stdin <your-registry-domain>
```

The `$CIRCLE_OIDC_TOKEN` environment variable also holds a token, but its audience is always the organization ID. Use `circleci run oidc get --aud` so that Harbor sees the audience it expects. The token goes in as the password, and Harbor does not check the username.

## Example Token Payload

```json
{
  "aud": "8gcr.container-registry.dev",
  "iss": "https://oidc.circleci.com/org/b962f2b7-67a5-4020-9270-4ee0e5d56344",
  "sub": "org/b962f2b7-.../project/3bffc993-.../user/38ae3360-.../vcs-origin/github.com/container-registry/harbor-workload-identity-federation/vcs-ref/refs/heads/docs/circleci-example",
  "oidc.circleci.com/org-id": "b962f2b7-67a5-4020-9270-4ee0e5d56344",
  "oidc.circleci.com/project-id": "3bffc993-40ac-40f0-8f2a-9d25f35a3ba2",
  "oidc.circleci.com/vcs-origin": "github.com/container-registry/harbor-workload-identity-federation",
  "oidc.circleci.com/vcs-ref": "refs/heads/docs/circleci-example",
  "oidc.circleci.com/context-ids": []
}
```

## Notes

The example prints only the decoded JWT payload for debugging. Do not print the raw token in real pipelines; `circleci run oidc get` does not mask it.
