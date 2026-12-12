# Makepad Postgres

## Standalone database operations

The manual workflow runs on `makepad-sandbox-deploy-postgres` from the default branch with the
production environment. Its only SSH destination is db-server-1 on port 22.
Use the restricted makepad account and the existing deployment key. The
workflow pins the server Ed25519 public key. Update the pin only after
independent verification when rotating the host key.

The default mode checks the live Compose definition, pinned image, existing
container, data and read-only mounts, network mode and health. Explicit
`apply` can start the existing service. It never replaces a container,
pulls an upgrade or initializes a new deployment. Missing infrastructure,
version changes and data recovery require a separate reviewed procedure.
The running PostgreSQL 16 image and VM environment take precedence over repository defaults. The old Swarm workflow is an offline regression fixture only.

## Brio shared database deployment

Brio staging uses the existing standalone PostgreSQL instance on `hetzner-db-vm`,
not a PostgreSQL service on the application Swarm. Its `brio_staging_app` role
connects only to `brio_staging` over the app VM's WireGuard egress `10.80.0.1`.
The app maps certificate hostname `db-server-1` to `10.80.0.2` and retains its
own encrypted, attachable, non-internal `makepad_brio_staging_db` network,
following the BetaCrew/Fresko topology. Keycloak remains a dedicated Compose
instance on the identity VM and connects as `keycloak_brio_staging_app` to
`keycloak_brio_staging` from `88.99.209.165`. Both clients require verify-full TLS.

The active shared-host HBA is `config/brio-shared-pg_hba.conf`, selected with
`MAKEPAD_POSTGRES_RUNTRACE_HBA_HOST_PATH`. The original policy file is preserved;
the new policy adds only Brio rules to the previously running shared policy.
`activate-brio-shared-hba.py` performs first-time adoption after both encrypted
Brio database backups have been restore-tested. Supply a unique `--recovery-id`
and the `--backup-directory` containing both `.dump.cms` files. It preserves the
running image, command, environment, and all other mounts, keeps recovery files,
and rolls back the previous active HBA if the shared service fails to recover.
The existing application and identity bootstrap SQL owns the isolated roles.

Do not dispatch the legacy canary Swarm deployment to provision Brio. The older
canary-specific sections below describe that legacy path, not the shared-host
Brio staging deployment.

Shared PostgreSQL deployment for Makepad-fr applications.

This repository owns the shared PostgreSQL server. Application repositories connect either through the shared overlay network alias or through the configured DB VM host endpoint, depending on their deployment topology. Application repositories should not deploy PostgreSQL directly in canary or production.

## Layout

- `compose.yml`: base PostgreSQL service definition
- `compose.host.yml`: TLS-enabled production Compose contract for the current dedicated DB VM
- `envs/canary/compose.yml`: canary Swarm overrides
- `envs/canary/.env.db`: canary PostgreSQL settings
- `envs/production/compose.yml`: production Swarm overrides
- `envs/production/.env.db`: production PostgreSQL settings
- `bootstrap/keycloak-new-instances.sql`: idempotent SQL bootstrap for the existing Vif, Makepad, Vestiaire, and Runtrace Keycloak databases
- `bootstrap/keycloak-runtrace-app.sql`: targeted idempotent bootstrap for the Runtrace Keycloak database
- `bootstrap/runtrace-app.sql`: idempotent SQL bootstrap for the Runtrace application database
- `bootstrap/openpanel-app.sql`: idempotent SQL bootstrap for the OpenPanel application database
- `bootstrap/brio-staging-app.sql`: idempotent SQL bootstrap for the Brio staging application database
- `bootstrap/keycloak-brio-staging.sql`: targeted idempotent bootstrap for Brio's Keycloak database
- `scripts/run-runtrace-backup.sh`: certificate-verified logical backup for Runtrace app and identity data
- `scripts/verify-runtrace-restore.sh`: destructive restore verification against explicit non-production targets
- `scripts/run-brio-encrypted-backup.sh`: streaming CMS-encrypted backup for one allowlisted Brio database
- `scripts/verify-brio-encrypted-restore.sh`: destructive two-database Brio restore verification
- `scripts/deploy-postgres-stack.sh`: checked-in remote Swarm preflight, deployment, convergence, and database-provisioning entrypoint
- `scripts/deploy-brio-canary-postgres.sh`: prevalidated, snapshot-backed canary host/Swarm transaction, Brio bootstrap, access probes, and backup verification
- `scripts/deploy-brio-identity-db-host.sh`: guarded standalone DB-VM snapshot, durable recovery evidence, rollback, HBA update, Brio identity bootstrap, access probes, and backup verification
- `scripts/ensure-brio-tmp-cleaner.sh`: persistent host guard that expires abandoned Brio deployment directories after three hours while preserving recovery-marked runs
- `scripts/install-keycloak-cohort-capture-host.sh`: idempotent root installer for the digest-bound cohort SSH forced command and persistent file/Docker-resource cleaner
- `scripts/clean-keycloak-cohort-resources.sh`: fail-closed cleanup of expired labeled cohort containers, networks, and dump directories
- `scripts/test-brio-deployment-failures.sh`: isolated behavioral fault tests for promotion, stack, signal, rollback, evidence-retention, and symlink failures

## Networks

The database joins external overlay networks configured through Compose:

- `${MAKEPAD_POSTGRES_DB_NETWORK}`
- `${MAKEPAD_POSTGRES_LE_PETIT_COIN_DB_NETWORK}`

Production also joins the VIF-specific external overlay network:

- `${MAKEPAD_POSTGRES_VIF_DB_NETWORK}`

Canary additionally joins Brio's staging-only, application-owned network:

- `${MAKEPAD_POSTGRES_BRIO_STAGING_DB_NETWORK}` (`makepad_brio_staging_db`)

The manual deploy workflow sources these Compose variables from environment secrets with this mapping:

- `${MAKEPAD_POSTGRES_DB_NETWORK}` <- `DEPLOY_CATWLK_DB_NETWORK`
- `${MAKEPAD_POSTGRES_LE_PETIT_COIN_DB_NETWORK}` <- `DEPLOY_LE_PETIT_COIN_DB_NETWORK`
- `${MAKEPAD_POSTGRES_VIF_DB_NETWORK}` <- `DEPLOY_VIF_DB_NETWORK` production only
- `${MAKEPAD_POSTGRES_BRIO_STAGING_DB_NETWORK}` <- `DEPLOY_BRIO_STAGING_DB_NETWORK` canary only

Every database network must be an attachable Swarm overlay created with `--opt encrypted=true`; Brio's dedicated network must additionally be `--internal`. PostgreSQL owns that shared Brio database network and labels it with `com.makepad.owner=Makepad-fr/postgres`, environment `staging`, instance `brio`, and purpose `database`; Brio consumes it but must not create or relabel it. The explicit encryption value matters: Docker records a valueless `--opt encrypted` as an empty option rather than the required `true`. The deploy workflow creates new networks with those properties and fails closed when an existing network does not match. To migrate an existing network, schedule a maintenance window, stop its dependent stacks, remove and recreate the network with the same name and required options, then redeploy PostgreSQL and the dependent stacks.

Application network topology is owned by the consuming application repositories. New Keycloak instances keep their own DB-facing Docker networks in the Keycloak repository and connect to this PostgreSQL server through the configured DB endpoint.

When using this repository's overlay-network deployment model, application stacks attached to the shared database network should use the stable service alias `makepad-postgres`. Le Petit Coin stacks attach through their app-specific database network and should use `makepad-postgres-le-petit-coin`. The production VIF stack attaches through its production-only app-specific database network and should use `makepad-postgres-vif`. Brio staging attaches only through `makepad_brio_staging_db` and verifies the alias `makepad-postgres-brio-staging`. Canary does not attach the VIF network. The current production Keycloak deployment is separate from this stack and uses the DB VM host address instead. The production override publishes PostgreSQL port 5432 in host mode so certificate-verified clients on the Keycloak and application VMs retain that endpoint while PostgreSQL remains pinned to the database node.

## Node Labels

Pin the shared PostgreSQL server to the dedicated database node:

```bash
docker node update --label-add infra.makepad.postgres=true <db-node>
```

## Deployment

Use the manual GitHub Actions workflow in this repository for Swarm canary and
ordinary shared-stack deployments. Brio's topology is deliberately split:
`brio_staging` belongs to the canary application Swarm, while
`keycloak_brio_staging` is provisioned only by the separate `Deploy Brio
Identity Database` workflow on the standalone database VM. The production
Swarm override contains no Brio identity backup service and must never be used
to bootstrap or back up the Brio Keycloak database.

General CI uses the shared Linux labels. Database operations use the restricted PostgreSQL deployment profile. Pull-request
jobs reject forks before a runner is assigned, check out the exact candidate
head, receive no protected environment, and run with read-only repository
permissions. Deployment workflows reject every Git ref except `main`; configure
their GitHub environments with the same deployment-branch restriction and
required reviewers.

Swarm deployments share one target-wide concurrency group across canary and
production. Every run uploads to a unique
`<DEPLOY_REMOTE_DIR>/.deploy/postgres-<run>-<attempt>` bundle; no workflow writes
a shared remote `stack.yml`. Before credentials are uploaded, both deployment
paths install or validate a restricted, restartable host cleaner. It removes
only abandoned top-level `/tmp/postgres-brio-*` directories older than three
hours, covering runner interruption or loss of the SSH session in addition to
the workflows' immediate `always()` cleanup.

