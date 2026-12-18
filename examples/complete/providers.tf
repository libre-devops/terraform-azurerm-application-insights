provider "azurerm" {
  features {
    # Azure auto-creates a "Failure Anomalies - <name>" smart detector rule and an
    # "Application Insights Smart Detection" action group alongside every new component;
    # neither is in state, so the resource group delete fails the provider's
    # contains-resources safety check without this (proven live in the monitor-alerts E2E).
    # application_insights { disable_generated_rule = true } would delete the rule on destroy,
    # but the action group would still be left, so this setting is needed either way.
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }

  # azurerm 5 registers no resource providers by default, so name the ones this example needs.
  resource_providers_to_register = [
    "Microsoft.Authorization",
    "Microsoft.Insights",
    "Microsoft.ManagedIdentity",
    "Microsoft.OperationalInsights",
  ]

  storage_use_azuread = true
  use_oidc            = true
}
