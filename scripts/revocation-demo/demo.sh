#!/usr/bin/env bash

# SPDX-License-Identifier: Apache-2.0
# © Crown Copyright 2026. This work has been developed by the National Digital Twin Programme
# and is legally attributed to the UK's Department for Business, Innovation, Science and Trade (BIST) as the governing entity.

# Local demo of certificate revocation: Management Node (OCSP responder) with a producer and a consumer federator.
# Usage: ./demo.sh help. See README.md for the walkthrough and REFERENCE.md for what each command does.

set -Eeuo pipefail
trap 'printf "\033[31mStopped: line %s failed: %s\033[0m\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
. "$(dirname "$0")/env.sh"
export MSYS_NO_PATHCONV=1   # Git Bash: keeps "/CN=..." and container paths as they are

say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
ok()  { printf '  \033[32mOK\033[0m    %s\n' "$*"; }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; }
die() { printf '\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
now() { local ms; ms=$(date +%3N 2>/dev/null || true); case "$ms" in ''|*N*) date +%H:%M:%S;; *) date +%H:%M:%S.%3N;; esac; }

serial_hex()   { openssl x509 -in "$1" -noout -serial | cut -d= -f2 | tr 'A-F' 'a-f' | sed 's/^0*//'; }
serial_colon() { openssl x509 -in "$1" -noout -serial | cut -d= -f2 | sed 's/../&:/g; s/:$//' | tr 'A-F' 'a-f'; }
jar_of()       { ls "$1"/"$2"-*.jar 2>/dev/null | grep -v -E 'original|sources|javadoc' | head -1 || true; }
listening()    { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
inspect()      { local s; s=$(docker inspect -f "$2" "$1" 2>/dev/null) || s=""; s=$(printf '%s' "$s" | tr -d '\r\n'); echo "${s:-missing}"; }
state()        { inspect "$1" '{{.State.Status}}'; }
health()       { inspect "$1" '{{if .State.Health}}{{.State.Health.Status}}{{end}}'; }
need_setup()   { [ -f "$RUN/vault-root-token" ] || die "Run ./demo.sh setup first."; }
offset()       { docker exec "$1" kafka-run-class kafka.tools.GetOffsetShell --bootstrap-server "localhost:$2" --topic "$3" 2>/dev/null | awk -F: '{s+=$3} END {print s+0}'; }

# stop_matching PROGRAM PATTERN... : stops the PROGRAM (java, docker) processes whose command line contains every
# pattern; prints their ids
stop_matching() {
  local program="$1" p; shift
  if is_windows; then
    local filter=""
    for p in "$@"; do filter="$filter -and \$_.CommandLine -like '*$p*'"; done
    powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"name='$program.exe'\" | Where-Object { \$true ${filter} } | ForEach-Object { Stop-Process -Id \$_.ProcessId -Force -Confirm:\$false; \$_.ProcessId }" | tr -d '\r'
  else
    pgrep -x "$program" | while read -r pid; do
      local cmdline; cmdline=$(ps -o args= -p "$pid" 2>/dev/null || true)
      for p in "$@"; do case "$cmdline" in *"$p"*) ;; *) continue 2;; esac; done
      kill "$pid" && echo "$pid"
    done
  fi
}

# --- checks -----------------------------------------------------------------------------------------------------------