The dedicated database VM currently runs standalone Docker Compose rather than
joining the application Swarm. Do not run the following recovery-level command
for the ordinary Brio identity rollout; the protected workflow supplies and
validates the reviewed inputs:

```bash
: "${MAKEPAD_POSTGRES_BRIO_IDENTITY_BACKUP_DB_HOST:?set to the DB certificate SAN hostname}"
docker compose --env-file envs/production/.env.db -f compose.host.yml config
docker compose --env-file envs/production/.env.db -f compose.host.yml up -d --pull always --remove-orphans --wait
```

The standalone DB-VM deployment additionally requires
`MAKEPAD_POSTGRES_BRIO_IDENTITY_BACKUP_DB_HOST` to be exported as the exact DB
VM host or IP present in the PostgreSQL server certificate SAN. The encrypted
identity backup refuses any connection mode other than `verify-full`.
The current host private key contract is numeric owner/group `70:70`, mode
`0400`; the deploy preflight requires that exact verified live form without
copying the key into CI.
The workflow also refuses a Swarm node, pins Compose project `postgres`, and
requires the existing `postgres-postgres-1` container to have the exact Compose
project/service labels, host networking, pinned image, healthy state, and
`/var/lib/makepad/postgres:/var/lib/postgresql/data` read-write bind. It requires an exact restart
acknowledgement and confirmation of a current successful encrypted restore
test, and renders the Keycloak application HBA rule to one verified egress
`/32`. Candidate Compose, HBA, SQL, and scripts are staged and prevalidated.
Immediately before the first managed-file mutation, the deploy snapshots the
exact prior Compose inputs, HBA, scripts, affected backup credentials, and the
complete standalone Brio identity backup directory. Any
error or `HUP`/`INT`/`TERM` after that boundary restores the snapshot, recreates
the prior Compose project, and requires the exact PostgreSQL target to return
healthy. The candidate promotion recreates the fixed Compose project so the
updated bind-mounted HBA is loaded, then verifies TLS identity, plaintext rejection,
cross-database rejection, read-only backup access, and a newly published CMS
backup. The rollback is disarmed only after all those local probes and the fresh
encrypted backup pass. Local DB-VM probes and the host-network backup container set
`PGHOSTADDR=127.0.0.1` while retaining the certificate host in `PGHOST`, so
transport is deterministically local while `verify-full` still checks the
declared DNS or IP SAN. The identity backup HBA rule is correspondingly limited
to `127.0.0.1/32`; only the Keycloak application role receives the separately
rendered egress `/32` rule.

The host deployment preserves the existing host-network endpoint used by
Keycloak while requiring TLS and SCRAM for `runtrace` and
`keycloak_runtrace`. Other databases keep their existing SCRAM transport policy.

Required environment secrets:

- `DEPLOY_SSH_HOST`
- `DEPLOY_SSH_PORT`
- `DEPLOY_SSH_USER`
- `DEPLOY_SSH_PRIVATE_KEY`
- `DEPLOY_SSH_KNOWN_HOSTS`
- `DEPLOY_REMOTE_DIR`
- `DEPLOY_STACK_NAME`
- `DEPLOY_CATWLK_DB_NETWORK`
- `DEPLOY_LE_PETIT_COIN_DB_NETWORK`

Canary additionally requires:

- `DEPLOY_BRIO_STAGING_DB_NETWORK` set exactly to `makepad_brio_staging_db`;
  the workflow rejects alternate names so Brio and PostgreSQL cannot drift onto
  disconnected look-alike networks
- `POSTGRES_CANARY_SUPERUSER_PASSWORD`
- `POSTGRES_CA_PEM`
- `POSTGRES_SERVER_CERT_PEM`, whose SAN includes
  `makepad-postgres-brio-staging`
- `POSTGRES_SERVER_KEY_PEM`, matching that certificate
- `BRIO_STAGING_DB_PASSWORD`
- `BRIO_STAGING_BACKUP_DB_PASSWORD`
- `BRIO_BACKUP_RECIPIENT_CERT_PEM`, containing only the public recovery
  certificate

The canary workflow materializes these only in mode-0700 job directories with
mode-0600 files, transfers them to one job-scoped remote `/tmp` directory,
and removes local and remote job material in `always()` cleanup steps. Before
any mutation it validates exact managed destinations (including every existing
path component), immutable object digests, all network contracts, the current
stack identity, and both Compose and Swarm renderings. It atomically publishes
a root-owned transaction journal under
`/var/lib/makepad/postgres-recovery/brio-canary/<run>-<attempt>` containing the
exact managed-file, database, ACL/default-privilege, backup-directory, and
Swarm service pre-state. Replacements are staged beside their destinations and
promoted with same-filesystem renames. Any later error or signal restores the
database and host snapshot, rolls back each changed pre-existing service once
and verifies its exact prior Spec hash, and removes only objects labeled with
the current deployment ID. A SIGKILL leaves the journal for mandatory recovery
at the beginning of the next deployment. A failed compensation leaves
`RECOVERY_REQUIRED`; normal workflow and TTL cleanup preserve it. Passwords
are read from mounted files inside short-lived containers and never placed in
Docker or `psql` command arguments.

Canary acceptance uses a hardened one-shot backup container and does not force
a second update of the PostgreSQL or backup Swarm service. Because `docker
stack deploy` does not prune a service removed from a Compose file, a legacy
`${stack}_keycloak_brio_staging_backup` service causes deployment to fail
closed. Inventory its exact Spec and retire that exact service only through a
separately reviewed operation after the standalone `keycloak_brio_staging`
backup has been accepted; never use a broad stack prune for this migration.

The protected `staging-brio-identity-db` GitHub environment requires:

- secrets `BRIO_IDENTITY_DB_DEPLOY_SSH_HOST`,
  `BRIO_IDENTITY_DB_DEPLOY_SSH_PORT`,
  `BRIO_IDENTITY_DB_DEPLOY_SSH_USER`,
  `BRIO_IDENTITY_DB_DEPLOY_SSH_PRIVATE_KEY`, and
  `BRIO_IDENTITY_DB_DEPLOY_SSH_KNOWN_HOSTS`
- secrets `KEYCLOAK_BRIO_STAGING_DB_PASSWORD`,
  `KEYCLOAK_BRIO_STAGING_BACKUP_DB_PASSWORD`, and
  `BRIO_BACKUP_RECIPIENT_CERT_PEM`
- variable `BRIO_IDENTITY_DB_HOSTNAME`, equal to the server-certificate SAN
  used by Keycloak for the standalone DB endpoint; the current value is
  `65.21.134.125`, which is present as an IP SAN in the deployed certificate
- variable `BRIO_KEYCLOAK_DB_SOURCE_CIDR`, equal to Keycloak's verified single
  database egress `/32` (currently `88.99.209.165/32`); the Brio WireGuard
  tunnel is for Keycloak-to-MailDev traffic and is not a database route

Protect that environment with required reviewers. Dispatch `Deploy Brio
Identity Database` from `main`, type
`restart-standalone-postgres-for-brio-staging`, and confirm the restore gate
only after recording a successful restore of the current encrypted backup.
The SSH account must be non-root but has Docker access, which is root-equivalent
and therefore restricted to this reviewed deployment path.

All Brio workflow-supplied deployment, release, and CI credentials have one
canonical Proton Pass item and are copied only into the named, protected
GitHub environment. They are not repository or organization secrets, runner
configuration, or files on a persistent runner. Existing shared PostgreSQL
production credentials keep their established Proton items; this rollout does
not rename or duplicate them. Non-secret deployment constants remain protected
GitHub environment variables. The exact Brio inventory is:

| Canonical Proton Pass item | Protected GitHub environment | Exact mirrored fields |
| --- | --- | --- |
| `Hetzner App Server makepad` | `canary` and `production` | native fields `host`, `port`, `user`, `private_key`, and `known_hosts` map to the existing shared `DEPLOY_SSH_*` destinations |
| `Hetzner Database Server makepad` | `staging-brio-identity-db` | canonical fields `DEPLOY_SSH_HOST`, `DEPLOY_SSH_PORT`, `DEPLOY_SSH_USER`, `DEPLOY_SSH_PRIVATE_KEY`, and `DEPLOY_SSH_KNOWN_HOSTS` map only to the `BRIO_IDENTITY_DB_DEPLOY_SSH_*` aliases |
| `PostgreSQL · Keycloak cohort capture SSH` | `keycloak-cohort-restore` | dedicated `host`, `port`, `user`, `private_key`, and `known_hosts` fields map only to the `KEYCLOAK_COHORT_DB_SSH_*` aliases |
| `Brio Staging - PostgreSQL` | `canary` and `staging-brio-identity-db` | secrets `POSTGRES_CANARY_SUPERUSER_PASSWORD`, `BRIO_STAGING_DB_PASSWORD`, `BRIO_STAGING_BACKUP_DB_PASSWORD`, `KEYCLOAK_BRIO_STAGING_DB_PASSWORD`, and `KEYCLOAK_BRIO_STAGING_BACKUP_DB_PASSWORD` |
| `Brio Staging - PKI and Backup Keys` | `canary` and `staging-brio-identity-db` | secrets `POSTGRES_CA_PEM`, `POSTGRES_SERVER_CERT_PEM`, `POSTGRES_SERVER_KEY_PEM`, and public recipient certificate `BRIO_BACKUP_RECIPIENT_CERT_PEM` |
| `PostgreSQL · Brio identity release orchestrator` | `release-brio-identity-db` | secret `KEYCLOAK_RELEASE_ORCHESTRATOR_TOKEN` |
| `PostgreSQL · Keycloak cohort source reader` | `keycloak-cohort-restore` | secret `KEYCLOAK_COHORT_SOURCE_TOKEN` |
| `Makepad Docker Hardened Images` | `keycloak-cohort-restore` | canonical fields `DOCKERHUB_USERNAME` and `DOCKERHUB_PRO_PAT`, mirrored as secrets `DHI_REGISTRY_USERNAME` and `DHI_REGISTRY_PASSWORD` |

