# Local revocation demo: reference

**Repository:** `federator`  
**Description:** `What each command of the local revocation demo does, its settings and troubleshooting`

<!-- SPDX-License-Identifier: OGL-UK-3.0 -->

---

The walkthrough is in [README.md](README.md). This page explains what the scripts do.

## What runs where

```
 kafka-src ──► producer federator ══ gRPC + mTLS ══► consumer federator ──► kafka-target
 (e2e.revocation)  (federator-server, :8089)         (federator-client)     (E2EPRODUCER-e2e.revocation)
                    │                                         │
                    └──── OCSP + configuration (HTTPS, mTLS + token) ────┐
                                                                         ▼
                              Management Node (:8090) ──► test Vault (vault-federator-demo, :8211)
                                       │
                              Keycloak (:8443) + Postgres
```

- **Local processes (`java -jar`):** the Management Node and both federators.
- **Docker:** the test Vault, Keycloak with its Postgres, Kafka and Redis.
- **Certificates:** each federator has one certificate for its identity (Keycloak and the Management Node) and one for gRPC.
- **Revocation cache:** the TTL is 30 s on both federators.

## Files

| File | What it is |
|---|---|
| `demo.sh` | The only script you run. `./demo.sh help` lists the commands. It stops at the first failed step and prints `Stopped: line N failed: <command>`. |
| `env.sh` | Settings and helper functions, loaded by `demo.sh`. |
| `Mtls.java` | A small HTTP client that sends a client certificate, for the Keycloak admin API (see below). |
| `mn-data.sql`, `mn-teardown.sql` | The Management Node demo rows, and their removal. |
| `run/` | Created by `setup`, deleted by `teardown`: Vault token, test certificates, properties, logs. Ignored by git. |
| `last-run-logs/` | Logs of the last run, kept by `teardown`. Ignored by git. |

## Settings

Each setting is an environment variable with a default. Set it before running `./demo.sh`, for example `TRUSTSTORE=/path/to/truststore.jks ./demo.sh check`.

| Variable | Default | Meaning |
|---|---|---|
| `FED` | this repository | federator checkout: its `src/configs/*.properties` are the base of the demo properties |
| `MN_REPO` | `../management-node` next to `FED` | Management Node checkout |
| `FED_JARS`, `MN_JARS` | `$FED/target`, `$MN_REPO/target` | where the jars are |
| `JAVA` | `$JAVA_HOME/bin/java`, else `java` | Java 21 |
| `ROOT_CA_CERT`, `ROOT_CA_KEY` | `$MN_REPO/docker/rootCA.crt`, `.key` | the local development root CA, imported into the test Vault as the issuing CA |
| `ROOT_CA_KEY_PASSWORD` | `changeit` | passphrase of `rootCA.key` |
| `DEV_CLIENT_P12`, `DEV_CLIENT_P12_PASSWORD` | `$FED/client.p12`, `changeit` | client certificate signed by the root CA, used only to call the Keycloak admin API |
| `TRUSTSTORE`, `TRUSTSTORE_PASSWORD` | `$FED/truststore.jks`, `changeit` | truststore with the root CA, used by both federators |
| `CERTPASSWORD` | `changeit` | password of the Management Node's `keystore.jks` and truststore |
| `KEYCLOAK_ENV` | `$MN_REPO/docker/keycloak/.env` | source of `KEYCLOAK_ADMIN`, `KEYCLOAK_ADMIN_PASSWORD` and `POSTGRES_PASSWORD` |
| `KEYCLOAK_CONTAINER`, `KEYCLOAK_DB_CONTAINER` | `keycloak`, `keycloak-postgres-1` | container names |
| `VAULT_PORT` | `8211` | host port of the test Vault. 8210 is used by the Management Node's Postman demo. |
| `REVOCATION_TTL` | `30` | `revocation.cache.ttl.seconds` of both federators, so the longest delay before a revocation takes effect |

`./demo.sh check` verifies these files, and that the root CA key opens with its passphrase, before anything is created.

## What the demo changes