cmd_check() {
  local failed=0 c s f j p
  docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker first."
  say "Containers"
  for c in kafka-src kafka-target redis; do
    s=$(state "$c"); if [ "$s" = running ]; then ok "$c"; else bad "$c is $s (docker/docker-grpc-resources/docker-compose-shared.yml)"; failed=1; fi
  done
  for c in "$KEYCLOAK_CONTAINER" "$KEYCLOAK_DB_CONTAINER"; do
    s=$(state "$c"); if [ "$s" = missing ]; then bad "$c is missing (management-node/docker/keycloak)"; failed=1; else ok "$c ($s, setup starts it if needed)"; fi
  done
  say "Builds"
  for j in "$FED_JARS|federator-server" "$FED_JARS|federator-client" "$MN_JARS|management-node"; do
    f=$(jar_of "${j%%|*}" "${j#*|}"); if [ -n "$f" ]; then ok "$f"; else bad "no ${j#*|} jar in ${j%%|*}: build it first"; failed=1; fi
  done
  say "Local files"
  for f in "$DEV_CLIENT_P12" "$TRUSTSTORE" "$ROOT_CA_KEY" "$ROOT_CA_CERT" "$KEYCLOAK_ENV" \
           "$FED/src/configs/server.properties" "$FED/src/configs/client.properties" "$MN_REPO/docker/vault/policies/mgmt-node-pki.hcl"; do
    if [ -f "$f" ]; then ok "$f"; else bad "missing $f"; failed=1; fi
  done
  if [ -f "$ROOT_CA_KEY" ]; then
    if openssl rsa -in "$ROOT_CA_KEY" -passin "pass:$ROOT_CA_KEY_PASSWORD" -noout 2>/dev/null; then ok "root CA key opens with ROOT_CA_KEY_PASSWORD"
    else bad "root CA key does not open with ROOT_CA_KEY_PASSWORD"; failed=1; fi
  fi
  if [ -f "$KEYCLOAK_ENV" ]; then
    for c in KEYCLOAK_ADMIN KEYCLOAK_ADMIN_PASSWORD POSTGRES_PASSWORD; do
      if [ -n "$(env_value "$c")" ]; then ok "$c set in $(basename "$KEYCLOAK_ENV")"; else bad "$c missing in $KEYCLOAK_ENV"; failed=1; fi
    done
  fi
  say "Ports"
  for p in 8089:producer 8090:"Management Node" 9464:"producer metrics" 9465:"consumer metrics"; do
    if listening "${p%%:*}"; then bad "port ${p%%:*} (${p#*:}) is already in use"; failed=1; else ok "port ${p%%:*} free"; fi
  done
  if docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -v "^$VAULT_CONTAINER " | grep -q "127.0.0.1:$VAULT_PORT->"; then
    bad "port $VAULT_PORT is used by another container (set VAULT_PORT)"; failed=1
  else ok "port $VAULT_PORT free for the test Vault"; fi
  say "Tools"
  for c in docker openssl curl; do if command -v "$c" >/dev/null; then ok "$c"; else bad "$c not on PATH"; failed=1; fi; done
  if "$JAVA" -version >/dev/null 2>&1; then ok "java: $JAVA"; else bad "java not found (set JAVA_HOME or JAVA)"; failed=1; fi
  [ "$failed" = 0 ] && say "Ready." || die "Fix the items marked FAIL first."
}

# --- setup ------------------------------------------------------------------------------------------------------------

ensure_keycloak() {
  if [ "$(state "$KEYCLOAK_DB_CONTAINER")" != running ]; then
    say "Starting $KEYCLOAK_DB_CONTAINER and restarting Keycloak"
    docker start "$KEYCLOAK_DB_CONTAINER" >/dev/null; docker restart "$KEYCLOAK_CONTAINER" >/dev/null
  fi
  say "Waiting for Keycloak"
  local i
  for i in $(seq 1 90); do [ "$(health "$KEYCLOAK_CONTAINER")" = healthy ] && break; sleep 2; done
  [ "$(health "$KEYCLOAK_CONTAINER")" = healthy ] || die "Keycloak is not healthy after 3 minutes (docker logs $KEYCLOAK_CONTAINER)."
  for i in $(seq 1 15); do [ -n "$(kc_token)" ] && { ok "Keycloak ready"; return; }; sleep 2; done
  die "No Keycloak admin token: check DEV_CLIENT_P12, DEV_CLIENT_P12_PASSWORD and KEYCLOAK_ADMIN* in $KEYCLOAK_ENV."
}

remove_kc_clients() {
  local c id
  for c in E2E_PRODUCER E2E_CONSUMER; do
    id=$(kc GET "/clients?clientId=$c" | tail -n +2 | sed -n 's/^\[{"id":"\([^"]*\)".*/\1/p')
    if [ -n "$id" ]; then kc DELETE "/clients/$id" >/dev/null; ok "Keycloak client $c removed"; fi
  done
}

remove_mn_data() { psql_mn < "$KIT/mn-teardown.sql" && ok "Management Node demo rows removed"; }

clear_redis() {
  local p
  for p in 'federator-e2e-server:*' 'federator-e2e-client:*'; do
    docker exec redis sh -c "redis-cli --scan --pattern '$p' | xargs -r redis-cli del" >/dev/null
  done
}

