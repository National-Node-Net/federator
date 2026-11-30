# Testing certificate revocation locally

**Repository:** `federator`  
**Description:** `How to test the whole certificate revocation flow on one machine: Management Node and both federators`

<!-- SPDX-License-Identifier: OGL-UK-3.0 -->

---

This guide walks through the whole revocation flow on one machine, with the Management Node and both federators. It takes about 30 minutes.

## What you will see

When a certificate is revoked:

- the **Management Node** reports it as `revoked` over OCSP and refuses configuration requests made with it;
- the **producer** closes the stream of a consumer whose certificate was revoked and won't let it reconnect;
- the **consumer** stops receiving data from a producer whose certificate was revoked and doesn't retry;
- if the Management Node can't be reached, **both federators stop** rather than trust a certificate they can't check.

Part 1 covers the Management Node on its own; Part 2 adds the federators.

## Before you start

You need:

- **Both repositories side by side.** `federator` and `management-node` should share a parent folder. If yours are elsewhere, see [Settings](REFERENCE.md#settings).
- **The local development certificates from the Management Node README** ("Certificates"):
  - `rootCA.crt` and `rootCA.key` in `management-node/docker/`;
  - `client.p12` and `truststore.jks` in the `federator` folder.
- **Docker** running the Kafka, Redis and Keycloak containers:
  ```bash
  docker compose -f docker/docker-grpc-resources/docker-compose-shared.yml up -d               # in federator
  docker compose -f docker/keycloak/docker-compose.yml up -d                                   # in management-node
  ```
- **Both builds**, with `./mvnw -DskipTests package` in each repository.
- **Java 21, `openssl` and Bash.** On Windows, use Git Bash.

The scripts expect the default local passwords (`changeit`). If yours differ, set them as described in [Settings](REFERENCE.md#settings).

## Part 1: the Management Node (about 10 minutes)

Use the Management Node's own Postman demo, `scripts/revocation-demo/README.md` in the `management-node` repository. In short:

1. A node gets a certificate signed through Vault.
2. OCSP says `good`, and the node can fetch its configuration.
3. An administrator revokes the certificate through the API (`POST /api/v1/certificate/revoke`).
4. OCSP now says `revoked`, and the node's next configuration request gets `401 CERTIFICATE_REVOKED`.

**When you're done, stop that Management Node.** Part 2 starts its own on the same port.

## Part 2: the federators (about 20 minutes)

Run all commands in this folder (`scripts/revocation-demo`).

### Set up

```bash
./demo.sh check     # should end with "Ready."
./demo.sh setup     # about a minute
```

`setup` creates only what the test needs: a throwaway Vault, certificates, two test clients in Keycloak and test rows in the Management Node. [REFERENCE.md](REFERENCE.md) lists every step.

### Start

Open five terminals in this folder and start one command in each, in this order:

| Terminal | Command | Wait for |
|---|---|---|
| 1 | `./demo.sh mn` | `Started ManagementNode` |
| 2 | `./demo.sh feed` | `sent 10 messages` |
| 3 | `./demo.sh producer` | `GRPCServer starting` |
| 4 | `./demo.sh consumer` | `Consuming messages` (about a minute) |
| 5 | `./demo.sh watch` | both numbers growing |

Terminal 5 shows the number of messages in the source and target Kafka topics. When both grow together, data is flowing from the producer to the consumer.

Use a sixth terminal for the test steps.

### Test

Do the steps in order. Each one shows its effect within 30 seconds (the cache time), often sooner.

| # | Do | You should see | Tests |
|---|---|---|---|
| 1 | `./demo.sh revoke consumer` | Terminal 3: `status=revoked result=close`. Terminal 4: `Peer certificate revoked`. Terminal 5: the target number stops. About a minute later, terminal 3 rejects the consumer's reconnect (`phase=handshake ... result=reject`). | producer |
| 2 | `./demo.sh renew consumer`, then restart terminal 4 (Ctrl+C, `./demo.sh consumer`) | Within a minute, the target number jumps up and grows again. No messages were lost. | recovery |
| 3 | `./demo.sh stop-mn` | Terminals 3 and 4: `status=unavailable result=close`. The target number stops. Start terminal 1 again (`./demo.sh mn`), and data flows again within about a minute. | fail-closed |
| 4 | `./demo.sh revoke producer` | Terminal 4: `status=revoked result=close` and `PRODUCER_CERTIFICATE_REVOKED ... retry=false`. The target number stops. The next attempt is rejected at the handshake. | consumer |

For a summary at any point:

```bash
./demo.sh events    # the revocation decisions from both federator logs
./demo.sh metrics   # the revocation counters of both federators
```

### Clean up

Stop terminals 1–5 with Ctrl+C, then run:

```bash
./demo.sh teardown
```

This removes everything `setup` created. The logs are kept in `last-run-logs/`.

## What this doesn't cover

This local setup differs from a real environment in three ways:

- **Revocation method.** Part 2 revokes certificates directly in Vault, not through the API. The federators can't tell the difference, because the Management Node reads the status straight from Vault. The API itself is covered in Part 1.
- **Certificate authority.** Locally, the certificates come from the development CA, the only one the local Keycloak trusts. In real environments they come from the federation CA.
- **One API call cutting off a federator everywhere.** In a real environment, revoking one certificate cuts a federator off from both its configuration and its gRPC streams. Locally, those use two different certificates, so that is checked only in a real environment.

## If something goes wrong

- **A command stops with `Stopped: line N failed`.** The message shows the step that failed. Fix the cause and run the same command again. `setup` can always be rerun.
- **`check` says port 8090 is in use.** The Part 1 Management Node is still running. Stop it.
- **The consumer doesn't start streaming.** It starts its first job about a minute after it starts. Wait a little longer.
- **Anything else:** see [Troubleshooting](REFERENCE.md#troubleshooting).

The scripts were tested on Windows with Git Bash. They avoid Windows-only commands where possible, but they haven't been run on Linux or macOS yet.
