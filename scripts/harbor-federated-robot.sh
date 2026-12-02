#!/usr/bin/env bash
#
# Set up the Harbor side of a federated robot pull: a Trusted Issuer for a
# cluster's issuer URL, a robot account bound to it, and the
# claim rule that decides which service account token is allowed to become that
# robot.
#
# Needs Harbor 2.15.16, 2.16.1, 2.17.0 or newer, which check a Trusted Issuer
# through POST /trusted-issuers/validate and accept a per-issuer CA bundle. The
# audience is a field of the Trusted Issuer there, and iss and aud are not
# accepted as claim rules. An existing
# Trusted Issuer without an audience, left over from an upgrade, gets
# OIDC_AUDIENCE set on it.
#
# The robot it creates is project-level, so both
# enable_commercial_federated_robot_accounts and
# enable_project_federated_robot_accounts have to be on.
#
# This is the half that cannot be tested in a local cluster, so it is scripted
# for the cloud runs that use a real Harbor. Nothing here touches Kubernetes.
#
# Usage:
#   scripts/harbor-federated-robot.sh setup
#   scripts/harbor-federated-robot.sh status
#   scripts/harbor-federated-robot.sh teardown
#
# Environment, all required unless a default is shown:
#   HARBOR_URL        https://harbor.example.com
#   HARBOR_USER       a user that can administer the project
#   HARBOR_PASS       its password, read from the environment and never logged
#   HARBOR_PROJECT    the project the robot can pull from
#   OIDC_ISSUER       the cluster's issuer URL, exactly as the token's iss
#                     claim has it, trailing slash included
#   OIDC_DISCOVERY    optional; the discovery document URL, only when it is not
#                     at ${OIDC_ISSUER}/.well-known/openid-configuration, or
#                     when Harbor answers "openid_config_url is required for
#                     online validation"
#   OIDC_CA_FILE      optional; PEM file with the CA certificates of the
#                     issuer's HTTPS endpoints, for an issuer signed by a
#                     private CA. Harbor trusts only these for this issuer.
#   OIDC_AUDIENCE     default the HARBOR_URL host; the Trusted Issuer's
#                     audience, equal to the chart's registry.audience
#   SUBJECT           system:serviceaccount:<namespace>:<name>
#   IDP_NAME          default "${HARBOR_PROJECT}-issuer"
#   ROBOT_NAME        default "${HARBOR_PROJECT}-puller"
#
# Needs: curl, jq.

set -euo pipefail

need() { command -v "$1" >/dev/null 2>&1 || { echo "need $1" >&2; exit 1; }; }
need curl
need jq

red() { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }

require_env() {
  local missing=""
  for v in "$@"; do
    [ -n "${!v:-}" ] || missing="${missing} ${v}"
  done
  [ -z "${missing}" ] || { red "unset:${missing}"; exit 1; }
}

require_env HARBOR_URL HARBOR_USER HARBOR_PASS HARBOR_PROJECT

HARBOR_HOST="${HARBOR_URL#*://}"
HARBOR_HOST="${HARBOR_HOST%%/*}"
API="${HARBOR_URL%/}/api/v2.0"
OIDC_AUDIENCE="${OIDC_AUDIENCE:-${HARBOR_HOST}}"
IDP_NAME="${IDP_NAME:-${HARBOR_PROJECT}-issuer}"
ROBOT_NAME="${ROBOT_NAME:-${HARBOR_PROJECT}-puller}"

# Credentials go to curl over stdin rather than on the command line, so they do
# not show up in the process list of a shared machine or in a shell history.
api() {
  local method=$1 path=$2 body=${3:-}
  local args=(-sS -X "${method}" -H 'Accept: application/json')
  if [ -n "${body}" ]; then
    args+=(-H 'Content-Type: application/json' --data-binary "${body}")
  fi
  printf 'user = "%s:%s"\n' "${HARBOR_USER}" "${HARBOR_PASS}" \
    | curl "${args[@]}" -K - "${API}${path}"
}

api_code() {
  local method=$1 path=$2 body=${3:-}
  local args=(-sS -o /dev/null -w '%{http_code}' -X "${method}")
  if [ -n "${body}" ]; then
    args+=(-H 'Content-Type: application/json' --data-binary "${body}")
  fi
  printf 'user = "%s:%s"\n' "${HARBOR_USER}" "${HARBOR_PASS}" \
    | curl "${args[@]}" -K - "${API}${path}"
}

project_id() {
  api GET "/projects?name=${HARBOR_PROJECT}" \
    | jq -r --arg n "${HARBOR_PROJECT}" '.[] | select(.name == $n) | .project_id' \
    | head -1
}