start_vault() {
  say "Starting the test Vault ($VAULT_CONTAINER on 127.0.0.1:$VAULT_PORT)"
  docker rm -f "$VAULT_CONTAINER" >/dev/null 2>&1 || true
  openssl rand -hex 16 > "$RUN/vault-root-token"
  docker run -d --name "$VAULT_CONTAINER" -p "127.0.0.1:$VAULT_PORT:8200" --cap-add IPC_LOCK \
    -e VAULT_DEV_ROOT_TOKEN_ID="$(cat "$RUN/vault-root-token")" -e VAULT_DEV_LISTEN_ADDRESS=0.0.0.0:8200 hashicorp/vault:1.16 >/dev/null
  local i
  for i in $(seq 1 45); do
    curl -s -m 2 "http://127.0.0.1:$VAULT_PORT/v1/sys/health" >/dev/null && break   # not "-o /dev/null": MSYS_NO_PATHCONV
    [ "$i" = 45 ] && die "The test Vault did not start within 90 s (docker logs $VAULT_CONTAINER)."
    sleep 2
  done

  # Configured like the Management Node README, with the local development root CA as the issuing CA: the local
  # Keycloak trusts that CA, so the federators can use Vault certificates for Keycloak, the Management Node and gRPC.
  vault_root secrets enable -path=pki-int pki >/dev/null
  vault_root secrets tune -max-lease-ttl=87600h pki-int >/dev/null
  local bundle
  bundle="$(openssl rsa -in "$ROOT_CA_KEY" -passin "pass:$ROOT_CA_KEY_PASSWORD" 2>/dev/null && cat "$ROOT_CA_CERT")"
  vault_root write pki-int/config/ca pem_bundle="$bundle" >/dev/null 2>&1   # hides a harmless CRL rebuild warning
  vault_root write pki-int/config/urls issuing_certificates="http://localhost:$VAULT_PORT/v1/pki-int/ca" \
    crl_distribution_points="http://localhost:$VAULT_PORT/v1/pki-int/crl" >/dev/null
  vault_root write pki-int/roles/default-role allow_any_name=true allow_subdomains=true max_ttl=8760h key_type=any \
    allow_ip_sans=true allow_glob_domains=true server_flag=true client_flag=true \
    allowed_other_sans="1.3.6.1.4.1.32473.1.1;utf8:*" >/dev/null
  vault_root policy write mgmt-node-pki - < "$MN_REPO/docker/vault/policies/mgmt-node-pki.hcl" >/dev/null
  vault_root auth enable approle >/dev/null
  vault_root write auth/approle/role/management-node token_policies=mgmt-node-pki token_no_default_policy=true \
    token_type=service token_ttl=15m token_max_ttl=4h secret_id_num_uses=0 >/dev/null
  vault_root read -field=role_id auth/approle/role/management-node/role-id > "$RUN/vault-role-id"
  vault_root write -f -field=secret_id auth/approle/role/management-node/secret-id > "$RUN/vault-secret-id"
  vault_root read -field=certificate pki-int/cert/ca > "$RUN/certs/ca.pem"
  ok "Vault ready, CA $(openssl x509 -in "$RUN/certs/ca.pem" -noout -subject | sed 's/^subject=//')"
}

# issue NAME CN [alt_names] [ip_sans] : EC key, CSR signed by pki-int/default-role, PKCS12 with password changeit
issue() {
  local name="$1" cn="$2" alt="${3:-}" ips="${4:-}" c="$RUN/certs"
  openssl ecparam -name prime256v1 -genkey -noout -out "$c/$name.key" 2>/dev/null
  openssl req -new -key "$c/$name.key" -subj "/CN=$cn" -out "$c/$name.csr" 2>/dev/null
  vault_root write -field=certificate pki-int/sign/default-role csr=- common_name="$cn" \
    ${alt:+alt_names="$alt"} ${ips:+ip_sans="$ips"} ttl=72h < "$c/$name.csr" > "$c/$name.pem"
  openssl pkcs12 -export -name "$name" -inkey "$c/$name.key" -in "$c/$name.pem" -certfile "$c/ca.pem" \
    -out "$c/$name.p12" -passout pass:changeit 2>/dev/null
  ok "$(printf '%-24s CN=%-28s serial=%s' "$name" "$cn" "$(serial_hex "$c/$name.pem")")"
}