The shared workflows retain their existing GitHub classification for remote
directory and stack/network destinations. Only the two public standalone-host
inputs `BRIO_IDENTITY_DB_HOSTNAME` and `BRIO_KEYCLOAK_DB_SOURCE_CIDR` are
environment variables; the other reviewed destinations are environment
secrets because their workflows consume `secrets.*`.

Audit the reviewed policy and destination names without materializing fields:

```bash
./scripts/sync-github-environments.sh --check
```

After reviewing that result and receiving action-time approval, sync exactly
one environment with the matching confirmation string:

```bash
./scripts/sync-github-environments.sh --sync \
  --environment staging-brio-identity-db \
  --confirm Makepad-fr/postgres:staging-brio-identity-db
```

The helper streams values over standard input and never changes repository or
environment policy. Every listed environment, including `production`, has
exactly one custom branch deployment policy whose type is `branch` and whose
name is exactly `main`; GitHub's generic "protected branches" option is not an
equivalent restriction. A release is blocked if an item or field is missing,
if the pinned policy identity or required reviewers drift, or if GitHub differs
from the reviewed Proton version. See `docs/credential-sync.md` for the exact
read/write boundary and adversarial validation.

Audit all five policies without changing provider state:

```bash
python3 scripts/reconcile-github-environment-main-policy.py audit
```

Reconcile one environment only after reviewing its current protection rules.
The helper preserves the current wait timer and required reviewers, creates
the exact `main` branch rule before removing broader custom rules, uses bounded
fail-closed pagination, and verifies the provider read-back. Applying requires
an explicit repository/environment confirmation; for production use:

```bash
python3 scripts/reconcile-github-environment-main-policy.py apply \
  --environment production \
  --confirm Makepad-fr/postgres:production:exact-main
```

Run this only from an administrator workstation whose `gh` session has
environment-administration permission. The helper never reads or writes
environment secrets.

If automatic standalone rollback cannot re-establish the exact healthy target,
the deploy script first deletes all incoming job credentials, then retains a
root-owned mode-0700 recovery bundle under
`/var/lib/makepad/postgres-recovery/brio-identity/<run>-<attempt>` and leaves a
non-secret `RECOVERY_REQUIRED` marker in the run-scoped `/tmp` directory. The
workflow and three-hour cleaner deliberately skip that marked directory.
Operators must inspect and resolve the retained evidence from the DB VM, then
remove both exact run directories only after recovery is complete. The bundle
may contain the former managed backup credential and must never be copied into
Actions artifacts or ordinary logs.

The database-VM workflow's local probes do not prove the public route from the
Keycloak host. Release is deliberately two-phase. A successful `Deploy Brio
Identity Database` run stops after uploading exactly one 35-day artifact named
`brio-db-deployment-evidence-<run>-<attempt>` containing the single canonical
`brio-db-deployment-evidence.json` file. That artifact says only that the
standalone host deployment is ready; it never claims Keycloak-path success.

A reviewer then dispatches the separate protected `Release Brio Identity
Database` workflow with that exact PostgreSQL run ID and attempt. The protected
`release-brio-identity-db` environment supplies the dedicated
`KEYCLOAK_RELEASE_ORCHESTRATOR_TOKEN`. Its canonical credential must first be
stored in Proton Pass item `PostgreSQL · Brio identity release orchestrator`,
then mirrored only to that protected environment. Use a dedicated fine-grained
token or short-lived installation-token broker restricted to exactly
`Makepad-fr/postgres` and `Makepad-fr/keycloak`, with Metadata read, Contents
read, and Actions read/write; it must have no Administration, Environments,
Secrets, Members, Packages, Deployments, or organization-runner permission and
must never be an ambient maintainer PAT. Record the App installation or token
owner and a non-secret fingerprint in the same Proton item. The orchestrator independently requires the
PostgreSQL run to be completed successfully on `main`, fully paginates and validates the exact
artifact name, size, one-file ZIP shape, schema, commit, run, and attempt,
resolves the current exact Keycloak `main` SHA, and dispatches
`Makepad-fr/keycloak/.github/workflows/verify-brio-database.yml`. It accepts
only the exact completed verifier run and its single
`brio-db-path-attestation-<verifier-run>-<attempt>` artifact; it never creates,
copies, or synthesizes an attestation itself.
The bearer credential is supplied to each API request through curl's stdin-only
configuration and is never materialized in the persistent runner filesystem.

The protected `Verify Brio Identity Database Path` workflow has the run name
`Verify Brio DB path for PostgreSQL run <postgres-run-id>` and publishes the
`brio-db-path-ok` evidence. Its dedicated Keycloak runner verifies
`sslmode=verify-full` to `65.21.134.125`, the certificate IP SAN, exact
database/role, TLS 1.2 or 1.3, and server-observed source `88.99.209.165`; no
Keycloak database credential is granted to the PostgreSQL runner.

Pull-request and protected-main checks run through the repository's native
`CI` workflow on the existing Makepad runner. The workflow never uses
`pull_request_target`, never grants write permissions, and never exposes a
deployment environment to pull-request code.

## Keycloak cohort restore evidence

Before the five-realm Keycloak release, dispatch protected workflow `Verify
Keycloak Cohort Restore Compatibility` with the exact lowercase current
Keycloak protected-main SHA. There is no mutable rollout repository variable.
The workflow resolves `Makepad-fr/keycloak` main independently, checks out that
exact release, and verifies its pinned
`dhi.io/keycloak:26-debian13@sha256:fab1484b1762fd1269e63a40f068ec73ea75b498eaaa5d02f62f022a5d00ff0f`
runtime and upstream version `26.7.3`, the reviewed `26.8.1` pair
`dhi.io/keycloak:26.8.1-debian13@sha256:e32c433741f6c253fd410ad209f548cb962746b76f7bc19a2fe34466cbd8cc12`,
or the reviewed `26.8.2` pair
`dhi.io/keycloak:26.8.2-debian13@sha256:07a4c143921a2ec8c38f02fd608d72180fa5e6bf2ee539c371ba8a5e1402b3fd`.
`scripts/read-keycloak-runtime.py` rejects unknown, duplicate, missing, or
mismatched pins before capture. Build, restore and receipt use that same pair.

The protected release runner captures fresh custom-format, no-owner,
no-privilege dumps of exactly `keycloak_catwlk`, `keycloak_makepad`,
`keycloak_runtrace`, `keycloak_vestiaire`, and
`keycloak_vif` from the exact healthy production Compose container. Every dump
is structurally inspected. Each is then restored into a fresh internal Docker
network and disposable PostgreSQL instance. Catwlk uses the custom DHI-derived
provider image built from the exact checked-out Keycloak release; the other four
instances use the pinned base image. Each runtime must become ready and the v2
secret-safe fingerprints for realm settings/themes/SMTP, authentication flows,
roles/composites, clients/scopes/mappers, identity providers, components, and
required actions must remain stable. Canonical sorted rows are streamed into
SHA-256 and temporarily held in the job-scoped mode-0700 runtime directory for
exact before/after comparison. Raw values are never logged or uploaded; each
database's temporary copies are deleted after comparison, and failure cleanup
removes any remaining copies. The check fails when a required persistence table
disappears. Because Keycloak's schema is internal, a reviewed schema change
requires coordinated fingerprint/evidence
schema revisions rather than a silent fallback.
If a fingerprint differs, the workflow continues through the remaining
databases, logs bounded row counts and changed column names for every affected
category, then fails the run. Restore, startup, and schema errors still stop
immediately. Client diagnostics include added realm, scope, and protocol-mapper
names and types; component diagnostics include added policy names/types and
changed column names.
Unsafe identifiers are redacted and configuration values are never logged.
Diagnostics do not permit a migration or publish evidence. Review the exact
changes before adding any version-specific migration contract.
No dump is uploaded as an Actions artifact, and remote and local copies are
deleted in the always-cleanup step.

Success uploads exactly one artifact named
`keycloak-cohort-restore-evidence-<run>-<attempt>` containing only canonical
`keycloak-cohort-restore-evidence.json`, schema
`makepad.keycloak-cohort-restore-evidence.v2`. It binds the exact PostgreSQL
workflow/run/attempt/main SHA, exact Keycloak release SHA/base image/version,
the immutable locally built Catwlk image ID, fingerprint schema, and the sorted
five-instance list. Each entry contains its slug, database, fresh backup SHA-256,
exact runtime identity, category and combined hashes, and `passed` restore,
Keycloak-startup, and configuration-regression statuses. The Keycloak deployment
consumer must resolve that exact completed
successful main-branch workflow run and artifact; operator assertions are not
evidence.

The `keycloak-cohort-restore` environment is protected to `main` with required
reviewers. Provision its long-lived fields in Proton Pass first, then mirror
only to that environment:

| Proton Pass item | Protected environment fields |
| --- | --- |
| `PostgreSQL · Keycloak cohort source reader` | `KEYCLOAK_COHORT_SOURCE_TOKEN`, dedicated token/App broker restricted to `Makepad-fr/keycloak` with Metadata and Contents read only |
| `PostgreSQL · Keycloak cohort capture SSH` | dedicated `private_key`, `known_hosts`, `host`, `port`, and `user` fields mirrored to `KEYCLOAK_COHORT_DB_SSH_PRIVATE_KEY`, `KEYCLOAK_COHORT_DB_SSH_KNOWN_HOSTS`, `KEYCLOAK_COHORT_DB_SSH_HOST`, `KEYCLOAK_COHORT_DB_SSH_PORT`, and `KEYCLOAK_COHORT_DB_SSH_USER`; dedicated non-root Docker-capable DB capture account only |
| `Makepad Docker Hardened Images` | canonical `DOCKERHUB_USERNAME` and `DOCKERHUB_PRO_PAT` fields mirrored to `DHI_REGISTRY_USERNAME` and `DHI_REGISTRY_PASSWORD`, with read-only pull access to the exact reviewed Keycloak image |

The source token has no Actions write, Checks, Administration, Environments,
Secrets, Deployments, or organization permissions. The DB capture account has
no interactive command. Before adding its GitHub secret, an operator runs
`scripts/install-keycloak-cohort-capture-host.sh <capture-user>
<authorized-public-key-file>` as root on the database host. The installer writes
a root-owned `authorized_keys` forced command, disables forwarding and TTYs,
validates sshd, installs the reviewed capture helper, and enables the persistent
cohort cleanup timer. The workflow first proves the installed helper and
cleaner's exact SHA-256 digests, active timer, and successful last cleaner result,
then may issue only validated
`probe`/`capture`/`fetch`/`cleanup` commands. Checked-out code is never copied to
or executed on the database host.

Run `scripts/install-keycloak-cohort-cleaner.sh` as root on the protected release
runner host as well. The persistent timer removes expired exactly labeled cohort
containers and networks plus `/tmp/postgres-keycloak-cohort-*` directories after
three hours, including after host downtime. Disposable database and Keycloak
passwords are mode-0400 mounted files rather than Docker configuration
environment values. The ordinary `always()` step still removes local and remote
material immediately after a run.

Production additionally requires:

- `DEPLOY_VIF_DB_NETWORK`
- `DEPLOY_VIF_DB_PASSWORD`

Production can override the VIF database and role names with `DEPLOY_VIF_DB_NAME` and `DEPLOY_VIF_DB_USER`; both default to `vif`.
The VIF password is written only to a mode-0600 file inside a mode-0700,
job-scoped runtime directory. It is never persisted in `.env.deploy` or passed
through a `psql -v` argument; the stdin bootstrap reads it with `\getenv`.

`DEPLOY_SSH_USER` must be a non-root deployment account with the Docker permissions needed to create overlay networks and deploy the stack. The workflow rejects `DEPLOY_SSH_USER=root`.

Before an ordinary non-Brio deployment, provision the PostgreSQL superuser
password as a non-empty root-owned mode-0600 file on the database node. The
production default is `/etc/makepad/secrets/postgres-superuser-password`.
Canary's `/etc/makepad/secrets/postgres-canary-superuser-password` is instead
provisioned by its protected workflow environment. PostgreSQL receives the
value through `POSTGRES_PASSWORD_FILE`; helpers mount it read-only instead of
placing it in command arguments or tracked environment files.

Provision a private-CA-issued PostgreSQL server certificate before deployment.
Its SANs must include every hostname clients verify, including
`makepad-postgres`, `makepad-postgres-brio-staging`, and the DB VM hostname used
by Keycloak. Keep the unencrypted private key outside git. Canary automatically
creates and content-labels its required `v2` Swarm objects from protected
environment secrets, or rejects an existing name whose label/content differs.
The following commands describe the equivalent recovery operation and the
production object:

```sh
docker config create makepad_postgres_tls_cert_v1 /secure/path/server.crt
docker secret create makepad_postgres_tls_key_v1 /secure/path/server.key
docker config create makepad_postgres_canary_tls_cert_v2 /secure/path/canary-server.crt
docker secret create makepad_postgres_canary_tls_key_v2 /secure/path/canary-server.key
```

The names must match `MAKEPAD_POSTGRES_TLS_CERT_CONFIG` and `MAKEPAD_POSTGRES_TLS_KEY_SECRET` in the selected `.env.db`. Rotate by creating new versioned objects, updating those two names, and redeploying; never replace private-key material in place. Distribute only the issuing CA certificate to Runtrace, Brio, and Keycloak hosts. The deployment creates the versioned `MAKEPAD_POSTGRES_RUNTRACE_HBA_CONFIG` from the committed policy when absent and rejects content drift under an existing name. The policy rejects plaintext connections to `runtrace`, `keycloak_runtrace`, `brio_staging`, and `keycloak_brio_staging` and requires SCRAM authentication over TLS for those databases. Each Brio application and backup role is also rejected from every database except its named target; unrelated shared databases retain their current SCRAM transport policy during migration.
The Brio HBA policy uses fresh immutable `makepad_postgres_canary_runtrace_hba_v3`
and `makepad_postgres_runtrace_hba_v3` object names; deployed `v2` objects are
historical and must never be replaced or relabelled in place.

The workflow copies checked-in deployment entrypoints and deploys only the
PostgreSQL stack. Canary first validates the password and CA files, certificate
chain, certificate/key match, seven-day expiry margin, and exact
`makepad-postgres-brio-staging` SAN. A mismatch fails before stack deployment.
If a configured database network is absent it is created as an encrypted
overlay; existing network drift fails closed. After exact-image convergence,
the canary entrypoint runs the idempotent app bootstrap, proves the alias and
`sslmode=verify-full` connection, proves plaintext and cross-database access are
rejected, proves the backup role is read-only, then requires a new checksummed
CMS-encrypted backup before the workflow succeeds.

## Catwlk Application Backup And Restore

The standalone DB host's `makepad-postgres-backup.timer` runs
`scripts/backup-postgres.sh` at 02:15 local time. It captures exactly
`catwlk_production`, `catwlk_canary`, and PostgreSQL globals from the pinned,
healthy PostgreSQL 16.15 container; validates both custom-format dumps; and
uploads checksummed files to the encrypted off-host Restic repository. This job
does **not** back up `keycloak_catwlk` or any other Keycloak database.

On `db-server-1`, keep the Restic repository and password-file settings in
root-owned mode-0600 `/etc/makepad/backups/restic-postgres.env`. Add
`MAKEPAD_POSTGRES_BACKUP_PATH=/var/backups/makepad/postgres` there and keep that
directory root-owned and non-symlinked. Deploy the reviewed script, its
`scripts/lib/catwlk-backup-contract.sh` dependency, and the matching
`systemd/makepad-postgres-backup.*` units, reload systemd, then start
the service once before relying on the timer. A future PostgreSQL image change
must update the exact image guard after a reviewed restore test.

Each scheduled snapshot is tagged `catwlk-postgres-nightly`. Retention selects
**only** that tag and groups by host and tag, keeping at least 30 daily and 12
monthly snapshots. Historical untagged Catwlk snapshots, one-off Catwlk
recovery points, Keycloak snapshots, and other applications' snapshots are
outside this selection. The job intentionally
does not delete local backup directories. Before enabling the timer, run the
scoped `restic forget --dry-run` with the same tag/group/retention arguments,
and restore the newest exact snapshot into an isolated PostgreSQL 16 container.
Monitor service failures and snapshot age; a successful `pg_dump` without an
off-host snapshot and restore check is not verified recovery coverage.

## Runtrace Backup And Restore

Production runs a dedicated unprivileged backup service on the PostgreSQL node. It connects with `sslmode=verify-full`, creates PostgreSQL custom-format dumps for both `runtrace` and `keycloak_runtrace`, validates each archive with `pg_restore --list`, writes SHA-256 checksums, and publishes a health timestamp. The first backup runs when the service starts; later backups run every six hours by default and are retained for 35 days.

Before production deployment, provision the backup directory and a dedicated copy of the PostgreSQL superuser credential for container uid 70. The backup directory must be on storage that is replicated or transferred off the database node; a directory on the same physical data disk is not a disaster-recovery backup.

```bash
sudo install -d -o 70 -g 70 -m 0700 /var/lib/makepad/postgres-backups/runtrace
sudo install -o 70 -g 70 -m 0400 /secure/path/postgres-superuser-password \
  /etc/makepad/secrets/postgres-backup-password
```

The production deploy preflight rejects a missing/symlinked backup path, incorrect owner or mode, an invalid credential file, and a missing or writable PostgreSQL CA. Monitor the `runtrace_backup` service health and copy each completed timestamp directory plus `last-success.json` to an independently administered storage account. Alert before the health timestamp exceeds two backup intervals.

At least quarterly, and before a paid launch or material database upgrade, restore the newest backup into two empty non-production databases. Put certificate-verified connection and password settings in a root-owned libpq service file so credentials do not appear in process arguments, then run:

```bash
export PGSERVICEFILE=/etc/makepad/postgres-restore-services.conf
export RUNTRACE_RESTORE_SERVICE=runtrace_restore_test
export KEYCLOAK_RUNTRACE_RESTORE_SERVICE=keycloak_runtrace_restore_test
export RUNTRACE_RESTORE_CONFIRM=replace-nonproduction-restore-targets
scripts/verify-runtrace-restore.sh /var/lib/makepad/postgres-backups/runtrace/<timestamp>
```

Record the timestamp, artifact checksum, duration, and operator in Runtrace backup/restore evidence. The restore verifier intentionally refuses to run without the exact non-production replacement acknowledgement and validates that both durable state schemas exist after restore.

