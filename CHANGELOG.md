# Changelog

**Repository:** `federator`  
**Description:** `Tracks all notable changes, version history, and roadmap toward 1.0.0 following Semantic Versioning.`

<!-- SPDX-License-Identifier: OGL-UK-3.0 -->

--- 

## Unreleased

### Added

- Producer: OCSP revocation checks of consumer client certificates against the Management Node OCSP API
  (`/api/v1/certificate/ocsp`) in the TLS handshake, on every gRPC call and when the cached status of a
  consumer with open calls expires. Revoked or unknown consumers are rejected, their open calls closed and
  their connections closed once idle.
  Configurable cache (`memory` or `redis`, TTL at most 600 s), fail-closed by default, own resilience
  settings (`revocation.ocsp.resilience.*`). See `docs/certificate-revocation.md`.
- Consumer: OCSP revocation checks of producer server certificates in the TLS handshake, on every gRPC call and
  when the cached status of a producer with open calls expires. A call to a producer already known to be revoked
  is not started, so neither the request nor the bearer token is sent. Calls to a revoked or unknown producer are
  cancelled and the channel shut down; data received after the rejection is not written to Kafka or file storage.
  Such jobs fail with `PRODUCER_CERTIFICATE_REVOKED` (or `CONSUMER_CERTIFICATE_REJECTED` when the producer rejects
  the consumer's own certificate) and are not retried. New keys `client.tlsEnabled` and
  `client.tlsSessionTimeout.seconds`.
- Prometheus metrics endpoint (`metrics.enabled`, `metrics.port`, default `9464` on the server and `9465` on the
  client).
- `server.maxConnectionAge.seconds`, `server.maxConnectionAgeGrace.seconds`, `server.maxConnectionIdle.seconds`
  and `server.tlsSessionTimeout.seconds`; with revocation checks active, `maxConnectionAge` defaults to 1800 s
  and `maxConnectionIdle` to 60 s.
- Local demo of the revocation flow with the Management Node and both federators (`scripts/revocation-demo`):
  one script sets up a throwaway Vault, test certificates, Keycloak clients and Management Node data, runs the
  components and revokes certificates; see `scripts/revocation-demo/README.md`.

### Changed

- Identity Provider (`idp.*`) properties are now defined directly in
  `server.properties` / `client.properties`; the separate
  `common-configuration.properties` file is no longer required. All sample
  configs and Docker Compose files use the single-file setup.
- Property values now support Spring-style placeholders, resolved by the
  application at startup: `${VAR}`, `${VAR:default}`, nested defaults,
  references to other properties and `\${...}` escapes. Names are looked up
  as system properties, then environment variables, then other properties.
  Every value in the sample `server.properties` / `client.properties` and the
  Docker demo configs is now an overridable `${ENV_VAR:default}` placeholder.
- The container entrypoint no longer runs `envsubst`; files mounted under
  `/config-templates/` are copied to `/config/` and resolved by the
  application. `gettext-base` is no longer installed in the images. Plain
  `$VAR` references (without braces) are no longer substituted.
- The server and client validate the `idp.*` configuration at startup and
  fail fast with a clear error for missing properties or unresolved
  `${...}` placeholders.
- Docker Compose `.env` `VERSION` now matches the project version, and
  `docker-compose-grpc.yml` uses the locally built images like the other
  compose files.
- The gRPC server is built with `NettyServerBuilder` and a Netty SSL context (JDK provider) instead of
  `TlsServerCredentials`.
- `ResilienceSupport` supports separate policies per property prefix; `management.node.resilience.*` is unchanged.
- Bouncy Castle (`1.85`) and Caffeine are now runtime dependencies.
- IdP token requests time out after 30 s.
- A failure to create the gRPC server (e.g. a missing keystore) now stops the process with exit code 1.

### Deprecated

- The `common.configuration` property. If set, the referenced file is still
  loaded and merged (main file values win) with a deprecation warning, and
  the entrypoint still copies `/config-templates/common-configuration.properties`.
  This fallback will be removed in a future release.

### Fixed

- `federator-msk` image targets failed to build because the stage re-created
  the `appgroup` group and `federator-service` user inherited from the base stage.
- Images now create a `/config/` directory writable by the service user, so
  the entrypoint can copy templates without an external writable mount.

## 1.2.2 - 2026-09-01

### Changed

- Updated GitHub Actions to latest versions.
- Bumped `netty-bom` to `4.1.136.Final` to resolve Trivy-flagged Java
  CVEs (CVE-2026-59901, CVE-2026-55831, CVE-2026-55833, CVE-2026-56745,
  CVE-2026-56819).

### Fixed

- Patched OS packages in `eclipse-temurin`-based Docker images
  (`Dockerfile.server`, `Dockerfile.client`, `Dockerfile.gh-actions`) to
  resolve Trivy-flagged OS-level CVEs (openssl/libssl3t64).

## 1.2.1 - 2026-07-16

### Changed

- Alignment of GitHub actions to new organisation.


All notable changes to this repository will be documented in this file.

Routine updates limited to patching GitHub Actions dependencies are excluded from new changelog entries, as they do not themselves change the functional behaviour of application software. Changes that alter workflow functionality, security controls or application behaviour remain reportable. Historical entries documenting GitHub Actions dependency updates are retained for reference.

This project follows **Semantic Versioning (SemVer)** ([semver.org](https://semver.org/)), using the format:

`[MAJOR].[MINOR].[PATCH]`
- **MAJOR** (`X.0.0`) – Incompatible API/feature changes that break backward compatibility.
- **MINOR** (`0.X.0`) – Backward-compatible new features, enhancements, or functionality changes.
- **PATCH** (`0.0.X`) – Backward-compatible bug fixes, security updates, or minor corrections.
- **Pre-release versions** – Use suffixes such as `-alpha`, `-beta`, `-rc.1` (e.g., `2.1.0-beta.1`).
- **Build metadata** – If needed, use `+build` (e.g., `2.1.0+20250314`).

---

## 1.2.0 - 2026-03-26

### Added

- Enable producer GCP streaming
- GKE support
- Missing docker attributes
- GCP cloud storage configuration for streaming files to consumer
- Ability to throw meaningful exceptions after retries
- Capabilities to Redis
- Trigger to the release workflow from main and trivy check job
- Trivy security scan to federator build pipeline
- Ability to retrieve the image tag from branch name in the release pipeline

### Changed

- Replaced versions with immutable hashes in GitHub workflows
- Resolve federator CVEs
- Hardened the federator client and server docker images
- Updated the readme documentation
- Remove continue on error config for the trivy scan job in the build pipelinE

### Fixed

- Fixed inconsistent messaging when enriching and rethrowing exception after retries
- Fixed memory leak relating to message conductors

### Dependencies
- Added `com.google.cloud.libraries-bom` version `26.76.0`
- Added `org.codehaus.mojo.animal-sniffer-annotations` version `1.26`
- Added `com.google.j2objc.j2obc-annotations` version `3.1`
- Added `io.opentelemetry.opentelemetry-context` version `1.51.0`
- Added `io.opentelemetry.opentelementry-api` version `1.51.0`
- Added `com.google.cloud.google-cloud-storage` version `2.63.0`
- Bumped `org.apache.commons.commons-lang3` to version `3.18.0`
- Bumped `ch.qos.logback.logback-classic` to version `1.5.24`
- Bumped `org.apache.kafka.kafka-clients` to version `4.2.0`
- Bumped `com.fasterxml.jackson.jackson-bom` to version `2.18.6`


## 1.1.0 - 2026-02-19

### Added

- File Stream between Consumer and producer
- AWS S3 bucket File Storage Integration on both Producer and Consumer
- Azure Blob Storage Integration on both Producer and Consumer
- Integration with Keycloak authentication system
- Support for Redis authentication
- Support for JWT access token caching using Redis
- Attribute filtering for file streaming
- Contract for file exchange
- Support for managed and workload identity service accounts for Azure
- Azure-to-AWS file streaming support
- Resilience4j retry and circuit breaker support
- GitHub Actions workflow for MkDocs deployment
- SBOM generation to GitHub release process
- Enhanced Redis, MTLS, and GRPC logging configurations
- Support for server-side consumer verification
- Client JWT audience validation functionality
- Producer-consumer configuration retrieval from Management-Node using JWT-TOKEN
- Support for toggling IDP MTLS Flag
- Documentation for deploying a federator locally, including smoke test docs for one-to-one configurations

### Fixed

- Fixed offset tracking for consumers
- Fixed unit tests in pipeline
- Fixed SonarQube issues (ThreadUtil, try-with-resources, assertions)
- Fixed failing smoke tests (multi-client, multi-server)
- Fixed upgraded AWS SDK dependency request template
- Handled invalid cloud storage configuration paths
- Added failure handling scenarios
- Closed and finished gRPC jobs when no further messages received
- Disconnected clients from server when no further messages available to stream

### Changed

- Upgraded Java version and integrated ManagementNodeDataHandler
- Restructured packages and refactored gRPC client
- Split Consumer and Producer logic
- Removed AccessMap and legacy connection/access configuration files
- Updated client_id to azp for compatibility
- Updated README.md and deduplicated documentation
- Improved job scheduling and configuration handling
- Removed get-topic functionality
- Update code coverage rules and CI workflow
- Optimized file streaming memory usage and increased default chunk size

### Dependencies

- Bumped com.google.protobuf:protobuf-java from 3.25.5 to 4.30.2
- Bumped org.projectlombok:lombok from 1.18.36 to 1.18.38
- Bumped dependency.io-grpc from 1.70.0 to 1.71.0
- Bumped org.jacoco:jacoco-maven-plugin from 0.8.12 to 0.8.13
- Bumped org.mockito:mockito-bom from 5.16.1 to 5.17.0
- Upgraded AWS SDK to version 2.202.x

---

## 1.0.0 - 2025-10-01

### Added

- Integration with Keycloak authentication system
- Introducing JobRunR to Consumer
- Support for Redis authentication
- Support for JWT access token caching using Redis
- SBOM generation to GitHub release process
- Enhanced Redis, MTLS and GRPC logging configurations
- Support for server-side consumer verification
- Client JWT audience validation functionality
- Filter functionality based on header
- Producer consumer configuration retrieval from Management
- Support for toggling IDP MTLS Flag

### Fixed

- Fixed offset tracking for consumers
- Fixed unit tests in pipeline
- Fixed Security label filtering
- Fixed failing smoke test in `docker/docker-compose-multiple-clients-multiple-server.yml`
- Fixed missing smoke-test in `docker/docker-compose-grpc.yml`
- Fixed SonarQube `try-with-resources or close ScheduledExecutorService in a finally clause` issue
- Closed and finished grpc jobs when no further messages received
- Disconnected clients from server when no further messages available to stream

### Changed

- Created documentation for deploying a federator locally
- Update architecture diagrams showing new features and Integrations
- Updated documentation for running locally and running on docker to deduplicate common instructions
- Updated documentation for smoke tests on one to one server/client configurations
- Updated client_id to azp for compatibility
- Split Consumer Producer logic
- Removed AccessMap
- Removed obsolete workflows
- Upgraded Java version and integrated ManagementNodeDataHandler
- Refactored offset handling logic in GRPCFileClient by introducing `saveNextOffsetToRedis` helper method to improve code clarity and maintainability
- Optimized file streaming memory usage by using `UnsafeByteOperations.unsafeWrap()` instead of `ByteString.copyFrom()` to avoid unnecessary byte array copies
- Increased default file stream chunk size from 1KB to 1MB (`file.stream.chunk.size` defaults to `1000000` bytes) to improve streaming performance and reduce memory overhead

### Dependencies

- Bumped com.google.protobuf:protobuf-java from 3.25.5 to 4.30.2
- Bumped org.projectlombok:lombok from 1.18.36 to 1.18.38
- Bumped dependency.io-grpc from 1.70.0 to 1.71.0
- Bumped org.jacoco:jacoco-maven-plugin from 0.8.12 to 0.8.13
- Bumped org.mockito:mockito-bom from 5.16.1 to 5.17.0



## 0.90.0 – 2025-04-04

### Initial Public Release (Pre-Stable)

This is the first public release of this repository under NDTP's open-source governance model.  
Since this release is **pre-1.0.0**, changes may still occur that are **not fully backward-compatible**.

#### Initial Features

- Key functionality for listening to a Kafka topic for new data, filtering it and sending to another federator for consumption in another IA Node.
- Key functionality for configuring the instance of a federator to control that activity.

#### Known Limitations

- Some components are subject to change before `1.0.0`.
- APIs may evolve based on partner feedback and internal testing.

---

## [0.90.1] – YYYY-MM-DD

### Fixed

- Security patch addressing [issue].
- Minor bug fix in [module].

---

## [0.91.0] – YYYY-MM-DD

### Added

- New feature: [Feature name].

### Changed

- Adjusted API contracts for [component].

---

## Future Roadmap to `1.0.0`

The `0.90.x` series is part of NDTP’s **pre-stable development cycle**, meaning:
- **Minor versions (`0.91.0`, `0.92.0`...) introduce features and improvements** leading to a stable `1.0.0`.
- **Patch versions (`0.90.1`, `0.90.2`...) contain only bug fixes and security updates**.
- **Backward compatibility is NOT guaranteed until `1.0.0`**, though NDTP aims to minimise breaking changes.

Once `1.0.0` is reached, future versions will follow **strict SemVer rules**.

---

## Versioning Policy

1. **MAJOR updates (`X.0.0`)** – Typically introduce breaking changes that require users to modify their code or configurations.

- **Breaking changes (default rule)**: Any backward-incompatible modifications require a major version bump.
- **Non-breaking major updates (exceptional cases)**: A major version may also be incremented if the update represents a significant milestone, such as a shift in governance, a long-term stability commitment, or substantial new functionality that redefines the project’s scope.

2. **MINOR updates (`0.X.0`)** – New functionality that is backward-compatible.
3. **PATCH updates (`0.0.X`)** – Bug fixes, performance improvements, or security patches.
4. **Dependency updates** – A **major dependency upgrade** that introduces breaking changes should trigger a **MAJOR** version bump (once at `1.0.0`).

---

## How to Update This Changelog

1. When making changes, update this file under the **Unreleased** section.
2. Before a new release, move changes from **Unreleased** to a new dated section with a version number.
3. Follow **Semantic Versioning** rules to categorise changes correctly.
4. If pre-release versions are used, clearly mark them as `-alpha`, `-beta`, or `-rc.X`.

---

**Maintained by the National Digital Twin Programme (NDTP).**

© Crown Copyright 2026. This work has been developed by the National Digital Twin Programme and is legally attributed to the UK's Department for Business, Innovation, Science and Trade (BIST) as the governing entity.  
Licensed under the Open Government Licence v3.0.  
For full licensing terms, see [OGL_LICENSE.md](OGL_LICENSE.md).