create_kc_clients() {
  say "Creating Keycloak clients E2E_PRODUCER and E2E_CONSUMER"
  local roles="management-node-access access_producer_configurations access_consumer_configurations check_certificate_status"
  local mn r rep json="[" entry id dn aud mapper uuid sa
  mn=$(kc GET "/clients?clientId=management-node" | tail -n +2 | grep -o '"id":"[^"]*"' | head -1 | cut -d'"' -f4)
  [ -n "$mn" ] || die "No management-node client in the mng-node realm."
  for r in $roles; do rep=$(kc GET "/clients/$mn/roles/$r" | tail -n +2); json="$json$rep,"; done
  echo "${json%,}]" > "$RUN/kc/roles.json"
  # the consumer token must carry the producer's client id as audience (the producer checks it)
  for entry in "E2E_PRODUCER:CN=e2e-producer.local:" "E2E_CONSUMER:CN=e2e-consumer.local:E2E_PRODUCER"; do
    IFS=: read -r id dn aud <<< "$entry"
    mapper=""
    [ -n "$aud" ] && mapper=',"protocolMappers":[{"name":"audience-'"$aud"'","protocol":"openid-connect","protocolMapper":"oidc-audience-mapper","config":{"included.client.audience":"'"$aud"'","access.token.claim":"true","id.token.claim":"false","introspection.token.claim":"true"}}]'
    cat > "$RUN/kc/$id.json" <<EOF
{"clientId":"$id","enabled":true,"protocol":"openid-connect","publicClient":false,"serviceAccountsEnabled":true,
 "standardFlowEnabled":false,"directAccessGrantsEnabled":false,"clientAuthenticatorType":"client-x509",
 "attributes":{"x509.subjectdn":"$dn","x509.allow.regex.pattern.comparison":"false"}$mapper}
EOF
    kc POST "/clients" "$RUN/kc/$id.json" >/dev/null
    uuid=$(kc GET "/clients?clientId=$id" | tail -n +2 | grep -o '"id":"[^"]*"' | head -1 | cut -d'"' -f4)
    [ -n "$uuid" ] || die "Keycloak client $id was not created."
    sa=$(kc GET "/clients/$uuid/service-account-user" | tail -n +2 | grep -o '"id":"[^"]*"' | head -1 | cut -d'"' -f4)
    kc POST "/users/$sa/role-mappings/clients/$mn" "$RUN/kc/roles.json" >/dev/null
    ok "$id ($dn)"
  done
}

write_properties() {
  # The repository's src/configs files plus appended overrides (the last value of a key wins).
  local c="$RUN/certs"
  idp() { printf '%s\n' "idp.mtls.enabled=true" "idp.client.id=$1" "idp.keystore.path=$2" "idp.keystore.password=changeit" \
    "idp.truststore.path=$TRUSTSTORE" "idp.truststore.password=$TRUSTSTORE_PASSWORD" \
    "idp.token.url=https://localhost:8443/realms/mng-node/protocol/openid-connect/token" \
    "idp.jwks.url=https://localhost:8443/realms/mng-node/protocol/openid-connect/certs"; }
  revocation() { printf '%s\n' "revocation.enforcement.enabled=true" "revocation.enforcement.failClosed=true" \
    "revocation.ocsp.requireSignerEku=false" "revocation.cache.type=memory" "revocation.cache.ttl.seconds=$TTL"; }
  { cat "$FED/src/configs/server.properties"; echo; echo "# ---- demo overrides ----"
    printf '%s\n' "server.port=8089" "server.mtlsEnabled=true" "server.p12FilePath=$c/producer-grpc.p12" "server.p12Password=changeit" \
      "server.truststoreFilePath=$TRUSTSTORE" "server.truststorePassword=$TRUSTSTORE_PASSWORD" "common.configuration="
    idp E2E_PRODUCER "$c/producer-id.p12"
    printf '%s\n' "management.node.base.url=https://localhost:8090" "kafka.bootstrapServers=localhost:19093" "filter.shareAll=true" \
      "policy.enforcement.enabled=false" "redis.host=localhost" "redis.port=6380" "redis.tls.enabled=false" "redis.prefix=federator-e2e-server"
    revocation; printf '%s\n' "metrics.enabled=true" "metrics.port=9464"
  } > "$RUN/producer.properties"
  { cat "$FED/src/configs/client.properties"; echo; echo "# ---- demo overrides ----"
    printf '%s\n' "client.p12FilePath=$c/consumer-grpc.p12" "client.p12Password=changeit" "client.truststoreFilePath=$TRUSTSTORE" \
      "client.truststorePassword=$TRUSTSTORE_PASSWORD" "client.tlsEnabled=true" "common.configuration="
    idp E2E_CONSUMER "$c/consumer-id.p12"
    printf '%s\n' "management.node.base.url=https://localhost:8090" "kafka.bootstrapServers=localhost:29093" "redis.host=localhost" \
      "redis.port=6380" "redis.tls.enabled=false" "redis.prefix=federator-e2e-client" "jobs.dashboard.enabled=false" \
      "management.node.cache.ttl.seconds=30"
    revocation; printf '%s\n' "metrics.enabled=true" "metrics.port=9465"
  } > "$RUN/consumer.properties"
  ok "run/producer.properties and run/consumer.properties"
}

