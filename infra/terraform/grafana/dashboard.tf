resource "grafana_folder" "block_drop" {
  provider = grafana.stack

  title = "Block Drop"
}

locals {
  block_drop_dashboard_files = {
    prod = "${path.module}/dashboards/block-drop-prod.json"
    stg  = "${path.module}/dashboards/block-drop-stg.json"
  }

  block_drop_dashboards = {
    for env, path in local.block_drop_dashboard_files :
    env => merge(jsondecode(file(path)), { id = null })
  }

  # Prefer explicit tfvars override; else AWS env remote-state distribution_id.
  cloudfront_distribution_ids = {
    for env in ["prod", "stg"] :
    env => (
      contains(keys(var.cloudfront_distribution_ids), env)
      ? var.cloudfront_distribution_ids[env]
      : try(data.terraform_remote_state.aws_env[env].outputs.distribution_id, null)
    )
  }

  # Inject CF zoneTag, CloudFront DistributionId, GitHub owner/repo into textboxes.
  block_drop_dashboards_with_zone = {
    for env, dash in local.block_drop_dashboards :
    env => merge(
      dash,
      {
        templating = {
          list = [
            for v in dash.templating.list : (
              v.name == "cf_zone" && var.cloudflare_zone_tag != null ? merge(v, {
                query   = var.cloudflare_zone_tag
                current = { text = var.cloudflare_zone_tag, value = var.cloudflare_zone_tag }
                }) : v.name == "cf_distribution_id" && local.cloudfront_distribution_ids[env] != null ? merge(v, {
                query = local.cloudfront_distribution_ids[env]
                current = {
                  text  = local.cloudfront_distribution_ids[env]
                  value = local.cloudfront_distribution_ids[env]
                }
                }) : v.name == "gh_owner" ? merge(v, {
                query   = var.github_owner
                current = { text = var.github_owner, value = var.github_owner }
                }) : v.name == "gh_repo" ? merge(v, {
                query   = var.github_repository
                current = { text = var.github_repository, value = var.github_repository }
              }) : v
            )
          ]
        }
      },
    )
  }
}

resource "grafana_dashboard" "block_drop_env" {
  for_each = local.block_drop_dashboards_with_zone

  provider = grafana.stack

  folder      = grafana_folder.block_drop.uid
  config_json = jsonencode(each.value)
  overwrite   = true
}
