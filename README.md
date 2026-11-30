# Database Migration CI/CD

A local-first database delivery example using PostgreSQL and Flyway. Versioned SQL migrations are applied automatically to an ephemeral database and validated in GitHub Actions.

## Run locally

```bash
bash scripts/verify.sh
```

The script starts a uniquely named disposable PostgreSQL 16 stack, runs Flyway twice, verifies all three migration history records and the synthetic seed row, tests the status constraint, then removes only its test containers and volumes. No database port is bound on the host. Flyway OSS 13.13.0 Alpine is pinned with explicit migration locations.

## Delivery rules

- Never edit an applied migration; create a new version.
- Test migrations against a production-like backup before release.
- Keep backwards compatibility during application rollout.
- Require a rollback plan for destructive changes.

Verified 26 November 2026: native Apple Silicon Docker, Flyway 13.13.0, PostgreSQL 16.16. All three migrations applied, replay reported the schema up to date, the single synthetic seed remained intact, and an invalid status was rejected. No deprecation or platform mismatch warning was observed in the updated run. No live databases were contacted.

## MySQL and Valkey cache-aside exercise

```bash
bash mysql-valkey/verify.sh
```

The isolated Compose project starts MySQL 8.4.13 and Valkey 9.2.1 with random local credentials and no published host ports. It applies two independent SQL migrations, verifies the original synthetic order survives the additive status column, caches the status, updates the database, invalidates the cache, then confirms a two-second TTL expires while the authoritative database stays updated. Unauthenticated cache access and invalid database status are rejected. This is independent of the original PostgreSQL/Flyway pipeline.

Verified 29 November 2026: all MySQL and Valkey assertions passed on local Docker; the temporary project was removed. Managed RDS/ElastiCache, TLS, replication and live migrations are not tested.
## MongoDB document and persistence lab

```bash
bash mongo/verify.sh
```

The lab runs MongoDB 8.0.38 in a private Compose project with no published ports, a disposable named volume and generated administrator/application passwords. It creates a scoped `checkout` application user, strict JSON-schema validation and a unique order index. The verifier rejects unauthenticated and cross-database reads, duplicate IDs, negative amounts and invalid status; it transitions one synthetic order to approved and checks it after a real database restart.