cmd_setup() {
  ensure_keycloak
  say "Removing leftovers of an earlier run"
  remove_kc_clients; remove_mn_data
  rm -rf "$RUN"; mkdir -p "$RUN/certs" "$RUN/kc" "$RUN/logs"
  start_vault
  say "Issuing certificates from the test Vault"
  issue producer-id   e2e-producer.local                # producer identity: Keycloak and Management Node
  issue consumer-id   e2e-consumer.local                # consumer identity: Keycloak and Management Node
  issue producer-grpc localhost localhost 127.0.0.1     # producer gRPC server certificate
  issue consumer-grpc e2e-consumer-grpc.local           # consumer gRPC client certificate
  create_kc_clients
  say "Inserting Management Node demo data"
  psql_mn -v producer_serial="$(serial_hex "$RUN/certs/producer-id.pem")" -v consumer_serial="$(serial_hex "$RUN/certs/consumer-id.pem")" \
    < "$KIT/mn-data.sql"
  say "Writing federator properties"
  write_properties
  say "Preparing Kafka and Redis"
  docker exec kafka-src kafka-topics --bootstrap-server localhost:19093 --create --if-not-exists --topic "$SRC_TOPIC" \
    --partitions 1 --replication-factor 1 >/dev/null 2>&1
  clear_redis
  ok "topic $SRC_TOPIC on kafka-src, Redis keys cleared"
  say "Setup done. Next: ./demo.sh mn, then feed, producer and consumer, each in its own terminal."
}

# --- long-running commands (one terminal each) ------------------------------------------------------------------------

cmd_mn() {
  need_setup
  local jar; jar=$(jar_of "$MN_JARS" management-node); [ -n "$jar" ] || die "No Management Node jar in $MN_JARS."
  say "Management Node on https://localhost:8090 (Ctrl+C or ./demo.sh stop-mn stops it). Log: run/logs/mn.log"
  cd "$MN_REPO"
  POSTGRES_PASSWORD="$(env_value POSTGRES_PASSWORD)" CERTPASSWORD="$CERTPASSWORD" \
  VAULT_ADDR="http://localhost:$VAULT_PORT" VAULT_AUTHENTICATION=approle \
  VAULT_ROLE_ID="$(cat "$RUN/vault-role-id")" VAULT_SECRET_ID="$(cat "$RUN/vault-secret-id")" \
  OPA_ENABLED=false REVOCATION_ENFORCEMENT_ENABLED=true \
    "$JAVA" -Dspring.profiles.active=local -jar "$jar" 2>&1 | tee -a "$RUN/logs/mn.log"
}

cmd_feed() {
  need_setup
  say "Writing one message per second to $SRC_TOPIC on kafka-src (Ctrl+C stops)"
  local i=0
  while true; do
    i=$((i + 1))
    printf 'Security-Label:nationality=GBR,Content-Type:application/n-triples\t<http://e2e.local/msg#%d> <http://e2e.local/p#seq> "%d" .\n' "$i" "$i"
    if [ $((i % 10)) -eq 0 ]; then echo "$(now) sent $i messages" >&2; fi
    sleep 1
  done | docker exec -i kafka-src kafka-console-producer --bootstrap-server localhost:19093 --topic "$SRC_TOPIC" \
    --property parse.headers=true --property headers.delimiter=$'\t' --property headers.separator=, \
    --property headers.key.separator=: > /dev/null 2>&1
}