| Where | Change | Removed by `teardown` |
|---|---|---|
| Docker | container `vault-federator-demo` (Vault in dev mode, in memory) | yes |
| Keycloak, realm `mng-node` | clients `E2E_PRODUCER` and `E2E_CONSUMER`, with their service accounts and roles | yes |
| Management Node database (schema `mn`) | organisations `E2EP` and `E2EC`, producer `E2EPRODUCER`, product `E2ERevocation`, consumer `E2ECONSUMER`, the subscription and two certificate rows | yes |
| Kafka | topic `e2e.revocation` on kafka-src; the consumer creates `E2EPRODUCER-e2e.revocation` on kafka-target | yes |
| Redis | keys with prefixes `federator-e2e-server:` and `federator-e2e-client:` | yes |

Everything else is only read. If `keycloak-postgres-1` is stopped, `setup` starts it and restarts `keycloak`. Both are left running afterwards.

## `setup`, step by step

1. **Keycloak.** Starts its Postgres if needed. Waits until Keycloak is healthy and an admin token can be obtained.
2. **Leftovers.** Deletes the demo Keycloak clients and Management Node rows of an earlier run, and `run/`. This is why `setup` can be rerun at any time.
3. **Test Vault.**
   - Starts `hashicorp/vault:1.16` in dev mode on `127.0.0.1:8211`, with a random root token kept in `run/vault-root-token`.
   - Configures it like the Management Node README:
     - **PKI mount:** `pki-int`.
     - **Issuing CA:** the local root CA, which the local Keycloak and the federator truststore already trust.
     - **Signing role:** `default-role`, with both the server and the client flag.
     - **Access for the Management Node:** the `mgmt-node-pki` policy from the Management Node repository and an AppRole `management-node`. Its role id and secret id go to `run/`.
4. **Certificates.** Four of them, each an EC P-256 key signed by `pki-int/sign/default-role` (72 h), packed in PKCS12 with password `changeit`:

   | File in `run/certs` | Subject | Used for |
   |---|---|---|
   | `producer-id` | `CN=e2e-producer.local` | producer identity towards Keycloak and the Management Node |
   | `consumer-id` | `CN=e2e-consumer.local` | consumer identity towards Keycloak and the Management Node |
   | `producer-grpc` | `CN=localhost`, SAN `localhost`, `127.0.0.1` | producer gRPC server certificate |
   | `consumer-grpc` | `CN=e2e-consumer-grpc.local` | consumer gRPC client certificate |

   Because identity and gRPC certificates are separate, revoking a gRPC certificate cuts the stream and nothing else.
5. **Keycloak clients.**
   - Creates `E2E_PRODUCER` and `E2E_CONSUMER` with service accounts and X.509 client authentication. Keycloak accepts a client only with a certificate whose subject is exactly the one above.
   - Both get the `management-node` roles `management-node-access`, `access_producer_configurations`, `access_consumer_configurations` and `check_certificate_status`.
   - `E2E_CONSUMER` also gets an audience mapper for `E2E_PRODUCER`, because the producer accepts only tokens meant for it.
6. **Management Node data** (`mn-data.sql`):
   - **Organisations:** `E2EP` and `E2EC`.
   - **Producer:** `E2EPRODUCER`, at `localhost:8089` with TLS.
   - **Product:** `E2ERevocation` on topic `e2e.revocation`.
   - **Consumer:** `E2ECONSUMER`, on schedule `interval PT1M`.
   - **Subscription:** the product granted to the consumer.
   - **Certificate rows:** one `organisation_certificate` row per organisation, with the serial of its identity certificate.
7. **Federator properties.** `run/producer.properties` and `run/consumer.properties` are copies of `src/configs/server.properties` and `client.properties` with overrides appended (the last value of a key wins):
   - the ports;
   - the certificates and truststore;
   - the Keycloak client and URLs;
   - Kafka and Redis;
   - `revocation.enforcement.enabled=true`, `failClosed=true`, `requireSignerEku=false`, an in-memory cache with TTL 30 s;
   - metrics on 9464 (producer) and 9465 (consumer).
8. **Kafka and Redis.** Creates topic `e2e.revocation` and deletes leftover demo keys in Redis.