## Brio Encrypted Backup And Restore

Brio uses two isolated backup services because its staging application database
and Keycloak database live on different PostgreSQL deployments:

- Canary `brio_staging_backup` attaches only to `makepad_brio_staging_db`,
  connects as the read-only `brio_staging_backup` role, and dumps only
  `brio_staging` through `makepad-postgres-brio-staging`.
- The standalone DB-VM `keycloak_brio_staging_backup` dumps only
  `keycloak_brio_staging` as the read-only
  `keycloak_brio_staging_backup` role and uses the certificate-SAN hostname
  configured in `MAKEPAD_POSTGRES_BRIO_IDENTITY_BACKUP_DB_HOST`. There is no
  Swarm form of this identity backup service.

Both services use the pinned official
`postgres:16-bookworm@sha256:bb3e1a57e5407e0a5280b4211980a5e537f4abd234a87014ac979849a78dd825`
image, which supplies PostgreSQL 16 clients and OpenSSL. Each `pg_dump`
custom-format stream passes through a mode-0600 FIFO directly into an OpenSSL
CMS AES-256-GCM envelope. A plaintext dump is never written or published. Only
the encrypted `<database>.dump.cms`, checksummed metadata, and a health marker
are atomically published. Connections require `sslmode=verify-full`, backups
run every six hours, and timestamp directories are retained for exactly 35
days.

Create the X.509 encryption recipient and its private key in an offline recovery
environment. Install only the public recipient certificate on both database
hosts at `/etc/makepad/tls/backups/brio-recipient.crt`; the recovery private key
must never be copied to a database host, backup container, repository, CI
secret, or ordinary application secret store. Provision the service inputs:

```bash
# Canary application database host.
sudo install -d -o 999 -g 999 -m 0700 /var/lib/makepad/postgres-backups/brio-staging
sudo install -o 999 -g 999 -m 0400 /secure/path/brio-staging-backup-role-password \
  /etc/makepad/secrets/postgres-brio-app-backup-password

# Production identity database host.
sudo install -d -o 999 -g 999 -m 0700 /var/lib/makepad/postgres-backups/keycloak-brio-staging
sudo install -o 999 -g 999 -m 0400 /secure/path/keycloak-brio-staging-backup-role-password \
  /etc/makepad/secrets/postgres-brio-identity-backup-password

# Public encryption material only; retain the matching private key offline.
sudo install -d -o root -g root -m 0755 /etc/makepad/tls/backups
sudo install -o root -g root -m 0444 /secure/path/brio-recipient.crt \
  /etc/makepad/tls/backups/brio-recipient.crt
```

The canary Swarm and standalone DB-VM deploy preflights copy the tracked backup
scripts, reject symlinked inputs, require each backup directory to be owned by
uid 999 with mode 0700, require each database credential to be owned by uid 999
with mode 0400, and require a root-owned, non-writable public recipient
certificate that remains valid for at least seven days and can create a CMS
AES-256-GCM envelope.
Each mounted credential is the password for its database-specific backup role;
never place a PostgreSQL superuser or application-owner password in either
backup credential file. The backup command refuses any role other than the
expected `brio_staging_backup` or `keycloak_brio_staging_backup` identity.

The host paths above are local staging artifacts, not disaster-recovery
storage. Replicate every completed timestamp directory and `last-success.json`
from each host to independently administered off-host storage without
decrypting it. Preserve the 35-day encrypted retention window there and alert
before either health marker exceeds two backup intervals.

Restore verification requires the newest application and identity timestamp
directories, an external copy of the public certificate and private key, two
explicit non-production libpq services, and a mode-0700 temporary directory.
Both libpq service names must end in `_restore_test` as an additional guard
against selecting an ordinary runtime service.
The temporary directory should be a dedicated tmpfs because it is the only
place where the verifier writes plaintext. The verifier checks the envelopes
and checksums before decrypting, validates each custom archive, restores with a
single transaction and exit-on-error, and requires `schema_migrations` plus
`communities` for Brio and `realm` for Keycloak:

```bash
export PGSERVICEFILE=/secure/restore/postgres-restore-services.conf
export BRIO_APP_RESTORE_SERVICE=brio_app_restore_test
export BRIO_KEYCLOAK_RESTORE_SERVICE=brio_keycloak_restore_test
export BRIO_RESTORE_RECIPIENT_CERT=/offline-recovery/brio-recipient.crt
export BRIO_RESTORE_RECIPIENT_KEY=/offline-recovery/brio-recipient.key
export BRIO_RESTORE_TEMP_ROOT=/run/brio-restore-tmpfs
export BRIO_RESTORE_CONFIRM=replace-nonproduction-brio-restore-targets
scripts/verify-brio-encrypted-restore.sh \
  /off-host/brio-staging/<timestamp> \
  /off-host/keycloak-brio-staging/<timestamp>
```

Keep the service file and recovery private key non-symlinked and accessible only
to the restore operator. Record the source timestamps, artifact checksums,
recipient-certificate fingerprint, target names, duration, result, and operator.
Off-host replication and a successful recorded restore of both databases remain
external release gates; repository tests cannot attest that those operational
steps occurred.

## Application Databases

Create one database and one dedicated user per application.

Vif, Makepad, Vestiaire, Runtrace, and Brio staging Keycloak use these databases and roles:

| Application | Database | Role |
| --- | --- | --- |
| Vif | `keycloak_vif` | `keycloak_vif_app` |
| Makepad | `keycloak_makepad` | `keycloak_makepad_app` |
| Vestiaire | `keycloak_vestiaire` | `keycloak_vestiaire_app` |
| Runtrace Keycloak | `keycloak_runtrace` | `keycloak_runtrace_app` |
| Brio staging Keycloak | `keycloak_brio_staging` | `keycloak_brio_staging_app` |

Runtrace application persistence uses:

| Application | Database | Role |
| --- | --- | --- |
| Runtrace app | `runtrace` | `runtrace_app` |

OpenPanel application persistence uses:

| Application | Database | Role |
| --- | --- | --- |
| OpenPanel app | `openpanel` | `openpanel_app` |

Brio staging application persistence and backups use:

| Purpose | Database | Role |
| --- | --- | --- |
| Brio staging app | `brio_staging` | `brio_staging_app` |
| Brio staging read-only backup | `brio_staging` | `brio_staging_backup` |
| Brio Keycloak read-only backup | `keycloak_brio_staging` | `keycloak_brio_staging_backup` |

Run the idempotent bootstrap with generated passwords. `POSTGRES_ADMIN_URL` must be a PostgreSQL superuser connection URI for the target server, usually using the `postgres` role, because the bootstrap creates roles, sets passwords, creates databases, and assigns database ownership. Run it on the database host over a Unix-domain socket, for example: `postgresql:///postgres?host=%2Fvar%2Frun%2Fpostgresql&user=postgres`. If remote administration is unavoidable, use the certificate-SAN hostname with `sslmode=verify-full`, the issuing CA, and a protected libpq password source. Both targeted Brio bootstraps inspect their own session and refuse a remote plaintext administrator session before changing any role or password.

```bash
: "${POSTGRES_ADMIN_URL:?set POSTGRES_ADMIN_URL to a PostgreSQL superuser connection URI}"
: "${KEYCLOAK_VIF_DB_PASSWORD:?set KEYCLOAK_VIF_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_MAKEPAD_DB_PASSWORD:?set KEYCLOAK_MAKEPAD_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_VESTIAIRE_DB_PASSWORD:?set KEYCLOAK_VESTIAIRE_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_RUNTRACE_DB_PASSWORD:?set KEYCLOAK_RUNTRACE_DB_PASSWORD to a generated password}"
: "${RUNTRACE_DB_PASSWORD:?set RUNTRACE_DB_PASSWORD to a generated password}"
: "${OPENPANEL_DB_PASSWORD:?set OPENPANEL_DB_PASSWORD to a generated password}"
: "${BRIO_STAGING_DB_PASSWORD:?set BRIO_STAGING_DB_PASSWORD to a generated password}"
: "${BRIO_STAGING_BACKUP_DB_PASSWORD:?set BRIO_STAGING_BACKUP_DB_PASSWORD to a distinct generated password}"

psql "$POSTGRES_ADMIN_URL" \
  -v keycloak_vif_app_password="$KEYCLOAK_VIF_DB_PASSWORD" \
  -v keycloak_makepad_app_password="$KEYCLOAK_MAKEPAD_DB_PASSWORD" \
  -v keycloak_vestiaire_app_password="$KEYCLOAK_VESTIAIRE_DB_PASSWORD" \
  -v keycloak_runtrace_app_password="$KEYCLOAK_RUNTRACE_DB_PASSWORD" \
  -f bootstrap/keycloak-new-instances.sql

psql "$POSTGRES_ADMIN_URL" \
  -v runtrace_app_password="$RUNTRACE_DB_PASSWORD" \
  -f bootstrap/runtrace-app.sql

# Use this targeted bootstrap when the other Keycloak databases already exist.
psql "$POSTGRES_ADMIN_URL" \
  -v keycloak_runtrace_app_password="$KEYCLOAK_RUNTRACE_DB_PASSWORD" \
  -f bootstrap/keycloak-runtrace-app.sql

: "${KEYCLOAK_BRIO_STAGING_DB_PASSWORD:?set KEYCLOAK_BRIO_STAGING_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_BRIO_STAGING_BACKUP_DB_PASSWORD:?set KEYCLOAK_BRIO_STAGING_BACKUP_DB_PASSWORD to a distinct generated password}"
psql "$POSTGRES_ADMIN_URL" \
  -v keycloak_brio_staging_app_password="$KEYCLOAK_BRIO_STAGING_DB_PASSWORD" \
  -v keycloak_brio_staging_backup_password="$KEYCLOAK_BRIO_STAGING_BACKUP_DB_PASSWORD" \
  -f bootstrap/keycloak-brio-staging.sql

psql "$POSTGRES_ADMIN_URL" \
  -v openpanel_app_password="$OPENPANEL_DB_PASSWORD" \
  -f bootstrap/openpanel-app.sql

psql "$POSTGRES_ADMIN_URL" \
  -v brio_staging_app_password="$BRIO_STAGING_DB_PASSWORD" \
  -v brio_staging_backup_password="$BRIO_STAGING_BACKUP_DB_PASSWORD" \
  -f bootstrap/brio-staging-app.sql
```