run_federator() { # kind name properties-variable
  need_setup
  local jar; jar=$(jar_of "$FED_JARS" "federator-$1"); [ -n "$jar" ] || die "No federator-$1 jar in $FED_JARS."
  say "$2 federator (Ctrl+C stops it). Log: run/logs/$2.log"
  cd "$FED"
  env "$3=$RUN/$2.properties" "$JAVA" -jar "$jar" 2>&1 | tee -a "$RUN/logs/$2.log"
}
cmd_producer() { run_federator server producer FEDERATOR_SERVER_PROPERTIES; }
cmd_consumer() { run_federator client consumer FEDERATOR_CLIENT_PROPERTIES; }

cmd_count() { printf '%s  source=%s  target=%s\n' "$(now)" "$(offset kafka-src 19093 "$SRC_TOPIC")" "$(offset kafka-target 29093 "$TARGET_TOPIC")"; }
cmd_watch() { say "Messages in the source and target topics (Ctrl+C stops)"; while true; do cmd_count; sleep 2; done; }

# --- test steps -------------------------------------------------------------------------------------------------------

grpc_cert() { # producer|consumer -> the gRPC certificate (pem) that federator is configured with
  local key; [ "$1" = producer ] && key=server.p12FilePath || key=client.p12FilePath
  grep "^$key=" "$RUN/$1.properties" | tail -1 | cut -d= -f2- | sed 's/\.p12$/.pem/'
}

cmd_revoke() {
  need_setup
  local who="${1:-}" pem ser
  case "$who" in producer|consumer) ;; *) die "Usage: ./demo.sh revoke consumer|producer";; esac
  pem=$(grpc_cert "$who"); ser=$(serial_colon "$pem")
  echo "target topic before: $(offset kafka-target 29093 "$TARGET_TOPIC") messages"
  echo "$(now) $who $ser" > "$RUN/revoked-at"
  vault_root write pki-int/revoke serial_number="$ser" 2>/dev/null | grep -E '^state|revocation_time_rfc3339'
  say "Revoked the $who gRPC certificate at $(cut -d' ' -f1 "$RUN/revoked-at")"
  if [ "$who" = consumer ]; then echo "Expect: the producer closes the consumer's stream within ~${TTL}s and rejects its reconnects."
  else echo "Expect: the consumer closes the stream within ~${TTL}s, the job fails with PRODUCER_CERTIFICATE_REVOKED, the next run is rejected at the handshake."; fi
}

cmd_renew() {
  need_setup
  local who="${1:-}" n t
  case "$who" in producer|consumer) ;; *) die "Usage: ./demo.sh renew consumer|producer";; esac
  t=$(date +%H%M%S); n="$who-grpc-$t"
  say "Issuing a new $who gRPC certificate"
  if [ "$who" = producer ]; then issue "$n" localhost localhost 127.0.0.1; echo "server.p12FilePath=$RUN/certs/$n.p12" >> "$RUN/producer.properties"
  else issue "$n" "e2e-consumer-grpc-$t.local"; echo "client.p12FilePath=$RUN/certs/$n.p12" >> "$RUN/consumer.properties"; fi
  say "Restart the $who: Ctrl+C in its terminal, then ./demo.sh $who"
}

cmd_stop_mn() {
  need_setup
  local out
  out=$(stop_matching java "-Dspring.profiles.active=local" "management-node-" ".jar")
  [ -n "$out" ] || die "No running Management Node started with the local profile."
  now > "$RUN/mn-stopped-at"
  say "Management Node stopped (process $(echo $out)) at $(cat "$RUN/mn-stopped-at")"
  echo "Expect: with the next re-check (within ~${TTL}s) both federators close the stream as fail-closed (UNAVAILABLE)."
}

cmd_events() {
  need_setup
  [ -f "$RUN/revoked-at" ] && echo "last revocation:  $(cut -d' ' -f1,2 "$RUN/revoked-at")"
  [ -f "$RUN/mn-stopped-at" ] && echo "MN stopped at:    $(cat "$RUN/mn-stopped-at")"
  local f
  for f in producer consumer; do
    say "$f: revocation decisions other than allow, and failed jobs"
    grep -h -E 'event=revocation\.(decision|job)' "$RUN/logs/$f.log" 2>/dev/null | grep -v 'result=allow' \
      | sed -E 's/peer_serial=([0-9a-f]{8})[0-9a-f]*/peer_serial=\1…/; s/ issuer="[^"]*"//; s/ detail=.*//' | cut -c1-240 | tail -6 || true
  done
}

