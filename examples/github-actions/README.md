# GitHub Actions Example

This example uses GitHub Actions OIDC to authenticate to Harbor without storing a registry password in GitHub secrets.

## Harbor Setup

Add GitHub as a Trusted Issuer in Harbor:

```text
Issuer: https://token.actions.githubusercontent.com
Audience: <your-registry-domain-or-url>
```

The issuer needs the `audience` field, and an admin has to turn on the federated robot account feature gate once per Harbor. Then create the issuer, a robot account tied to it, and a claim rule on `repository`:

```bash
H=harbor.example.com
AUD='<your-registry-domain-or-url>'
A=(-u 'admin:<password>' -H "Content-Type: application/json")

# Feature gate, once per Harbor. Harbor 2.16 and newer:
curl -s "${A[@]}" -X PUT "https://$H/api/v2.0/features/enable_commercial_federated_robot_accounts" \
  -d '{"enabled":true}'
# Harbor 2.15 keeps it in the configuration instead:
# curl -s "${A[@]}" -X PUT "https://$H/api/v2.0/configurations" \
#   -d '{"enable_commercial_federated_robot_accounts":true}'

TI_BODY=$(jq -n --arg a "$AUD" --arg n github-actions \
  '{name:$n,issuer:"https://token.actions.githubusercontent.com",audience:$a}')

# Dry run: Harbor fetches the discovery document and the keys, and answers with
# what it would save or why it refuses. Nothing is stored.
curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/validate" -d "$TI_BODY" \
  | jq '{issuer, supported_algorithms, claims_supported, errors}'
```

Go on only when `errors` is `null`. Then create the issuer, the robot and the claim rule:

```bash
TI=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d "$TI_BODY" | jq -r '.id // empty')

RB=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/robots" \
  -d '{"name":"github-actions","level":"system","duration":-1,"trusted_issuer_id":'$TI',"permissions":[{"kind":"project","namespace":"<project>","access":[{"resource":"repository","action":"pull"},{"resource":"repository","action":"push"}]}]}' | jq -r '.id // empty')

curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/$TI/claims" \
  -d '{"rules":[{"claim_path":"repository","value":"<owner>/<repo>","robot_id":'$RB'}]}'
```

The robot gets `push` next to `pull` because the example workflow pushes an image. For a job that only pulls, drop the `push` entry.

Harbor reads the discovery document from `https://token.actions.githubusercontent.com/.well-known/openid-configuration` and refuses the issuer unless the document's `issuer` equals the one you gave, character for character. `https://token.actions.githubusercontent.com/` with a trailing slash is a different issuer and matches no token. Harbor releases older than 2.15.16 and 2.16.1 answer `openid_config_url is required for online validation`; there, add `openid_config_url:"https://token.actions.githubusercontent.com/.well-known/openid-configuration"` to the body.

`iss` and `aud` are not claim rules. Both belong to the issuer, and Harbor rejects them as claim paths. A Trusted Issuer created before Harbor 2.15.12 may have no audience after the upgrade; see [Upgrading Harbor to 2.15.12](../../deploy/helm/harbor-credential-provider/README.md#upgrading-harbor-to-21512). `repository` has to be in the issuer's `claims_supported`, and the match is exact. Avoid a rule on `sub`: its shape differs between repositories and triggers, as the [Example JWT Token](../../README.md#example-jwt-token) section explains. `repository_id` works too, and it keeps matching after a rename.

## Use The Example

Copy [`example_1.yml`](example_1.yml) to your repository:

```bash
mkdir -p .github/workflows
cp examples/github-actions/example_1.yml .github/workflows/harbor-wif.yml
```

Replace these values in the workflow:

```text
silly-snyder.container-registry.com -> <your-registry-domain>
library/image -> <your-project>/<your-image>
```

The workflow must request an OIDC token:

```yaml
permissions:
  id-token: write
  contents: read
```

The token request audience must exactly match the Harbor Trusted Issuer audience:

```bash
"${ACTIONS_ID_TOKEN_REQUEST_URL}&audience=<your-registry-domain-or-url>"
```

## Notes

The example prints only decoded JWT header and payload for debugging. Do not print the raw token in real pipelines.

## Harbor Side

Configuring the Trusted Issuer and the robot account claim rules is documented at [Federated Identity Provider for Workload Authentication](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/).
