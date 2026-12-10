# Block Drop — Grafana Cloud observability

Observability for Block Drop lives in **Grafana Cloud Free** (synthetics, live CloudWatch panels, Cloudflare edge analytics via GraphQL, GitHub Actions). Cloudflare stays DNS/edge only — metrics are **pulled into** Grafana; do not add a second monitoring SaaS in Cloudflare.

**CloudWatch panels** query the shared live data source **`cloudwatch-platform`** (name `AWS CloudWatch`, owned by [`7oas7er/platform`](https://github.com/7oas7er/platform) `shared-obs` — [ADR 0008](../../../docs/adr/0008-shared-live-cloudwatch-datasource.md)). Do not recreate that DS here.

Per-app Cloud Provider scrape remains in code (`enable_cloudwatch_scrape`, default `true`). After publishing the migrated dashboards, set `enable_cloudwatch_scrape = false` in **gitignored** `terraform.tfvars` and apply to pause idle scrape `GetMetricData` cost. The Cloud Provider **AWS account link** stays managed either way (platform `platform-aws-billing` reuses it). Org RCP must still exempt Grafana Labs account `008923505280` from the outside-org `sts:*` deny for AssumeRole (scrape role and platform live DS).

## What this root manages

| Resource | Purpose |
|----------|---------|
| `shared-block-drop-grafana-cloudwatch-role` | IAM role Grafana Cloud Provider / live DS AssumeRole target |
| `grafana_cloud_provider_aws_account` | Links the AWS account to the Grafana stack (always managed; reused by platform billing) |
| `grafana_cloud_provider_aws_cloudwatch_scrape_job` | Two jobs: Lambda (`eu-north-1`) + CloudFront (`us-east-1`), 900s (pause via tfvars) |
| Synthetic HTTP checks | Prod/stg site + `/api/scores` (prod: ≤2 EU probes @ 15m; stg: 1 probe @ 30m) |
| GitHub data source | Actions workflow runs / usage for deploy + terraform-plan (optional until token set) |
| Folder + dashboards `Block Drop — Production` / `Block Drop — Staging` | Fixed-window traffic/errors/latency + synthetics + Cloudflare edge + GitHub CI |

State key: `grafana/terraform.tfstate` in `shared-block-drop-terraform-state-bucket`.

## One-time Grafana setup

1. Create a [Grafana Cloud Free](https://grafana.com/products/cloud/) account and stack.
2. Create a Cloud access policy token with `stacks:read`, `stack-service-accounts:write` (for dashboards), `stack-plugins:read|write|delete` (to install the GitHub plugin), and `integration-management:read|write` for Cloud Provider (or a separate token). Infinity is pre-provisioned on Grafana Cloud — do not try to install it via Terraform (API returns 409).
3. In the stack: **Synthetics → Config** — create an SM access token (`sm_access_token`).
4. Copy `terraform.tfvars.example` → `terraform.tfvars` and fill values (never commit `terraform.tfvars`).
   - IAM trust External ID defaults to the stack `prometheus_user_id`. If account create fails with `aws_authentication_error` and CloudTrail shows no `AssumeRole`, copy the External ID from **Cloud Provider → AWS → Add account** into `grafana_aws_external_id`.
   - Cloud Provider API URL comes from the stack `cloud_provider_url` automatically (do not invent it from `region_slug`; they can differ).
   - Terraform creates a stack service account `block-drop-terraform` to publish the Block Drop Production and Staging dashboards.

### Cloudflare edge analytics

Infinity DS `infinity-cloudflare` and the analytics token are owned by
[`7oas7er/platform`](https://github.com/7oas7er/platform) `shared-obs`. This root only
sets `cloudflare_zone_tag` so the dashboard zone variable matches `7oas7er.com`
(Pro Website — Adaptive edge TTFB + origin duration avg/P50/P95 are entitled;
query span still ≈30d).

Probe script (optional) still lives under `scripts/` here, or use platform
`shared-obs/scripts/probe-cloudflare-graphql.sh`.

### GitHub Actions CI

1. Create a fine-grained PAT for repo `7oas7er/block-drop` with **Actions: Read**,
   **Metadata: Read**, and **Contents: Read** if the plugin requires it.
2. Set `github_access_token` in `terraform.tfvars` (or export `TF_VAR_github_access_token`).
3. For CI Plan Grafana, also set Environment **`terraform`** secret `GRAFANA_GITHUB_TOKEN`
   to the same PAT (see [`../docs/terraform-plan-ci.md`](../docs/terraform-plan-ci.md)).
   Without it, every CI plan proposes destroying DS `github-block-drop` once the DS exists
   in state (or never creates it). Actions forbids secret names starting with `GITHUB_`.
4. The `grafana-github-datasource` **plugin** is installed by platform `shared-obs`.
   This root only creates DS `github-block-drop`.
5. Both env dashboards include GitHub panels for `deploy-block-drop.yml` and `terraform-plan.yml`.
   Panel targets must put the file name in `options.workflow` (not a top-level `workflow`
   field) — otherwise the plugin queries an empty name and returns `workflow not found`.

Without the GitHub token, synthetics + CloudWatch still apply; the GitHub DS is skipped.
Dashboards still reference `${github}` → `github-block-drop`, so the GitHub filter shows
**Datasource not found** until you apply with the token.

## Dashboards

Platform template (structure / windows / Free limits / new-app checklist):
[`docs/grafana-dashboard-template.md`](../../../docs/grafana-dashboard-template.md).

| Dashboard | Host / CloudFront `Name` tag |
|-----------|------------------------------|
| Block Drop — Production | `blockdrop.7oas7er.com` / `prod-block-drop-site-distribution` |
| Block Drop — Staging | `blockdrop-stg.7oas7er.com` / `stg-block-drop-site-distribution` |

Top rows use **fixed relative ranges** (hour / day / week / month; year for traffic/errors only):

- **Traffic (req/s) / Errors (% of requests)** — locked viz in [`docs/grafana-dashboard-template.md`](../../../docs/grafana-dashboard-template.md) (#143 / #158): req/s not raw counts; prior-period timeshift parked; Errors = one CF Adaptive `ratio { status4xx status5xx }` query, unit `percentunit`, no `joinByField`+`calculateField`. CF Adaptive for ≤29d (`${__timeFrom}`/`${__timeTo}`); year → live CloudWatch DS `cloudwatch-platform` (`Requests` / `PERIOD` for req/s; `4xxErrorRate` / `5xxErrorRate`). Probe: `scripts/probe-cloudflare-graphql.sh`
- **Latency** — Infinity-only Cloudflare Adaptive `avg` + P50/P95 for `edgeTimeToFirstByteMs` and `originResponseDurationMs` (hour/day/week/month). No year tile (Adaptive ≤~30d; empty CloudWatch `OriginLatency` removed)
- Month window is `now-29d` with hourly buckets (`datetimeDay_ASC` is not a valid Adaptive orderBy; `now-30d` can exceed Adaptive `maxDuration`)
- CloudFront live queries (traffic/errors year): region `us-east-1`, dimensions `DistributionId=${cf_distribution_id}` + `Region=Global`. Terraform injects DistributionId from AWS env remote state (or `cloudfront_distribution_ids`).

Below that: synthetics (env-scoped site + `/api/scores`); Cloudflare volume / cache & bots / paths & firewall; GitHub CI. No dedicated CloudWatch dashboard section.

Infinity GraphQL panels must put the query in `url_options.body_graphql_query` (or `url_options.data`). A top-level `data` field is ignored by the backend parser, so Cloudflare gets an empty query, returns `null`, and Infinity surfaces a misleading “JSONata / paths” frame error.

Regenerate JSON after layout edits:

```bash
python3 infra/terraform/grafana/scripts/generate-env-dashboards.py
```

## Apply

```bash
cd infra/terraform/grafana
cp terraform.tfvars.example terraform.tfvars   # first time
terraform init
terraform plan
terraform apply
```

AWS profile: `7oas7er`. Tokens may also be supplied via `GRAFANA_*` env vars where the provider supports them.

## Notes

- After dashboards use `cloudwatch-platform`, set `enable_cloudwatch_scrape = false` in `terraform.tfvars` to remove per-app scrape jobs without deleting the Cloud Provider AWS account link or IAM role.
- Set `enable_cloudflare_edge = false` to skip Cloudflare zoneTag dashboard wiring; `enable_github_ci = false` skips DS `github-block-drop`.
- Optional scrape (while still enabled): Lambda job `eu-north-1` only; CloudFront job `us-east-1` only; interval **900s**.
- Live CloudWatch panels do not need `Name` tags (they use `DistributionId`); tagging remains useful for AWS console / scrape discovery if scrape stays on.
- Metrics-only for now — no CloudWatch Logs shipping into Grafana (platform live DS is metrics-only too).