Verified 30 November 2026: all authentication, validation, uniqueness, update and persistence checks passed. This is a local MongoDB substitute only, not an Atlas deployment, replica set, production TLS/backup or real transaction-data claim. See [MongoDB 8.0 releases](https://www.mongodb.com/docs/v8.0/release-notes/8.0/).

## Optional Atlas infrastructure model (mock only)

```bash
terraform -chdir=atlas init -backend=false -input=false
terraform -chdir=atlas fmt -check -recursive
terraform -chdir=atlas validate
terraform -chdir=atlas test
```

The separate root uses pinned MongoDB Atlas provider 2.22.0 and AWS provider 5.100.0; `enable_atlas` defaults to false. It models an environment-specific project, three-member M10 replica set with backup/point-in-time recovery and termination protection, an Atlas-side AWS PrivateLink endpoint service, and an IAM role-authenticated database user scoped to the checkout database and cluster. It also models the AWS interface endpoint in two private subnet inputs and links its ID back to the Atlas endpoint association. A dedicated endpoint security group accepts TCP 1024–65535 only from an approved application security group; Atlas can change these ports. No public IP access-list resource or password is included. An approved network, organization and workload role are required when enabled. The existing application security group must permit outbound traffic to the endpoint and clients must use Atlas's private-endpoint-aware DNS seedlist with TLS verification. Actual VPC topology, IAM, DNS/routing, region availability and connectivity require separately approved validation.

Verified 30 November 2026: all five mocked plan tests passed, including default-off behavior, exact AWS-to-Atlas association wiring, scoped network ingress, missing-network rejection and single-subnet rejection. Signed Mac/Linux provider checksums were recorded. No Atlas or AWS service API, actual VPC endpoint, paid database cluster or paid resource was used. M10 and PrivateLink would incur charges if deployed. See [Atlas endpoint association](https://registry.terraform.io/providers/mongodb/mongodbatlas/latest/docs/resources/privatelink_endpoint_service) and [Atlas private endpoint networking](https://www.mongodb.com/docs/atlas/security-private-endpoint/?cloud-provider=aws).

## PostgreSQL major-version upgrade rehearsal

```bash
bash upgrade/verify.sh
```

Two disposable database containers run PostgreSQL 16.16 and 18.7 with generated credentials and no host ports. Flyway applies the three existing migrations to the source; the newer `pg_dump` client makes a logical custom-format archive over the internal Compose network. The archive is restored into the clean target in a single transaction. The script compares a deterministic data fingerprint and migration checksums, validates and replays Flyway on the target, tests the restored index and status constraint, then checks the sequence by inserting an additional synthetic row into the target only.

Verified 30 November 2026: the source and freshly restored target initially contained the same two rows; all three migration checksums matched, Flyway validation passed and replay was a no-op. The index and constraint survived, the target accepted a new unique ID, and the original source remained unchanged. The drill demonstrates logical upgrade and pre-write fallback readiness; after writes diverge, rollback needs an explicit reconciliation plan. It is not an in-place `pg_upgrade`, live cutover, replication, measured downtime or managed RDS upgrade. Both disposable databases and the temporary archive are removed on exit.

## MySQL 8.0 to 8.4 upgrade rehearsal (RDS development analogue)

```bash
bash mysql-upgrade/verify.sh
```

Two digest-pinned Docker databases use generated credentials and no host ports. The source runs the same two synthetic SQL migrations; `mysqldump` produces a single-transaction logical archive which is imported into the clean target. Database accounts and system tables are deliberately not migrated by this fixture. The target application user is independently initialized by the container.

Verified 30 November 2026: MySQL 8.0.46 → 8.4.13. The target initially matched both source rows and their data fingerprint, retained its primary key and check constraint, rejected an invalid status and duplicate ID, and accepted a target-only third row. The source remained unchanged. Both test databases and the dump were removed. This is a local logical upgrade rehearsal, not an actual RDS in-place upgrade or zero-downtime claim.

### Managed RDS change plan (documentation only)

1. Inventory the exact source engine/parameter versions, region, instance class, replicas, extensions, dependencies and maintenance windows. Check AWS-supported target versions and MySQL Shell compatibility; RDS-specific prechecks must also pass.
2. Prepare a target-compatible parameter group, validate application drivers/authentication and TLS, and establish a backup/restore test, write-freeze criteria, correctness checks, and an approved downtime/rollback plan. Do not enable a major upgrade by default.
3. In QA first, use an approved RDS snapshot/restore or supported Blue/Green deployment; run the same schema, constraint, data and application smoke checks plus performance and replication-lag checks. Record the evidence and obtain review before production.
4. Production changes, snapshots, clones, replication and Blue/Green resources require separate cost approval. If the prechecks fail, stop. After writes move to a new target, rollback requires reconciling those writes; never assume an in-place downgrade is supported.

No RDS API calls or paid resources were used. The official [RDS major-version upgrade guidance](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_UpgradeDBInstance.MySQL.Major.html) describes the managed prechecks and compatibility constraints.

## Local database replication and continuity drills

```bash
bash ha-mysql/verify.sh
bash ha-mongo/verify.sh
bash ha-valkey/verify.sh
```

Each lab uses a unique internal Docker network, generated lab credentials, exclusively synthetic records and no published ports. Cleanup removes only the temporary project containers and volumes.

| Lab | Actual local checks | Production limitations |
| --- | --- | --- |
| MySQL 8.4.13 | Two servers with GTID auto-positioning; waited for the exact source GTID set, confirmed two rows, denied a write on the read-only replica, stopped the source and manually promoted the replica; all three records preserved. | Asynchronous replication, no automatic failover, managed RDS, fencing orchestration, TLS or RPO guarantee. Never restart an old writable source without reconciliation. |
| MongoDB 8.0.38 | Three keyfile-authenticated voting members; separate user administrator and database-scoped application user; majority-acknowledged writes before stopping the primary; remaining two elected a new primary and accepted a new majority write. | No Atlas service, production TLS, zone outage, backups or measured RTO. |
| Valkey 9.2.1 | Authenticated primary/replica; required a replica acknowledgment in the same client session, verified the key, rejected replica writes, stopped the primary and manually promoted the replica. | Asynchronous replication, no Sentinel or managed ElastiCache automatic failover, no TLS or RPO guarantee. |

Verified 30 November 2026: all three real local continuity drills passed. These are local practice equivalents for HA designs, not evidence of a provisioned AWS or Atlas service. See [MySQL GTID auto-positioning](https://dev.mysql.com/doc/refman/8.4/en/replication-gtids-auto-positioning.html) and [MongoDB replica sets with keyfile authentication](https://www.mongodb.com/docs/v8.0/tutorial/deploy-replica-set-with-keyfile-access-control/).
