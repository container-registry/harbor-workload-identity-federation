# GitLab CI Example

This example uses GitLab CI OIDC `id_tokens` to authenticate to Harbor without storing a registry password in GitLab variables.

## Harbor Setup

Add your GitLab instance to Harbor as a Trusted Issuer. For GitLab.com:

```text
Issuer: https://gitlab.com
Audience: <your-registry-domain-or-url>
```

The issuer needs the `audience` field, and an admin has to turn on the federated robot account feature gate once per Harbor. Then create the issuer, a robot account tied to it, and a claim rule on `project_path`:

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

TI_BODY=$(jq -n --arg a "$AUD" --arg n gitlab-ci \
  '{name:$n,issuer:"https://gitlab.com",audience:$a}')

# Dry run: Harbor fetches the discovery document and the keys, and answers with
# what it would save or why it refuses. Nothing is stored.
curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/validate" -d "$TI_BODY" \
  | jq '{issuer, supported_algorithms, claims_supported, errors}'
```

Go on only when `errors` is `null`. Then create the issuer, the robot and the claim rule:

```bash
TI=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d "$TI_BODY" | jq -r '.id // empty')

RB=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/robots" \
  -d '{"name":"gitlab-ci","level":"system","duration":-1,"trusted_issuer_id":'$TI',"permissions":[{"kind":"project","namespace":"<project>","access":[{"resource":"repository","action":"pull"}]}]}' | jq -r '.id // empty')

curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/$TI/claims" \
  -d '{"rules":[{"claim_path":"project_path","value":"<group>/<project>","robot_id":'$RB'}]}'
```

Harbor reads the discovery document from `https://gitlab.com/.well-known/openid-configuration` and refuses the issuer unless the document's `issuer` equals the one you gave, character for character. `https://gitlab.com/` with a trailing slash is a different issuer and matches no token. If Harbor answers `openid_config_url is required for online validation`, it predates configuring an issuer by URL alone: add `openid_config_url:"https://gitlab.com/.well-known/openid-configuration"` to the body.

`iss` and `aud` are not claim rules. Both belong to the issuer, and Harbor rejects them as claim paths. A Trusted Issuer created before Harbor 2.15.12 may have no audience after the upgrade; see [Upgrading Harbor to 2.15.12](../../deploy/helm/harbor-credential-provider/README.md#upgrading-harbor-to-21512). `project_path` has to be in the issuer's `claims_supported`, and the match is exact. Add a `push` access entry next to `pull` if the job pushes images.

## Use The Example

Copy [`.gitlab-ci.yml`](.gitlab-ci.yml) into your GitLab repository or merge the job into your existing pipeline.

Replace these values:

```text
macfly4200.8gears.ch -> <your-registry-domain>
library/image -> <your-project>/<your-image>
```

The `id_tokens` audience must exactly match the Harbor Trusted Issuer audience:

```yaml
id_tokens:
  ID_TOKEN:
    aud: <your-registry-domain-or-url>
```

The example writes Docker auth as `not-relevant:<OIDC-token>`. Harbor validates the token through the configured Trusted Issuer and maps it to the federated robot account.

## BuildKit

The sample uses a remote BuildKit endpoint:

```yaml
BUILDKIT_HOST: tcp://buildkitd:1234
```

If you do not run a remote BuildKit service, replace the build step with your own Docker or BuildKit setup.

## Notes

The example prints only decoded JWT header and payload for debugging. Do not print the raw token in real pipelines.

## Harbor Side

Configuring the Trusted Issuer and the robot account claim rules is documented at [Federated Identity Provider for Workload Authentication](https://container-registry.com/docs/2.16/administration-manual/authentication-management/system-robot-accounts/federated-identity-provider-for-workload-authentication/).