# Every command works inside the project, so resolve it once and stop early
# when it does not exist.
require_project() {
  PROJECT_ID=$(project_id)
  [ -n "${PROJECT_ID}" ] || { red "project ${HARBOR_PROJECT} not found"; exit 1; }
}

# Without a query Harbor lists only system-level issuers and robots, and both
# of these belong to the project.
project_query() {
  echo "q=Level%3Dproject,ProjectID%3D${PROJECT_ID}&page_size=100"
}

idp_id() {
  api GET "/trusted-issuers?$(project_query)" \
    | jq -r --arg n "${IDP_NAME}" '.[]? | select(.name == $n) | .id' | head -1
}

# Harbor names a project robot "robot$<project>+<name>", so match on the suffix
# rather than on what was asked for.
robot_id() {
  api GET "/robots?$(project_query)" \
    | jq -r --arg n "+${ROBOT_NAME}" '.[]? | select(.name | endswith($n)) | .id' | head -1
}

cmd_setup() {
  require_env OIDC_ISSUER SUBJECT
  if [ -n "${OIDC_CA_FILE:-}" ] && ! { [ -f "${OIDC_CA_FILE}" ] && [ -r "${OIDC_CA_FILE}" ] && [ -s "${OIDC_CA_FILE}" ]; }; then
    red "OIDC_CA_FILE ${OIDC_CA_FILE} is not a readable, non-empty file"
    exit 1
  fi

  local pid="${PROJECT_ID}"
  echo "project:   ${HARBOR_PROJECT} (id ${pid})"

  local iid
  iid=$(idp_id)
  if [ -n "${iid}" ]; then
    # The lookup is by name only, so make sure it is the issuer asked for before
    # reusing it or writing to it.
    local existing aud have_iss
    existing=$(api GET "/trusted-issuers/${iid}")
    have_iss=$(echo "${existing}" | jq -r '.issuer // empty')
    if [ "${have_iss}" != "${OIDC_ISSUER}" ]; then
      red "issuer ${IDP_NAME} is for ${have_iss}, expected ${OIDC_ISSUER}; pick another IDP_NAME"
      exit 1
    fi
    # The audience is immutable once set, but an issuer created before Harbor
    # 2.15.12 has none and rejects every token until it is set once.
    aud=$(echo "${existing}" | jq -r '.audience // empty')
    if [ -z "${aud}" ]; then
      # Legacy aud claim rules cannot be deleted and are still compared with the
      # token, so one with another value would keep its robot from matching
      # after the audience is set for good. Stop before that happens.
      local stale
      stale=$(api GET "/trusted-issuers/${iid}/claims?claim_path=aud" \
        | jq -r --arg a "${OIDC_AUDIENCE}" '[.[]? | select(.value != $a) | "\(.value) (robot \(.robot_id))"] | join(", ")')
      if [ -n "${stale}" ]; then
        red "issuer ${IDP_NAME} has aud claim rules for another audience: ${stale}"
        echo "set OIDC_AUDIENCE to that audience, or recreate the issuer and its robots" >&2
        exit 1
      fi
      local code
      code=$(api_code PUT "/trusted-issuers/${iid}" \
        "$(jq -nc --arg a "${OIDC_AUDIENCE}" '{audience: $a}')")
      case "${code}" in
        2*) green "issuer:    ${IDP_NAME} (id ${iid}, audience ${OIDC_AUDIENCE} set)" ;;
        *)  red "setting the audience on ${IDP_NAME} failed (HTTP ${code})"; exit 1 ;;
      esac
    elif [ "${aud}" != "${OIDC_AUDIENCE}" ]; then
      red "issuer ${IDP_NAME} has audience ${aud}, expected ${OIDC_AUDIENCE}; the audience cannot be changed"
      exit 1
    else
      echo "issuer:    ${IDP_NAME} (id ${iid}, already there)"
    fi
  else
    local issuer_body
    issuer_body=$(jq -nc \
      --arg name "${IDP_NAME}" \
      --arg iss "${OIDC_ISSUER}" \
      --arg disc "${OIDC_DISCOVERY:-}" \
      --arg aud "${OIDC_AUDIENCE}" \
      --rawfile ca "${OIDC_CA_FILE:-/dev/null}" \
      --argjson pid "${pid}" \
      '{name: $name, issuer: $iss, offline_validation: false,
        audience: $aud, project_id: $pid}
       + (if $disc != "" then {openid_config_url: $disc} else {} end)
       + (if $ca != "" then {ca_bundle: $ca} else {} end)')

    # Harbor fetches the discovery document and the keys itself, from wherever
    # Harbor runs, so reaching them from here proves nothing. The validate call
    # runs every check of the create without saving: a firewall, an egress
    # policy, an untrusted CA or an issuer mismatch fails here with Harbor's
    # own message rather than later as a token that will not validate.
    echo "checking Harbor can reach ${OIDC_ISSUER}"
    local checked derived
    checked=$(api POST "/trusted-issuers/validate" "${issuer_body}")
    derived=$(echo "${checked}" | jq -r '.issuer // empty' 2>/dev/null || true)
    if [ "${derived}" != "${OIDC_ISSUER}" ]; then
      red "Harbor rejected the issuer"
      echo "${checked}" >&2
      exit 1
    fi
    green "reachable, issuer ${derived}"

    local created
    created=$(api POST "/trusted-issuers" "${issuer_body}")
    iid=$(echo "${created}" | jq -r '.id // empty' 2>/dev/null || true)
    [ -n "${iid}" ] || { red "creating the trusted issuer failed"; echo "${created}" >&2; exit 1; }
    green "issuer:    ${IDP_NAME} (id ${iid}, created)"
  fi

  local rid
  rid=$(robot_id)
  if [ -n "${rid}" ]; then
    echo "robot:     ${ROBOT_NAME} (id ${rid}, already there)"
  else
    # A federated robot has no usable secret: it is the token that authenticates
    # it. The secret the create call returns is therefore deliberately dropped.
    api POST "/robots" "$(jq -nc \
      --arg name "${ROBOT_NAME}" \
      --arg ns "${HARBOR_PROJECT}" \
      --argjson iid "${iid}" \
      '{name: $name, level: "project", duration: -1, trusted_issuer_id: $iid,
        permissions: [{kind: "project", namespace: $ns,
                       access: [{resource: "repository", action: "pull"},
                                {resource: "repository", action: "list"}]}]}')" \
      >/dev/null
    rid=$(robot_id)
    [ -n "${rid}" ] || { red "creating the robot failed"; exit 1; }
    green "robot:     ${ROBOT_NAME} (id ${rid}, created)"
  fi

  # The claim rule is the authorization decision. Without a sub rule any token
  # this issuer signs would become the robot, which is every service account in
  # the cluster. iss and aud are matched by the Trusted Issuer itself; Harbor
  # rejects them as claim rules.
  local rules
  rules=$(jq -nc \
    --arg sub "${SUBJECT}" \
    --argjson rid "${rid}" \
    '{rules: [{claim_path: "sub", value: $sub, robot_id: $rid}]}')

  local code
  code=$(api_code POST "/trusted-issuers/${iid}/claims" "${rules}")
  case "${code}" in
    2*) green "claims:    sub bound to robot ${rid}" ;;
    409) echo "claims:    already there (HTTP 409)" ;;
    *)  red "adding the claim rule failed (HTTP ${code})"
        api GET "/trusted-issuers/${iid}/claims" >&2 || true
        exit 1 ;;
  esac

  echo
  echo "a pod using ${SUBJECT} can now pull from ${HARBOR_HOST}/${HARBOR_PROJECT}"
  echo "with no imagePullSecret, as long as the provider asks for audience ${OIDC_AUDIENCE}"
}

