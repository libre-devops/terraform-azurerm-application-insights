<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform Azure Application Insights

Workspace-based Application Insights with an RBAC-first ingestion posture, publisher and reader
grants handled for you, and the conditional sub-resources (analytics items, smart detection rules,
standard availability tests, and the deprecated API keys) in the same map.

[![CI](https://github.com/libre-devops/terraform-azurerm-application-insights/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azurerm-application-insights/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azurerm-application-insights?sort=semver&label=release)](https://github.com/libre-devops/terraform-azurerm-application-insights/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azurerm-application-insights)](./LICENSE)

---

## Overview

Components keyed by name, always **workspace-based** (classic Application Insights is retired; pass a
module-level Log Analytics `workspace_id` or per-component overrides, pairing naturally with the
`log-analytics-workspace` module).

**RBAC vs instrumentation key, handled**: `local_authentication_enabled` defaults to **false**, so a
leaked connection string or instrumentation key cannot ingest telemetry on its own; senders
authenticate with Entra ID and need the Monitoring Metrics Publisher role on the component. Name
their principal ids in `monitoring_publisher_map` and the module creates those grants (the role GUID
is verified against the platform). Opting back into instrumentation-key ingestion is one attribute,
and a plan-time check makes the opt-in visible rather than silent.

**Stable grant keys**: `monitoring_publisher_map` and `readers` are maps from a key you choose to a
principal id, so each grant's address is `component|key` and removing or reordering entries never
touches the others. The keys are plan-time strings, so identities created in the same plan just
work. The older `monitoring_publishers` list still works with the same `component|p0`,
`component|p1` keys as 5.0, but those keys follow list position: removing the first principal
recreates every grant after it. See [Upgrading from 5.0](#upgrading-from-50) to move a list grant
to the map without recreating it.

**Query access with Entra ID; API keys are deprecated**: querying Application Insights with API
keys retires on **31 March 2027** (Microsoft extended it from 2026, and new keys may already be
refused). The replacement is an Entra ID token: list the principals in `readers` and the module
grants them **Reader** on the component, the role Microsoft's
[Entra query guide](https://learn.microsoft.com/azure/azure-monitor/app/app-insights-azure-ad-api)
names. They request a token for `https://api.applicationinsights.io` and call
`https://api.applicationinsights.io/v1/apps/<app id>/query` (app ids are in the `app_ids`
output). `api_keys` still works until the retirement date, but a plan-time check warns on every
component that sets it, and a component with `local_authentication_enabled = false` (the default)
already refuses data access by API key.

**Conditional sub-resources** per component, each an optional map:

- `analytics_items` - saved queries, functions (with aliases), and folders.
- `smart_detection_rules` - tune or disable the built-in rules, keyed by their exact rule names
  (validated against the documented list). Microsoft's alert-based smart detection (preview) does
  not carry over Slow page load time, Slow server response time, Long dependency duration,
  Potential security issue detected or Abnormal rise in daily data volume, so tuning for those has
  no effect on a migrated component.
- `standard_web_tests` - standard availability tests: request url, verb, headers and body, redirect
  and dependent request handling, expected status, content match, SSL validity and certificate
  lifetime checks. **Billed per run at every location**, so none are created unless listed; with
  the defaults (three European locations every 300 seconds) one test runs 864 times a day. Check
  [Azure Monitor pricing](https://azure.microsoft.com/pricing/details/monitor/) first. Microsoft
  recommends five locations for X of Y location alerts, at extra cost. Classic URL ping tests
  retire on 30 September 2028, so the module does not offer them.
- `api_keys` - **deprecated** (see above). Read/write scoped keys for the classic REST surfaces;
  the generated secret (only available at creation) is exported in the sensitive `api_keys` output.

**Easy embedding**: `connection_strings` (what modern SDKs and `APPLICATIONINSIGHTS_CONNECTION_STRING`
app settings consume), `instrumentation_keys`, `app_ids`, `ids`, zipmap, and the full component
objects are all exported (sensitive where they carry secrets), so wiring App Insights into web apps,
function apps, or anything else is one lookup.

## Usage

```hcl
module "application_insights" {
  source  = "libre-devops/application-insights/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids["rg-ldo-uks-prd-001"]
  location          = "uksouth"
  tags              = module.tags.tags

  workspace_id = module.log_analytics.workspace_ids["log-ldo-uks-prd-001"]

  application_insights = {
    "appi-ldo-uks-prd-001" = {
      # The cheapest guard against an ingestion bill: ingestion stops for the day at the cap.
      daily_data_cap_in_gb = 1

      # RBAC ingestion (the secure default): grant the app's identity the publisher role.
      monitoring_publisher_map = {
        api = module.identity.principal_ids["id-ldo-uks-prd-001"]
      }

      # Entra ID query access, the replacement for API keys.
      readers = {
        api = module.identity.principal_ids["id-ldo-uks-prd-001"]
      }

      smart_detection_rules = {
        "Slow server response time" = { additional_email_recipients = ["platform@example.com"] }
      }

      # Billed per run at every location; uncomment only with the cost in mind.
      # standard_web_tests = {
      #   health = {
      #     url                         = "https://${module.web_app.default_hostnames["app-ldo-uks-prd-001"]}/health"
      #     ssl_cert_remaining_lifetime = 14
      #   }
      # }
    }
  }
}

# Embedding into an app:
#   APPLICATIONINSIGHTS_CONNECTION_STRING = module.application_insights.connection_strings["appi-ldo-uks-prd-001"]
```

## What Azure creates alongside each component

Azure creates two resources with every new component, neither of them in Terraform state:

- a **"Failure Anomalies - <component name>"** smart detector alert rule (`FailureAnomaliesDetector`,
  severity `Sev3`, every minute), and
- an **"Application Insights Smart Detection"** action group in the same resource group, which the
  rule notifies (by default it emails the subscription's Monitoring Contributor and Monitoring
  Reader users).

Microsoft does not delete the rule when the component is deleted, and nothing deletes the action
group, so a resource group destroy trips the azurerm provider's "resource group still contains
resources" safety check. That is why both examples set
`features { resource_group { prevent_deletion_if_contains_resources = false } }`.

The provider switch `features { application_insights { disable_generated_rule = true } }` changes
part of this. On create, the provider waits for Azure's rule to appear (at least 30 seconds per
component) and sets it to disabled; on destroy, it deletes the rule after the component. The action
group is not touched, so the resource group setting above is still needed. With the switch on, the
component has no failure anomaly alerting at all.

Only one `FailureAnomaliesDetector` rule may exist per component: a second one fails with
`409 ScopeInUse` (proven live in the monitor-alerts module's tests), and a rule with Azure's own
name fails the provider's "already exists" import check. So this module does not create a failure
anomalies rule. To send the alerts to your own action group, leave `disable_generated_rule` unset
and adopt Azure's rule in the root configuration once the component exists:

```hcl
import {
  to = azurerm_monitor_smart_detector_alert_rule.failure_anomalies
  id = "${module.rg.ids["rg-ldo-uks-prd-001"]}/providers/Microsoft.AlertsManagement/smartDetectorAlertRules/Failure Anomalies - appi-ldo-uks-prd-001"
}

resource "azurerm_monitor_smart_detector_alert_rule" "failure_anomalies" {
  name                = "Failure Anomalies - appi-ldo-uks-prd-001"
  resource_group_name = module.application_insights.resource_group_name
  detector_type       = "FailureAnomaliesDetector"
  scope_resource_ids  = [module.application_insights.ids["appi-ldo-uks-prd-001"]]
  severity            = "Sev3"
  frequency           = "PT1M"
  description         = "Failure Anomalies notifies you of an unusual rise in the rate of failed HTTP requests or dependency calls."

  action_group {
    ids = [module.action_group.ids["ag-ldo-uks-prd-001"]]
  }
}
```

The other smart detectors (response latency, dependency latency, exception volume, trace severity,
memory leak) are not created by Azure, so the `monitor-alerts` module can add them with any action
group.

## Upgrading from 5.0

5.1 adds inputs only: a 5.0 call plans with no changes (pinned by `tests/upgrade.tftest.hcl`). The
one new thing in the plan output is the `api_keys_are_deprecated` warning for components that still
set `api_keys`.

5.1.1 corrects the role definition id of the publisher and reader grants. 5.0.0 and 5.1.0 wrote it
without the subscription. Azure stores it with the subscription, and the argument forces
replacement, so every plan after the first apply replaced each grant. 5.1.1 writes the id as Azure
stores it. Grants made by an earlier version match it and are kept, so the first plan on 5.1.1
shows no change to them.

To move a principal from `monitoring_publishers` to `monitoring_publisher_map` without recreating its
grant, change the input and add a `moved` block next to the module call. For a component
`appi-ldo-uks-prd-001` whose first list entry becomes the map key `api`:

```hcl
moved {
  from = module.application_insights.azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-prd-001|p0"]
  to   = module.application_insights.azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-prd-001|api"]
}
```

Move every list entry at once (one `moved` block each) and the plan shows only moves. Keys of the
form `p<digits>` are reserved for the list, and the same principal cannot sit in both forms.

## Examples

- [`examples/minimal`](./examples/minimal) - one component with the secure defaults, embedded into a
  Log Analytics workspace.
- [`examples/complete`](./examples/complete) - the full surface: every tuning knob including a 1 GB
  daily cap, the publisher and reader grants wired to a workload identity created in the same plan,
  analytics items (query and function), smart detection rule tuning, and a second component
  deliberately opted into legacy instrumentation-key ingestion so the posture check is visible. It
  creates no API keys (deprecated) and no standard availability tests (billed per run).

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `local_authentication_off` | `azurerm_application_insights` | Set `local_authentication_enabled` to false, so that a leaked connection string is not enough to send telemetry. Ignore this for a sender that cannot use Microsoft Entra ID, such as the JavaScript SDK in a browser. |
| `ip_masking_on` | `azurerm_application_insights` | Leave `ip_masking_enabled` out or set it to true, so that the IP addresses of your users are not stored. Ignore this if you need the addresses and may keep them. |
| `certificate_checked` | `azurerm_application_insights_standard_web_test` | Set `ssl_check_enabled` to true in `validation_rules`, so that the test fails when the site's certificate is not valid. Ignore this for a site that has a self-signed certificate on purpose. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-azure` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just plan`, `just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform
policies and their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy recipes mirror
the action, including the storage firewall dance; `just e2e` applies an example then always
destroys it, defaulting to `minimal`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in a table
here so the reason is auditable.

There are currently **no exceptions**: the module and its examples scan clean. The module's default
posture (RBAC-only ingestion) exists to REMOVE the standing-credential risk, so there is nothing to
waive.

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here recording the reason. Both the file and
the table are reviewed in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
