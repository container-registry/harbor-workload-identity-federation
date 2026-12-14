# SPIFFE/SPIRE

A workload attested by [SPIRE](https://spiffe.io/docs/latest/spire-about/) gets a JWT-SVID from the SPIFFE Workload API and logs in to Harbor with it. No registry secret is stored anywhere. Harbor validates the JWT-SVID against the keys published by the SPIRE OIDC Discovery Provider and maps its SPIFFE ID (`sub`) to a federated robot account.

## Files

| File | Purpose |
|------|---------|
| [`spire.yaml`](spire.yaml) | SPIRE 1.16.0 server with the OIDC Discovery Provider as a sidecar, the agent DaemonSet, their RBAC, and a `harbor-client` pod in namespace `demo` that holds a SPIFFE ID |

It uses trust domain `example.org`, cluster name `demo` and issuer `https://spire-oidc.spire.svc.cluster.local`. Replace them for your setup.

## How It Fits Together

```text
harbor-client pod --(Workload API, unix socket)--> spire-agent --> spire-server
        |                                                             |
        | JWT-SVID as the registry password                           | signing keys
        v                                                             v
     Harbor --(discovery + JWKS over https, ca_bundle)--> oidc-discovery-provider
```

Harbor finds the issuer through the token's `iss`, which is SPIRE's `jwt_issuer`. The SPIFFE trust domain does not take part in issuer matching. It only shows up as the prefix of `sub`.

## Prerequisites

- A Kubernetes cluster. The manifest was run on kind.
- Harbor 2.15.16, 2.16.1 or newer with the federated robot account feature. The `validate` call and `ca_bundle` used below are not available in 2.15.15 and older, and 2.16.0. Those releases also need `openid_config_url` on the Trusted Issuer, and a discovery provider certificate that harbor-core already trusts, such as one from a public CA, because the self-signed CA from step 1 cannot be passed in; see the [GitLab CI section](../../README.md#gitlab-ci-example) of the main README.
- harbor-core can reach the discovery provider over https. With Harbor in the same cluster, the in-cluster service name works. With Harbor elsewhere, publish the discovery provider on a host Harbor can reach and set `jwt_issuer` to that URL.

## 1. Serving Certificate

Harbor accepts only https issuers (`issuer must use https`), so the discovery provider needs a certificate. This creates a throwaway CA and a certificate for the service names:

```bash
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout ca.key -out ca.crt -days 30 -subj /CN=spire-oidc-ca
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout tls.key -out tls.csr -subj /CN=spire-oidc.spire.svc.cluster.local
printf '%s\n' \
  'subjectAltName=DNS:spire-oidc.spire.svc.cluster.local,DNS:spire-oidc.spire.svc,DNS:spire-oidc' \
  'extendedKeyUsage=serverAuth' > ext.cnf
openssl x509 -req -in tls.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out tls.crt -days 30 -extfile ext.cnf

kubectl create namespace spire
kubectl -n spire create secret tls spire-oidc-tls --cert=tls.crt --key=tls.key
```

A certificate from a public CA works too, and then Harbor needs no `ca_bundle`.

## 2. Deploy SPIRE

```bash
kubectl apply -f examples/spire/spire.yaml
kubectl -n spire rollout status statefulset/spire-server
kubectl -n spire rollout status daemonset/spire-agent
```

`jwt_issuer` is set on both the server and the discovery provider, to the same value. If they differ, the server mints tokens whose `iss` does not match the issuer in the discovery document, and Harbor rejects them.

The agent uses `insecure_bootstrap = true` and the `k8s` workload attestor uses `skip_kubelet_verification = true`. Both keep the demo short. Use a trust bundle and a verified kubelet certificate in production.

## 3. Register The Workload

One entry for the node, one for the workload's ServiceAccount:

```bash
SS="kubectl -n spire exec spire-server-0 -c spire-server -- /opt/spire/bin/spire-server"

$SS entry create -node \
  -spiffeID spiffe://example.org/ns/spire/node \
  -selector k8s_psat:cluster:demo

$SS entry create \
  -parentID spiffe://example.org/ns/spire/node \
  -spiffeID spiffe://example.org/ns/demo/sa/harbor-client \
  -selector k8s:ns:demo -selector k8s:sa:harbor-client
```

## 4. Harbor

Variables as in [Harbor Setup](../kubernetes/README.md#harbor-setup):

```bash
H=harbor.example.com
AUD=harbor.example.com
A=(-u 'admin:<password>' -H "Content-Type: application/json")
```

Feature gate, once per Harbor:

```bash
curl -s "${A[@]}" -X PUT "https://$H/api/v2.0/configurations" \
  -d '{"enable_commercial_federated_robot_accounts":true}'
```

Check the issuer first. `validate` runs the discovery and JWKS fetch without saving anything:

```bash
BODY=$(jq -n --rawfile ca ca.crt --arg a "$AUD" \
  '{name:"spire",issuer:"https://spire-oidc.spire.svc.cluster.local",audience:$a,ca_bundle:$ca}')
echo "$BODY" | curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/validate" -d @-
```

A JWKS with one ES256 key comes back. Then create the issuer, a robot and a `sub` rule naming the SPIFFE ID:

```bash
echo "$BODY" | curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers" -d @-
TI=$(curl -s "${A[@]}" "https://$H/api/v2.0/trusted-issuers?q=name%3Dspire" | jq -r '.[0].id')

RB=$(curl -s "${A[@]}" -X POST "https://$H/api/v2.0/robots" \
  -d '{"name":"spire-harbor-client","level":"system","duration":-1,"trusted_issuer_id":'"$TI"',"permissions":[{"kind":"project","namespace":"<project>","access":[{"resource":"repository","action":"pull"},{"resource":"repository","action":"push"}]}]}' \
  | jq -r '.id // empty')

curl -s "${A[@]}" -X POST "https://$H/api/v2.0/trusted-issuers/$TI/claims" \
  -d '{"rules":[{"claim_path":"sub","value":"spiffe://example.org/ns/demo/sa/harbor-client","robot_id":'"$RB"'}]}'
```

Write the issuer exactly as the discovery document has it, with no trailing slash. `https://spire-oidc.spire.svc.cluster.local/` fails validation with an issuer mismatch.

SPIRE's discovery document has no `claims_supported`. Harbor then accepts any claim path, so the `sub` rule is stored.

## 5. Log In, Push, Pull

The workload asks its agent for a JWT-SVID with the Harbor audience and uses it as the password. The username is not checked:

```bash
kubectl -n demo exec harbor-client -- /opt/spire/bin/spire-agent api fetch jwt \
    -audience harbor.example.com -socketPath /run/spire/sockets/agent.sock -output json \
  | jq -r '.[0].svids[0].svid' \
  | docker login -u spiffe --password-stdin harbor.example.com

docker push harbor.example.com/<project>/<image>:<tag>
docker pull harbor.example.com/<project>/<image>:<tag>
```

In a real workload, the application or a sidecar such as [spiffe-helper](https://github.com/spiffe/spiffe-helper) fetches the JWT-SVID. The `-output json` form above keeps the token out of the terminal.

A JWT-SVID lives 5 minutes by default. Fetch a new one before each login.

## Token Claims

A JWT-SVID carries only these claims:

```json
{
  "aud": ["harbor.example.com"],
  "exp": 1796716941,
  "iat": 1796716641,
  "iss": "https://spire-oidc.spire.svc.cluster.local",
  "sub": "spiffe://example.org/ns/demo/sa/harbor-client"
}
```

The header is `{"alg":"ES256","kid":"<SPIRE JWT key id>","typ":"JWT"}`. `aud` is an array, which Harbor accepts.

`sub` is the only claim a rule can use, and rules match exactly. One robot maps to one SPIFFE ID. "Every workload in the trust domain" or "everything under `/ns/demo/`" cannot be expressed; a rule value with `*` is compared literally.

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `validate` returns `400 failed to fetch OpenID discovery document` | Harbor does not trust the serving certificate, or cannot reach the host | Set `ca_bundle` to the CA that signed the certificate; check DNS from harbor-core |
| `400 issuer must use https` | `http://` or `spiffe://` issuer | Serve the discovery provider over https |
| `400 issuer ... in the OpenID discovery document does not match the expected issuer` | Trailing slash, or `jwt_issuer` differs between server and discovery provider | Use the exact `issuer` of `/.well-known/openid-configuration`, and the same `jwt_issuer` on both |
| `docker login` returns `unauthorized: invalid username/password` | Wrong `-audience`, no rule for this SPIFFE ID, or the token expired | Fetch with the Trusted Issuer's audience; check the `sub` rule; fetch a new token |
| `spire-agent api fetch jwt` returns `no identity issued` | No registration entry matches the pod | Check the `k8s:ns` and `k8s:sa` selectors and the entry's `-parentID` |

Harbor gives the same `invalid username/password` for every rejected token. Decode the token payload and compare `iss`, `aud` and `sub` with the Trusted Issuer and its rules.

## Tested

On 2026-12-08 with SPIRE 1.16.0 (server, agent and OIDC Discovery Provider) on kind, and Harbor 2.16.1 in the same cluster with a system-level robot. The issuer was online with `ca_bundle`. `podman login`, push and pull worked, and the project audit log named the robot for both. A token with another audience, a token for another SPIFFE ID, a rule with `*` in the SPIFFE ID, and an expired token were all refused. The run used the same manifest with other names.

## Cleanup

```bash
kubectl delete -f examples/spire/spire.yaml
```

This removes both namespaces and the ClusterRoles. In Harbor, delete the robot first, then the Trusted Issuer.
