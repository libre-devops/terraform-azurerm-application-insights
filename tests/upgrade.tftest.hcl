# Upgrade guard: a typical 5.0.0 call must plan to the same resource addresses, keys and arguments
# in 5.x, so moving the version pin never recreates a component or a role assignment. If one of
# these assertions needs changing, the change is breaking and needs a moved block or a major release.
#   terraform init -backend=false && terraform test

mock_provider "azurerm" {
  mock_resource "azurerm_application_insights" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Insights/components/appi-mock"
    }
  }
}

variables {
  resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001"
  location          = "uksouth"
  tags              = { Environment = "tst" }
  workspace_id      = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.OperationalInsights/workspaces/log-ldo-uks-tst-001"
}

# The 5.0.0 surface without API keys: publishers as a list, analytics items, smart detection
# tuning and a second component. No new resource appears and no new check fires.
run "five_zero_call_keeps_addresses" {
  command = apply

  variables {
    application_insights = {
      "appi-ldo-uks-tst-001" = {
        retention_in_days = 30
        tags              = { Component = "app" }

        monitoring_publishers = [
          "11111111-1111-1111-1111-111111111111",
          "22222222-2222-2222-2222-222222222222",
        ]

        analytics_items = {
          slow-requests = { content = "requests | where duration > 5000" }
        }

        smart_detection_rules = {
          "Slow server response time" = { send_emails_to_subscription_owners = false }
        }
      }
      "appi-ldo-uks-tst-002" = {}
    }
  }

  assert {
    condition     = keys(azurerm_application_insights.this) == ["appi-ldo-uks-tst-001", "appi-ldo-uks-tst-002"]
    error_message = "Components must stay keyed by name."
  }

  assert {
    condition     = keys(azurerm_role_assignment.monitoring_publisher) == ["appi-ldo-uks-tst-001|p0", "appi-ldo-uks-tst-001|p1"]
    error_message = "List publisher grants must keep their 5.0.0 \"component|pN\" keys."
  }

  assert {
    condition     = azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-tst-001|p0"].principal_id == "11111111-1111-1111-1111-111111111111" && azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-tst-001|p1"].principal_id == "22222222-2222-2222-2222-222222222222"
    error_message = "List publisher grants must keep their principals at the same index."
  }

  # role_definition_id, scope and description force a new role assignment, so they are pinned.
  # Since 5.1.1 the id is pinned in the form Azure stores, with the subscription of the scope in
  # front. 5.0.0 and 5.1.0 wrote it without the subscription, which Azure never stored, so the
  # corrected form matches the grant an earlier version made and keeps it.
  assert {
    condition     = azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-tst-001|p0"].role_definition_id == "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/3913510d-42f4-4e42-8a64-420c390055eb"
    error_message = "The publisher role definition id must be the one Azure stores: the built-in role under the subscription of the resource group."
  }

  assert {
    condition     = azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-tst-001|p0"].description == "Monitoring Metrics Publisher: Entra ID (RBAC) telemetry ingestion for this Application Insights component."
    error_message = "The publisher grant description must not change."
  }

  assert {
    condition     = azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-tst-001|p0"].scope == azurerm_application_insights.this["appi-ldo-uks-tst-001"].id && azurerm_role_assignment.monitoring_publisher["appi-ldo-uks-tst-001|p0"].skip_service_principal_aad_check == true
    error_message = "The publisher grant scope and AAD check setting must not change."
  }

  assert {
    condition     = keys(azurerm_application_insights_analytics_item.this) == ["appi-ldo-uks-tst-001|slow-requests"] && keys(azurerm_application_insights_smart_detection_rule.this) == ["appi-ldo-uks-tst-001|Slow server response time"]
    error_message = "Analytics items and smart detection rules must keep their \"component|name\" keys."
  }

  assert {
    condition     = azurerm_application_insights.this["appi-ldo-uks-tst-002"].local_authentication_enabled == false && azurerm_application_insights.this["appi-ldo-uks-tst-002"].internet_ingestion_enabled == true && azurerm_application_insights.this["appi-ldo-uks-tst-002"].internet_query_enabled == true && azurerm_application_insights.this["appi-ldo-uks-tst-002"].force_customer_storage_for_profiler == false && azurerm_application_insights.this["appi-ldo-uks-tst-002"].retention_in_days == 90 && azurerm_application_insights.this["appi-ldo-uks-tst-002"].application_type == "web"
    error_message = "Component defaults must not change."
  }

  assert {
    condition     = azurerm_application_insights.this["appi-ldo-uks-tst-001"].tags == tomap({ Environment = "tst", Component = "app" })
    error_message = "Component tags must merge as before."
  }

  assert {
    condition     = length(azurerm_role_assignment.reader) == 0 && length(azurerm_application_insights_standard_web_test.this) == 0 && length(azurerm_application_insights_api_key.this) == 0
    error_message = "A 5.0.0 call must not create any of the 5.1 resources."
  }

  assert {
    condition     = keys(output.monitoring_publisher_role_assignment_ids) == ["appi-ldo-uks-tst-001|p0", "appi-ldo-uks-tst-001|p1"] && keys(output.ids) == ["appi-ldo-uks-tst-001", "appi-ldo-uks-tst-002"]
    error_message = "Existing outputs must keep their keys."
  }

  assert {
    condition     = output.reader_role_assignment_ids == {} && output.standard_web_test_ids == {} && output.standard_web_tests == {}
    error_message = "New outputs must be empty for a 5.0.0 call."
  }
}

# API keys from a 5.0.0 call keep their address and permissions; only the deprecation warning is new.
run "five_zero_api_keys_keep_addresses" {
  command = apply

  variables {
    application_insights = {
      "appi-ldo-uks-tst-001" = {
        api_keys = {
          reader = { read_permissions = ["api", "search", "aggregate"] }
          writer = { write_permissions = ["annotations"] }
        }
      }
    }
  }

  expect_failures = [check.api_keys_are_deprecated]

  assert {
    condition     = keys(azurerm_application_insights_api_key.this) == ["appi-ldo-uks-tst-001|reader", "appi-ldo-uks-tst-001|writer"]
    error_message = "API keys must keep their \"component|name\" keys."
  }

  assert {
    condition     = azurerm_application_insights_api_key.this["appi-ldo-uks-tst-001|reader"].name == "reader" && azurerm_application_insights_api_key.this["appi-ldo-uks-tst-001|reader"].read_permissions == toset(["api", "search", "aggregate"])
    error_message = "API key names and permissions must not change."
  }
}
