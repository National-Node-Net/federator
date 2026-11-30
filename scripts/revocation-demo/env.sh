# SPDX-License-Identifier: Apache-2.0
# © Crown Copyright 2026. This work has been developed by the National Digital Twin Programme
# and is legally attributed to the UK's Department for Business, Innovation, Science and Trade (BIST) as the governing entity.

# Settings and helpers for the local revocation demo. Sourced by demo.sh; nothing runs when it is loaded.
# Every setting can be overridden with an environment variable of the same name (see REFERENCE.md).

is_windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0;; *) return 1;; esac; }
# On Windows (Git Bash) paths are passed as C:/... so that java and docker get them unchanged.
native_path() { if is_windows; then (cd "$1" 2>/dev/null && pwd -W); else (cd "$1" 2>/dev/null && pwd); fi; }

KIT="$(native_path "$(dirname "${BASH_SOURCE[0]}")")"
RUN="$KIT/run"                                   # created by "setup", removed by "teardown"

# Repositories and builds
FED="${FED:-$(native_path "$KIT/../..")}"
MN_REPO="${MN_REPO:-$(native_path "$FED/../management-node" || echo "$FED/../management-node")}"
FED_JARS="${FED_JARS:-$FED/target}"
MN_JARS="${MN_JARS:-$MN_REPO/target}"
if [ -z "${JAVA:-}" ]; then if [ -n "${JAVA_HOME:-}" ]; then JAVA="$JAVA_HOME/bin/java"; else JAVA=java; fi; fi

# Local development certificates, as created by the Management Node README ("Certificates")
ROOT_CA_CERT="${ROOT_CA_CERT:-$MN_REPO/docker/rootCA.crt}"
ROOT_CA_KEY="${ROOT_CA_KEY:-$MN_REPO/docker/rootCA.key}"
ROOT_CA_KEY_PASSWORD="${ROOT_CA_KEY_PASSWORD:-changeit}"
DEV_CLIENT_P12="${DEV_CLIENT_P12:-$FED/client.p12}"              # signed by the root CA; used only for the Keycloak admin API
DEV_CLIENT_P12_PASSWORD="${DEV_CLIENT_P12_PASSWORD:-changeit}"
TRUSTSTORE="${TRUSTSTORE:-$FED/truststore.jks}"                  # must contain the root CA
TRUSTSTORE_PASSWORD="${TRUSTSTORE_PASSWORD:-changeit}"
CERTPASSWORD="${CERTPASSWORD:-changeit}"                         # Management Node keystore.jks and truststore
KEYCLOAK_ENV="${KEYCLOAK_ENV:-$MN_REPO/docker/keycloak/.env}"

# Containers, ports and topics
KEYCLOAK_CONTAINER="${KEYCLOAK_CONTAINER:-keycloak}"
KEYCLOAK_DB_CONTAINER="${KEYCLOAK_DB_CONTAINER:-keycloak-postgres-1}"
KC="https://localhost:8443"
KCA="$KC/admin/realms/mng-node"
VAULT_CONTAINER=vault-federator-demo
VAULT_PORT="${VAULT_PORT:-8211}"
SRC_TOPIC=e2e.revocation
TARGET_TOPIC=E2EPRODUCER-e2e.revocation          # the consumer prefixes the producer name
TTL="${REVOCATION_TTL:-30}"                      # revocation.cache.ttl.seconds of both federators

env_value() { grep "^$1=" "$KEYCLOAK_ENV" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '\r"'; }

# mTLS HTTP call with the local dev client certificate (the local Keycloak requires one on every request)
mtls() { KS="$DEV_CLIENT_P12" KS_PASS="$DEV_CLIENT_P12_PASSWORD" "$JAVA" "$KIT/Mtls.java" "$@"; }

# Keycloak admin token; the admin user and password come from management-node/docker/keycloak/.env
kc_token() {
  mtls POST "$KC/realms/master/protocol/openid-connect/token" \
    "@form:grant_type=password&client_id=admin-cli&username=$(env_value KEYCLOAK_ADMIN)&password=$(env_value KEYCLOAK_ADMIN_PASSWORD)" \
    2>/dev/null | tail -n +2 | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p'
}

# kc METHOD PATH [json-file] : Keycloak admin REST call relative to the mng-node realm
kc() {
  local m="$1" path="$2"; shift 2
  local t; t=$(kc_token)
  if [ $# -gt 0 ]; then mtls "$m" "$KCA$path" "@file:$1" "Authorization: Bearer $t" "Content-Type: application/json";
  else mtls "$m" "$KCA$path" "Authorization: Bearer $t"; fi
}

vault_root() { docker exec -i -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN="$(cat "$RUN/vault-root-token")" "$VAULT_CONTAINER" vault "$@"; }
psql_mn() { docker exec -i "$KEYCLOAK_DB_CONTAINER" sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q "$@"' -- "$@"; }