cmd_metrics() {
  local p
  for p in 9464:producer 9465:consumer; do
    say "${p#*:} metrics (non-zero revocation counters)"
    curl -s -m 5 "http://127.0.0.1:${p%%:*}/metrics" \
      | grep -E '^federator_(revocation_checks_total|calls_rejected_total|revocation_connections_terminated_total|revocation_jobs_failed_total|ocsp_errors_total)' \
      | grep -v -E ' 0(\.0)?$' | sort || echo "  (nothing yet, or the federator is not running)"
  done
}

cmd_status() {
  local p
  for p in 8090:"Management Node" 8089:producer 9465:"consumer (metrics port)"; do
    if listening "${p%%:*}"; then ok "${p#*:} running"; else bad "${p#*:} not running"; fi
  done
  printf '  %-5s %s\n' "" "test Vault: $(state "$VAULT_CONTAINER"), Keycloak: $(health "$KEYCLOAK_CONTAINER")"
  cmd_count
}

cmd_teardown() {
  local p running="" out
  for p in 8089 8090 9464 9465; do listening "$p" && running="$running $p"; done
  [ -z "$running" ] || die "Still listening on:$running. Stop the Management Node, producer, consumer and feed (Ctrl+C) first."
  # Ctrl+C in the feed terminal can leave its "docker exec kafka-console-producer" running, which would recreate the topic
  out=$(stop_matching docker "kafka-console-producer" "$SRC_TOPIC" || true)
  [ -z "$out" ] || ok "stopped the leftover feed process ($(echo $out))"
  say "Removing demo data"
  if [ "$(health "$KEYCLOAK_CONTAINER")" = healthy ]; then remove_kc_clients
  else bad "Keycloak is not running: the E2E_PRODUCER and E2E_CONSUMER clients were not removed"; fi
  remove_mn_data
  if docker rm -f "$VAULT_CONTAINER" >/dev/null 2>&1; then ok "test Vault removed"; fi
  docker exec kafka-src kafka-topics --bootstrap-server localhost:19093 --delete --topic "$SRC_TOPIC" >/dev/null 2>&1 || true
  docker exec kafka-target kafka-topics --bootstrap-server localhost:29093 --delete --topic "$TARGET_TOPIC" >/dev/null 2>&1 || true
  ok "demo topics removed"
  clear_redis; ok "demo Redis keys removed"
  if [ -d "$RUN/logs" ]; then
    rm -rf "$KIT/last-run-logs"
    # a terminal that still has a log open blocks the move on Windows; copying works
    mv "$RUN/logs" "$KIT/last-run-logs" 2>/dev/null || cp -r "$RUN/logs" "$KIT/last-run-logs"
    ok "logs kept in last-run-logs/"
  fi
  rm -rf "$RUN" 2>/dev/null || true
  if [ -d "$RUN" ]; then bad "run/ is still in use by an open terminal: close the demo terminals and delete it"
  else ok "run/ removed (Vault token, certificates, properties)"; fi
}

cmd_help() {
  cat <<EOF
Usage: ./demo.sh <command>

Preparation
  check              verify containers, builds, local certificates, ports and tools
  setup              Keycloak up, test Vault, certificates, Keycloak clients, Management Node data, properties, Kafka topic
Long-running (each in its own terminal)
  mn                 Management Node
  feed               one message per second into the source topic
  producer           producer federator (federator-server)
  consumer           consumer federator (federator-client)
  watch              message counts of the source and target topics, every few seconds
Test steps
  revoke consumer    revoke the consumer's gRPC certificate in the test Vault
  revoke producer    revoke the producer's gRPC certificate in the test Vault
  renew consumer     issue a new consumer gRPC certificate (then restart the consumer)
  renew producer     issue a new producer gRPC certificate (then restart the producer)
  stop-mn            stop the Management Node and record the time
  events             revocation decisions and failed jobs from the federator logs
  metrics            non-zero revocation counters of both federators
  status             what is running, plus the message counts
  count              message counts once
Cleanup
  teardown           remove all demo data, the test Vault, topics, Redis keys and run/
EOF
}

cmd="${1:-help}"; shift || true
case "$cmd" in
  check|setup|mn|feed|producer|consumer|watch|status|count|revoke|renew|events|metrics|teardown|help) "cmd_$cmd" "$@";;
  stop-mn) cmd_stop_mn;;
  *) cmd_help; exit 1;;
esac