## Commands

| Command | What it does |
|---|---|
| `mn` | Starts the Management Node jar with profile `local`, against the test Vault (AppRole), with `OPA_ENABLED=false`. `POSTGRES_PASSWORD` comes from the Keycloak `.env`. At startup it gets its OCSP signer certificate from Vault. |
| `feed` | Writes one N-Triples message per second, with a `Security-Label` and a `Content-Type` header, to `e2e.revocation` through `kafka-console-producer` in kafka-src. |
| `producer`, `consumer` | Start the federator jars with `FEDERATOR_SERVER_PROPERTIES` or `FEDERATOR_CLIENT_PROPERTIES` pointing to `run/`. The consumer fetches its configuration every minute and runs its streaming job every minute. |
| `watch`, `count` | Number of messages in the source and target topics: the sum of end offsets from `GetOffsetShell` in each Kafka container. |
| `revoke consumer\|producer` | Revokes the federator's current gRPC certificate in Vault (`vault write pki-int/revoke`) and records the time. The Management Node's OCSP responder reads the status from Vault without a cache, so its next answer is `revoked`. The database and the identity certificates are not touched. |
| `renew consumer\|producer` | Issues a new gRPC certificate and points the federator's properties to it. The federator picks it up after a restart. |
| `stop-mn` | Stops the `java` process started with `-Dspring.profiles.active=local` from a `management-node-*.jar`, and records the time. Don't run another Management Node like that at the same time. |
| `events` | The last `event=revocation.decision` lines (other than `result=allow`) and `event=revocation.job` lines of both federators. |
| `metrics` | Non-zero values of `federator_revocation_checks_total`, `federator_calls_rejected_total`, `federator_revocation_connections_terminated_total`, `federator_revocation_jobs_failed_total` and `federator_ocsp_errors_total`. |
| `status` | What is running, and the message counts. |
| `teardown` | Refuses to run while the demo processes still listen on their ports. Otherwise it stops a leftover feed process, removes everything listed in "What the demo changes", moves the logs to `last-run-logs/` and deletes `run/`. |

The long-running commands (`mn`, `feed`, `producer`, `consumer`, `watch`) print to the terminal and append to `run/logs/`. Ctrl+C stops them.

### Why `Mtls.java`

The local Keycloak requires a client certificate on every HTTPS request, including the admin API. `curl` on Windows can't use a PKCS12 file, so a short Java client is used instead. It runs straight from source (`java Mtls.java`), so nothing is compiled or installed. It doesn't verify Keycloak's server certificate, which is acceptable only because it calls `localhost`.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `check`: "Docker is not running" | Start Docker, wait until it is ready, then run `check` again. |
| `check`: port 8090 in use | Another Management Node is running, for example the Postman demo's. Stop it. |
| `check`: root CA key does not open | Set `ROOT_CA_KEY_PASSWORD` to your `rootCA.key` passphrase. |
| `setup`: "No Keycloak admin token" | `DEV_CLIENT_P12` must be signed by the root CA Keycloak trusts, `DEV_CLIENT_P12_PASSWORD` must open it, and `KEYCLOAK_ADMIN*` must be set in the Keycloak `.env`. |
| `setup` hangs on "Waiting for Keycloak" | `docker logs keycloak`. Keycloak needs `keycloak-postgres-1` running. |
| Management Node fails to start | Check `run/logs/mn.log`. A wrong `CERTPASSWORD`, or a missing `POSTGRES_PASSWORD` in the Keycloak `.env`, are the usual causes. |
| Consumer logs `Config fetched [producers=0]` | The demo rows are missing. Run `teardown`, then `setup`. |
| Consumer shows no `Consuming messages` | It runs its job every minute after it fetches its configuration. Wait about a minute. |
| `target=0` in `watch` | The target topic is created by the consumer's first write. Wait for data to flow. |
| `PKIX path` or `bad_certificate` after `renew` | The federator wasn't restarted. Press Ctrl+C and start it again. |
| `teardown`: "run/ is still in use" | A terminal still has a log open. Close the demo terminals and delete `run/`. |