The backup roles have no ownership or write privileges, default to read-only
transactions, and receive only schema usage plus `SELECT` on current and future
tables and sequences in their own database. Keep all four Brio credentials
distinct.

The current production Keycloak environments connect with the DB VM host:

```text
postgres://keycloak_vif_app:<secret>@<db-vm-host>:5432/keycloak_vif?sslmode=disable
postgres://keycloak_makepad_app:<secret>@<db-vm-host>:5432/keycloak_makepad?sslmode=disable
postgres://keycloak_vestiaire_app:<secret>@<db-vm-host>:5432/keycloak_vestiaire?sslmode=disable
postgres://keycloak_runtrace_app:<secret>@<db-vm-host>:5432/keycloak_runtrace?sslmode=verify-full&sslrootcert=/etc/makepad/tls/postgres/ca.crt
postgres://keycloak_brio_staging_app:<secret>@<db-vm-host>:5432/keycloak_brio_staging?sslmode=verify-full&sslrootcert=/etc/makepad/tls/postgres/ca.crt
postgres://runtrace_app:<secret>@<db-vm-host>:5432/runtrace?sslmode=verify-full&sslrootcert=/etc/runtrace/postgres/ca.crt
postgres://openpanel_app:<secret>@<db-vm-host>:5432/openpanel?schema=public&sslmode=disable
postgres://brio_staging_app:<secret>@makepad-postgres-brio-staging:5432/brio_staging?sslmode=verify-full&sslrootcert=/etc/brio/postgres/ca.crt
```

Stacks deployed through this repository's shared overlay network should use the `makepad-postgres` alias instead:

```text
postgres://keycloak_vif_app:<secret>@makepad-postgres:5432/keycloak_vif?sslmode=disable
postgres://keycloak_makepad_app:<secret>@makepad-postgres:5432/keycloak_makepad?sslmode=disable
postgres://keycloak_vestiaire_app:<secret>@makepad-postgres:5432/keycloak_vestiaire?sslmode=disable
postgres://keycloak_runtrace_app:<secret>@makepad-postgres:5432/keycloak_runtrace?sslmode=verify-full&sslrootcert=/etc/makepad/tls/postgres/ca.crt
postgres://runtrace_app:<secret>@makepad-postgres:5432/runtrace?sslmode=verify-full&sslrootcert=/etc/runtrace/postgres/ca.crt
postgres://openpanel_app:<secret>@makepad-postgres:5432/openpanel?schema=public&sslmode=disable
```

Le Petit Coin uses the app-specific overlay alias:

```text
postgres://le_petit_coin_canary_app:<secret>@makepad-postgres-le-petit-coin:5432/le_petit_coin_canary?sslmode=disable
postgres://le_petit_coin_app:<secret>@makepad-postgres-le-petit-coin:5432/le_petit_coin?sslmode=disable
```

The production VIF app uses its app-specific overlay alias and deploy-time provisioned database:

```text
postgres://vif:<secret>@makepad-postgres-vif:5432/vif?sslmode=disable
```

Brio staging uses only its isolated encrypted overlay and certificate-matching alias:

```text
postgres://brio_staging_app:<secret>@makepad-postgres-brio-staging:5432/brio_staging?sslmode=verify-full&sslrootcert=/etc/brio/postgres/ca.crt
```

Brio release evidence observes the shared database runtime without receiving a
database or deployment credential. After deriving the public half of Brio's
dedicated release-observer SSH key from its canonical Proton Pass item, install
the bounded host observer once as root:

```sh
scripts/install-brio-runtime-observer.sh \
  scripts/brio-runtime-observe.sh \
  scripts/brio-postgres-control-receipt.py \
  /secure/operator-path/brio-release-observer.pub
```

The installer creates a locked `brio-runtime-observer` account whose key is
bound with OpenSSH `restrict` to one root-owned command. The command accepts
only `shared-runtime-observe`; it verifies the exact healthy standalone
`postgres/postgres` Compose unit, binds the running image content to its
immutable reference, and returns bounded image, version, and lifecycle JSON.
The root-owned helper opens a fixed read-only local `psql` transaction against
PostgreSQL's system settings and `pg_hba_file_rules`; it never selects an
application table or accepts a caller-selected SQL statement. It requires live
TLS, SCRAM password encryption, the exact ordered Brio application/identity and
backup HBA allows/rejects, and zero HBA parse errors. Credential-free local
`psql` probes must be rejected by the two leading `hostnossl` rules before
authentication. A PostgreSQL SSLRequest then upgrades a connection to
`127.0.0.1` twice and verifies the same live server certificate against the
root-owned CA for both the Brio application alias
`makepad-postgres-brio-staging` and the reviewed identity-host IP. The emitted
`makepad.brio.runtime-controls.v1` receipt contains only normalized settings,
HBA identities, host-network/listener identity, per-path TLS protocols, explicit
verify-full results, and the shared server-certificate SHA-256 fingerprint. It
does not copy the certificate's raw SAN list and never contains a password,
connection credential, database row, private key, or probe error body. The SSH
boundary cannot inspect container environment or mounts, run arbitrary Docker
commands, or mutate the host. Never install a deployment key for this account
or mirror the observer private key to this repository.

If production overrides `DEPLOY_VIF_DB_NAME` or `DEPLOY_VIF_DB_USER`, use those values in the connection URI.

## Validation

Run the static deployment checks and the disposable PostgreSQL 16 bootstrap test:

```sh
./scripts/validate-postgres-config.sh
./scripts/test-brio-bootstrap.sh
./scripts/test-brio-encrypted-backup.sh
./scripts/test-brio-encrypted-restore.sh
./scripts/test-brio-deploy-guards.sh
./scripts/test-brio-deployment-contracts.sh
./scripts/test-brio-deployment-failures.sh
./scripts/test-brio-runtime-observer.sh
```

Run the local static checks before opening a deployment PR:

```bash
bash scripts/validate-postgres-config.sh
bash scripts/test-runtrace-tls-policy.sh
bash scripts/test-runtrace-backup.sh
bash scripts/test-brio-encrypted-backup.sh
bash scripts/test-brio-encrypted-restore.sh
bash scripts/test-brio-deploy-guards.sh
bash scripts/test-brio-deployment-contracts.sh
bash scripts/test-brio-deployment-failures.sh
bash scripts/test-brio-runtime-observer.sh
```

## Makepad Scan

Scanner metadata uses makepad_scan owned by makepad_scan_app on the existing DB VM. Apply bootstrap/makepad-scan-app.sql with a dedicated password, then install config/makepad-scan-hba.conf before shared catch-all rules. TLS verify-full uses db-server-1 over 10.80.0.2. Do not replace the shared database instance.

Scanner HBA preparation: `python3 scripts/prepare-scan-hba.py ACTIVE_FILE NEW_CANDIDATE`
adds only the scanner rules before the shared fallback. It refuses ambiguous or
conflicting policy and never edits the active server. Run
`python3 scripts/test-scan-hba.py` before deployment. Preserve the active HBA
and validate `pg_hba_file_rules` before reloading. The current host uses a file
bind mount: replacing its inode will not update the container's mounted file.

## Database separation operations

The [September 2026 migration record](operations/database-separation-20260916/README.md) describes the standalone Sentry storage migration. These operational tools do not alter this repository's shared PostgreSQL deployment.
## CartHop

`bootstrap/carthop-app.sql` creates only the dedicated `carthop` database and `carthop_app` role. Supply `carthop_app_password` from the host secret store for a fresh installation; verified existing installations need no password on rerun. No password belongs in git. The script refuses to rotate credentials or take over an existing database/role. PUBLIC has no access to this database. Runtime clients use the dedicated DB VM endpoint with `sslmode=verify-full` and the PostgreSQL CA, following the existing application VM topology.

Apply only this bootstrap for CartHop; it does not require redeploying PostgreSQL or changing other application schemas. CartHop owns its migrations and its database/media backup and restore verification in `Makepad-fr/carthop/deploy`.

`./scripts/test-carthop-bootstrap.sh` starts an isolated disposable PostgreSQL container to verify initial provisioning, safe reruns and rejection of overprivileged pre-existing roles. Existing incomplete or overprivileged CartHop installations fail closed; operators must inspect them instead of silently taking ownership.
## Visitaki scoped preview databases

`bootstrap/visitaki.sql` prepares `visitaki` and `keycloak_visitaki`, owned by
separate non-superuser login roles with bounded connections. Supply generated
passwords through a private psql input file, never command-line arguments or logs.
Bootstrap does not rotate credentials on existing roles. Run the scoped HBA
preflight before activation and retain a rollback copy of the live file.