cmd_status() {
  echo "=== trusted issuers ==="
  api GET "/trusted-issuers?$(project_query)" | jq '[.[]? | {id, name, issuer, audience, project_id}]'
  local iid
  iid=$(idp_id)
  if [ -n "${iid}" ]; then
    echo "=== claim rules on ${IDP_NAME} ==="
    api GET "/trusted-issuers/${iid}/claims" | jq '[.[]? | {claim_path, value, robot_id}]'
  fi
  echo "=== robots ==="
  api GET "/robots?$(project_query)" | jq '[.[]? | {id, name, level, trusted_issuer_id, disable}]'
}

# Order matters: the robot references the issuer, so it goes first.
cmd_teardown() {
  local rid iid
  rid=$(robot_id)
  if [ -n "${rid}" ]; then
    echo "deleting robot ${rid} ($(api_code DELETE "/robots/${rid}"))"
  else
    echo "no robot named ${ROBOT_NAME}"
  fi
  iid=$(idp_id)
  if [ -n "${iid}" ]; then
    echo "deleting trusted issuer ${iid} ($(api_code DELETE "/trusted-issuers/${iid}"))"
  else
    echo "no trusted issuer named ${IDP_NAME}"
  fi
}

case "${1:-}" in
  setup)    require_project; cmd_setup ;;
  status)   require_project; cmd_status ;;
  teardown) require_project; cmd_teardown ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//;$d' >&2; exit 1 ;;
esac
