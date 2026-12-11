# 0008 — App dashboards use shared live CloudWatch data source

- **Status:** accepted
- **Date:** 2026-12-10
- **Canonical (platform):** [`7oas7er/platform` ADR 0004](https://github.com/7oas7er/platform/blob/staging/docs/adr/0004-shared-cloudwatch-datasource.md)

## Context

App Grafana roots scraped CloudWatch into Grafana Cloud Prometheus via Cloud Provider jobs (`enable_cloudwatch_scrape`). That path calls `GetMetricData` on a fixed interval even when nobody opens a dashboard, and Grafana Cloud Free only retains scraped metrics for **14 days** — so year-window tiles stayed empty.

Platform now owns a shared CloudWatch data source (`uid` `cloudwatch-platform`, name `AWS CloudWatch`) with Grafana Assume Role. Apps must not create a second account-wide CloudWatch DS.

## Decision

1. Block Drop (and template clones) query CloudWatch **on demand** through `cloudwatch-platform` for CloudFront **traffic/errors year windows** and any future Lambda/other AWS metric panels. Latency panels are Infinity-only (CF Adaptive edge TTFB + origin duration); empty CloudWatch `OriginLatency` is not used.
2. Keep `enable_cloudwatch_scrape` in code (default unchanged) to gate **scrape jobs only**. The Cloud Provider AWS account link stays managed so platform `platform-aws-billing` can reuse it. After dashboards are applied, set `enable_cloudwatch_scrape = false` in **gitignored** `terraform.tfvars` and apply the grafana root to pause the per-app scrape.
3. CloudFront panels use dimensions `DistributionId` + `Region=Global`, API region `us-east-1`, account `877710816497`. `${cf_distribution_id}` is injected from AWS env remote state (or `cloudfront_distribution_ids` override).

## Consequences

- Year history works within AWS CloudWatch retention (~15 months) without Grafana Pro metrics retention.
- Idle GetMetricData cost drops once scrape is paused; cost scales with dashboard opens.
- Synthetics, Infinity (Cloudflare), and GitHub panels stay on their existing data sources.
- Agents must not recreate `cloudwatch-platform` in the app root or revert traffic/errors year panels to Prometheus `aws_*` scrape series without superseding this ADR.