`config/visitaki-pg_hba.conf` is a dormant include block, not an installed policy.
It requires TLS and denies cross-database access for both Visitaki roles. The app
uses the existing private app-to-database path. The existing Keycloak tunnel is
SMTP-only; do not repurpose it. A separate verified private database path must be
prepared before adding Visitaki's identity source. Visitaki's dedicated instance
now targets the application VM and its verified `10.80.0.1/32` WireGuard source;
the identity role is admitted only to `keycloak_visitaki` over TLS. Clients resolve certificate
name `makepad-postgres` to their private endpoint and use `verify-full` with the
existing CA. Neither the certificate nor another product's HBA rules need change.

After the scoped HBA update, run `python3 scripts/probe-visitaki-identity.py
--context makepad-app` with the identity password supplied on stdin by the secret
manager. It authenticates over the private route with `verify-full` and verifies
that application/default databases and plaintext connections are denied. Output
is a sanitized JSON receipt; the probe publishes no ports and removes its own
temporary clients even when a connection times out.

`scripts/test-visitaki-bootstrap.sh` tests repeatable bootstrap, cross-database
isolation and a dump/restore against a disposable local PostgreSQL cluster.
`scripts/backup-visitaki.sh` uses root-owned libpq services `visitaki_backup` and
`keycloak_visitaki_backup`, checks their actual database names, creates checksummed
custom-format dumps, and refuses symlink roots. Install it in the existing backup
scheduler only after the service credentials and encrypted backup destination
are provisioned. A successful local test is not production backup coverage or
production restore evidence. Keep failed `.partial` files for diagnosis and do
not prune the last successful recovery point during rollout.
# Visitaki encrypted backups

On the standalone database host, `scripts/visitaki-encrypted-backup.py backup`
backs up only `visitaki` and `keycloak_visitaki` to the existing encrypted Restic
repository configured by `/etc/makepad/backups/restic-postgres.env`. It uses the
running PostgreSQL container's credentials internally, writes mode-0600 temporary
dumps, and removes those plaintext dumps after the attempt. It never changes
shared retention or deletes repository snapshots. The root-owned receipts live
under `/var/lib/makepad/visitaki-postgres-backup`.

Run `restore --snapshot <snapshot-id>` to retrieve and checksum both dumps, then
restore them into an isolated container with no network or published ports.
Successful archive creation alone is not restore evidence. Install the reviewed
script at `/srv/makepad/visitaki-backups/visitaki-encrypted-backup.py` and the two
`systemd/visitaki-postgres-backup.*` units only after the initial backup and restore
pass. Enable only the Visitaki timer; preserve other applications' jobs. MinIO
objects require separate backup coverage.

## PostgreSQL 19 default and existing clusters

The configuration validator requires matching immutable fallback digests across
the base, host and backup-service Compose references. Regression tests reject a
split fallback pin and an accidental production major-version override change.

The Compose fallback image is PostgreSQL 19. Production and canary environment
files still explicitly select PostgreSQL 16; changing the default does not perform
a production major upgrade. Both Compose entry points set `PGDATA` explicitly to
`/var/lib/postgresql/data`, matching the existing bind mount for either version.
Without this setting, the PostgreSQL 19 image rejects that legacy mount layout.

Never point PostgreSQL 19 at an existing 16 data directory as an upgrade method.
The server must refuse that directory, and the 16 image must be able to restart it
unchanged. A real major upgrade requires a separate target directory, verified
backup/restore or a reviewed `pg_upgrade` procedure, application compatibility
checks, and an explicit cutover of the environment pin. Keep the predecessor
directory and backup until rollback acceptance is complete.

`./scripts/test-postgres-major-compat.sh` uses isolated volumes and synthetic rows
to check fresh 19 persistence, logical 16-to-19 restore, refusal of an in-place
image swap, and successful restart of the untouched 16 cluster. These tests do
not authorize or claim a production data migration.

### Shared PostgreSQL image upgrade verification

The shared production image is selected by `POSTGRES_IMAGE` in
`envs/production/.env.db`; changing only a Compose default does not override it.
The isolated Brio canary has its own image selection and release process.

Before a shared production image upgrade, CI runs
`scripts/test-postgres-image-upgrade.sh` against disposable local volumes. It
checks the previous image's data directory with the candidate image, preserving
payload checksums, ownership and extensions, then restores the pre-upgrade
logical backup using the previous image. CartHop bootstrap and Runtrace TLS
fixtures also use the production candidate. These fixtures do not replace a
fresh verified backup of every production database or a scoped rollout and
rollback plan for the shared service.

## Amiary database isolation

Amiary provisions separate production, canary and identity databases and roles. This PR preserves the current production PostgreSQL image; a major upgrade requires its own restored-data release. The five-database backup/restore helpers are named `run-amiary-shared-backup.sh` and `verify-amiary-shared-restore.sh` and do not replace the active Runtrace schedule. Configure and restore-test the new job before enabling it.

For Amiary, use separate production and canary login roles for migrations, the
API, and the graph worker. Shared `NOLOGIN` roles carry object privileges while
the environment-specific logins carry credentials and database access:

| Environment | Database | Purpose | Login role | Membership / ownership |
| --- | --- | --- | --- | --- |
| Production | `amiary` | Migrations | `amiary_migrator` | Database owner; may `SET ROLE amiary_security_definer` |
| Production | `amiary` | API | `amiary_api_prod` | Inherits `amiary_api`; direct `CONNECT` only |
| Production | `amiary` | Graph worker | `amiary_worker_prod` | Inherits `amiary_worker`; direct `CONNECT` only |
| Canary | `amiary_canary` | Migrations | `amiary_canary_migrator` | Database owner; may `SET ROLE amiary_security_definer` |
| Canary | `amiary_canary` | API | `amiary_api_canary` | Inherits `amiary_api`; direct `CONNECT` only |
| Canary | `amiary_canary` | Graph worker | `amiary_worker_canary` | Inherits `amiary_worker`; direct `CONNECT` only |
| Identity | `keycloak_amiary` | Keycloak | `keycloak_amiary_app` | Database owner; no Amiary capability membership |
| Shared | Five protected databases | Backup | `makepad_backup` | `NOINHERIT`; may `SET ROLE makepad_backup_reader`; HBA-denied elsewhere |

`amiary_api` and `amiary_worker` are constrained `NOLOGIN NOBYPASSRLS` roles.
Application migrations grant them only the schema, table, sequence, and
function privileges each service needs. `amiary_security_definer` is a
`NOLOGIN BYPASSRLS` function-owner role with no database `CONNECT`; it is not
granted to API, worker, or Keycloak logins. Only the two migrators receive a
non-inherited, non-admin membership that permits an explicit `SET ROLE` while
installing reviewed security-definer functions.

Generate eight independent passwords and provision the three databases plus
the shared read-only backup login:

```bash
: "${POSTGRES_ADMIN_URL:?set POSTGRES_ADMIN_URL to a PostgreSQL superuser connection URI}"
: "${AMIARY_MIGRATOR_DB_PASSWORD:?set AMIARY_MIGRATOR_DB_PASSWORD to a generated password}"
: "${AMIARY_API_DB_PASSWORD:?set AMIARY_API_DB_PASSWORD to a generated password}"
: "${AMIARY_WORKER_DB_PASSWORD:?set AMIARY_WORKER_DB_PASSWORD to a generated password}"
: "${AMIARY_CANARY_MIGRATOR_DB_PASSWORD:?set AMIARY_CANARY_MIGRATOR_DB_PASSWORD to a generated password}"
: "${AMIARY_CANARY_API_DB_PASSWORD:?set AMIARY_CANARY_API_DB_PASSWORD to a generated password}"
: "${AMIARY_CANARY_WORKER_DB_PASSWORD:?set AMIARY_CANARY_WORKER_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_AMIARY_DB_PASSWORD:?set KEYCLOAK_AMIARY_DB_PASSWORD to a generated password}"
: "${MAKEPAD_BACKUP_DB_PASSWORD:?set MAKEPAD_BACKUP_DB_PASSWORD to a generated password}"

psql "${POSTGRES_ADMIN_URL}" \
  -v amiary_migrator_password="${AMIARY_MIGRATOR_DB_PASSWORD}" \
  -v amiary_api_prod_password="${AMIARY_API_DB_PASSWORD}" \
  -v amiary_worker_prod_password="${AMIARY_WORKER_DB_PASSWORD}" \
  -v amiary_canary_migrator_password="${AMIARY_CANARY_MIGRATOR_DB_PASSWORD}" \
  -v amiary_api_canary_password="${AMIARY_CANARY_API_DB_PASSWORD}" \
  -v amiary_worker_canary_password="${AMIARY_CANARY_WORKER_DB_PASSWORD}" \
  -v keycloak_amiary_app_password="${KEYCLOAK_AMIARY_DB_PASSWORD}" \
  -v makepad_backup_password="${MAKEPAD_BACKUP_DB_PASSWORD}" \
  -f bootstrap/amiary-apps.sql
```

The bootstrap removes public database privileges, repairs role and ownership
drift on every run, and grants API/worker logins only `CONNECT` to their own
environment. Application schema migrations remain in `Makepad-fr/amiary`.

Use the purpose-specific DSN; never run the API or worker through a migrator
connection. The CA path below is the backend container contract:

```text
postgres://amiary_migrator:<secret>@<db-vm-host>:5432/amiary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://amiary_api_prod:<secret>@<db-vm-host>:5432/amiary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://amiary_worker_prod:<secret>@<db-vm-host>:5432/amiary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://amiary_canary_migrator:<secret>@<db-vm-host>:5432/amiary_canary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://amiary_api_canary:<secret>@<db-vm-host>:5432/amiary_canary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://amiary_worker_canary:<secret>@<db-vm-host>:5432/amiary_canary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://keycloak_amiary_app:<secret>@<db-vm-host>:5432/keycloak_amiary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
postgres://makepad_backup:<secret>@<db-vm-host>:5432/amiary?sslmode=verify-full&sslrootcert=/run/secrets/database_ca
```

```bash
: "${POSTGRES_ADMIN_URL:?set POSTGRES_ADMIN_URL to a PostgreSQL superuser connection URI}"
: "${KEYCLOAK_VIF_DB_PASSWORD:?set KEYCLOAK_VIF_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_MAKEPAD_DB_PASSWORD:?set KEYCLOAK_MAKEPAD_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_VESTIAIRE_DB_PASSWORD:?set KEYCLOAK_VESTIAIRE_DB_PASSWORD to a generated password}"
: "${KEYCLOAK_RUNTRACE_DB_PASSWORD:?set KEYCLOAK_RUNTRACE_DB_PASSWORD to a generated password}"
: "${RUNTRACE_DB_PASSWORD:?set RUNTRACE_DB_PASSWORD to a generated password}"
: "${OPENPANEL_DB_PASSWORD:?set OPENPANEL_DB_PASSWORD to a generated password}"

psql "$POSTGRES_ADMIN_URL" \
  -v keycloak_vif_app_password="$KEYCLOAK_VIF_DB_PASSWORD" \
  -v keycloak_makepad_app_password="$KEYCLOAK_MAKEPAD_DB_PASSWORD" \
  -v keycloak_vestiaire_app_password="$KEYCLOAK_VESTIAIRE_DB_PASSWORD" \
  -v keycloak_runtrace_app_password="$KEYCLOAK_RUNTRACE_DB_PASSWORD" \
  -f bootstrap/keycloak-new-instances.sql

psql "$POSTGRES_ADMIN_URL" \
  -v runtrace_app_password="$RUNTRACE_DB_PASSWORD" \
  -f bootstrap/runtrace-app.sql

# Use this targeted bootstrap when the other Keycloak databases already exist.
psql "$POSTGRES_ADMIN_URL" \
  -v keycloak_runtrace_app_password="$KEYCLOAK_RUNTRACE_DB_PASSWORD" \
  -f bootstrap/keycloak-runtrace-app.sql

psql "$POSTGRES_ADMIN_URL" \
  -v openpanel_app_password="$OPENPANEL_DB_PASSWORD" \
  -f bootstrap/openpanel-app.sql
```

The current production Keycloak environments connect with the DB VM host:

```text
postgres://keycloak_vif_app:<secret>@<db-vm-host>:5432/keycloak_vif?sslmode=disable
postgres://keycloak_makepad_app:<secret>@<db-vm-host>:5432/keycloak_makepad?sslmode=disable
postgres://keycloak_vestiaire_app:<secret>@<db-vm-host>:5432/keycloak_vestiaire?sslmode=disable
postgres://keycloak_runtrace_app:<secret>@<db-vm-host>:5432/keycloak_runtrace?sslmode=verify-full&sslrootcert=/etc/makepad/tls/postgres/ca.crt
postgres://runtrace_app:<secret>@<db-vm-host>:5432/runtrace?sslmode=verify-full&sslrootcert=/etc/runtrace/postgres/ca.crt
postgres://openpanel_app:<secret>@<db-vm-host>:5432/openpanel?schema=public&sslmode=disable
```

Stacks deployed through this repository's shared overlay network should use the `makepad-postgres` alias instead:

```text
postgres://keycloak_vif_app:<secret>@makepad-postgres:5432/keycloak_vif?sslmode=disable
postgres://keycloak_makepad_app:<secret>@makepad-postgres:5432/keycloak_makepad?sslmode=disable
postgres://keycloak_vestiaire_app:<secret>@makepad-postgres:5432/keycloak_vestiaire?sslmode=disable
postgres://keycloak_runtrace_app:<secret>@makepad-postgres:5432/keycloak_runtrace?sslmode=verify-full&sslrootcert=/etc/makepad/tls/postgres/ca.crt
postgres://runtrace_app:<secret>@makepad-postgres:5432/runtrace?sslmode=verify-full&sslrootcert=/etc/runtrace/postgres/ca.crt
postgres://openpanel_app:<secret>@makepad-postgres:5432/openpanel?schema=public&sslmode=disable
```

Le Petit Coin uses the app-specific overlay alias:

```text
postgres://le_petit_coin_canary_app:<secret>@makepad-postgres-le-petit-coin:5432/le_petit_coin_canary?sslmode=disable
postgres://le_petit_coin_app:<secret>@makepad-postgres-le-petit-coin:5432/le_petit_coin?sslmode=disable
```

The production VIF app uses its app-specific overlay alias and deploy-time provisioned database:

```text
postgres://vif:<secret>@makepad-postgres-vif:5432/vif?sslmode=disable
```

If production overrides `DEPLOY_VIF_DB_NAME` or `DEPLOY_VIF_DB_USER`, use those values in the connection URI.
## Fashion catalog databases

The application bootstraps are scoped to Scraping, the Iceberg catalog and the Vestiaire developer platform. They do not redeploy or change the shared PostgreSQL runtime. Use certificate-verified TLS and protected application credentials. Existing credentials and ownership must be preserved; drift requires separate review.

## Jotwink Backup And Restore

Jotwink has an independent backup service and health timestamp so a failed
Jotwink dump cannot be hidden by a successful Runtrace dump. It creates
custom-format dumps of `jotwink` and `keycloak_jotwink` every six hours,
validates each archive, encrypts it in ephemeral tmpfs with OpenSSL CMS and
AES-256-GCM before it reaches persistent storage, writes SHA-256 checksums, and
retains 35 days by default. Provision its root and a public recipient
certificate before starting `compose.host.yml`:

```bash
sudo install -d -o 999 -g 999 -m 0700 /var/lib/makepad/postgres-backups/jotwink
sudo install -d -o root -g root -m 0755 /etc/makepad/postgres-backup
sudo install -o root -g root -m 0444 jotwink-recipient.pem /etc/makepad/postgres-backup/jotwink-recipient.pem
```

Use a dedicated mode-0400 backup credential file owned by uid 999 and set
`MAKEPAD_POSTGRES_JOTWINK_BACKUP_PASSWORD_FILE_HOST_PATH` to that file. Keep the
matching private key offline; it is used only during a controlled restore drill.

Replicate every completed timestamp directory and `last-success.json` to an
off-host, separately administered encrypted store. Alert before the health
timestamp exceeds two intervals. At least quarterly, and before launch or a
database upgrade, restore the newest artifacts into empty non-production
databases:

```bash
export PGSERVICEFILE=/etc/makepad/postgres-restore-services.conf
export JOTWINK_RESTORE_SERVICE=jotwink_restore_test
export KEYCLOAK_JOTWINK_RESTORE_SERVICE=keycloak_jotwink_restore_test
export JOTWINK_RESTORE_CONFIRM=replace-nonproduction-restore-targets
export JOTWINK_BACKUP_DECRYPTION_CERT=/secure/jotwink-recipient.pem
export JOTWINK_BACKUP_DECRYPTION_KEY=/secure/jotwink-recipient.key
scripts/verify-jotwink-restore.sh /var/lib/makepad/postgres-backups/jotwink/<timestamp>
```

Record the artifact checksum, elapsed time, recovery-point age, and operator.
The verifier checks both the app migration table and Keycloak realm table.


Jotwink host backup is opt-in through the `jotwink` Compose profile. Provision and validate its recipient, credentials, TLS and restore evidence before enabling that profile. The shared deployment workflow preserves its existing release transaction.

## BetaCrew Backup And Restore

BetaCrew has an independent six-hour backup service for `betacrew` and
`keycloak_betacrew`. Dumps are validated, encrypted with OpenSSL CMS
AES-256-GCM before persistent storage, checksummed, and retained for 35 days.
Provision `/var/lib/makepad/postgres-backups/betacrew` for uid 999 and install
the public recipient certificate at
`/etc/makepad/postgres-backup/betacrew-recipient.pem`; keep its private key
offline. Replicate completed backup directories to independently administered
storage.

Run a restore drill against empty non-production databases with:

```bash
export PGSERVICEFILE=/etc/makepad/postgres-restore-services.conf
export BETACREW_RESTORE_SERVICE=betacrew_restore_test
export KEYCLOAK_BETACREW_RESTORE_SERVICE=keycloak_betacrew_restore_test
export BETACREW_RESTORE_CONFIRM=replace-nonproduction-restore-targets
export BETACREW_BACKUP_DECRYPTION_CERT=/secure/betacrew-recipient.pem
export BETACREW_BACKUP_DECRYPTION_KEY=/secure/betacrew-recipient.key
scripts/verify-betacrew-restore.sh /var/lib/makepad/postgres-backups/betacrew/<timestamp>
```


BetaCrew backup uses uid 999 and a dedicated mode-0400 credential file owned by that uid. The shared host Compose service requires the `betacrew` profile; the separate `compose.betacrew.host.yml` remains available for a scoped backup-only deployment.

## Visitaki photo restore verification

See [scoped photo-memory restore evidence](docs/visitaki-photo-restore.md) before
using a backup receipt to authorize Visitaki photo uploads.
