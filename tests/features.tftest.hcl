# Plan-time tests for the 5.1 inputs: readers, the publisher map, the API key deprecation check and
# standard availability tests. The azurerm provider is mocked, so nothing reaches Azure:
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

# readers grants Reader (the role Microsoft's Entra query guide names) on the component, keyed by
# the caller's map keys.
run "readers_grant_reader_role" {
  command = apply

  variables {
    application_insights = {
      "appi-query" = {
        readers = {
          analyst   = "11111111-1111-1111-1111-111111111111"
          dashboard = "22222222-2222-2222-2222-222222222222"
        }
      }
    }
  }

  assert {
    condition     = keys(azurerm_role_assignment.reader) == ["appi-query|analyst", "appi-query|dashboard"]
    error_message = "Reader grants should be keyed \"component|key\" from the readers map."
  }

  assert {
    condition     = alltrue([for r in values(azurerm_role_assignment.reader) : endswith(r.role_definition_id, "/acdd72a7-3385-48ef-bd42-f606fba81ae7")])
    error_message = "Reader grants should use the built-in Reader role."
  }

  assert {
    condition     = alltrue([for r in values(azurerm_role_assignment.reader) : startswith(r.role_definition_id, "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/")])
    error_message = "Reader grants should name their role under the subscription of the resource group, the form Azure stores."
  }

  assert {
    condition     = azurerm_role_assignment.reader["appi-query|analyst"].scope == azurerm_application_insights.this["appi-query"].id
    error_message = "Reader grants should be scoped to the component."
  }

  assert {
    condition     = azurerm_role_assignment.reader["appi-query|dashboard"].principal_id == "22222222-2222-2222-2222-222222222222"
    error_message = "The principal id should pass through."
  }

  assert {
    condition     = keys(output.reader_role_assignment_ids) == ["appi-query|analyst", "appi-query|dashboard"]
    error_message = "reader_role_assignment_ids should expose every grant."
  }

  assert {
    condition     = length(azurerm_role_assignment.monitoring_publisher) == 0 && length(azurerm_application_insights_standard_web_test.this) == 0
    error_message = "readers alone should create nothing else."
  }
}

# The list and map forms of publishers sit side by side: the list keeps its index keys and the map
# uses the caller's keys, all on the same resource address.
run "publisher_map_beside_list" {
  command = apply

  variables {
    application_insights = {
      "appi-pub" = {
        monitoring_publishers = [
          "11111111-1111-1111-1111-111111111111",
          "22222222-2222-2222-2222-222222222222",
        ]
        monitoring_publisher_map = {
          api    = "33333333-3333-3333-3333-333333333333"
          worker = "44444444-4444-4444-4444-444444444444"
        }
      }
    }
  }

  assert {
    condition     = toset(keys(azurerm_role_assignment.monitoring_publisher)) == toset(["appi-pub|p0", "appi-pub|p1", "appi-pub|api", "appi-pub|worker"])
    error_message = "List grants keep \"component|pN\" keys and map grants use \"component|key\"."
  }

  assert {
    condition     = azurerm_role_assignment.monitoring_publisher["appi-pub|p1"].principal_id == "22222222-2222-2222-2222-222222222222" && azurerm_role_assignment.monitoring_publisher["appi-pub|worker"].principal_id == "44444444-4444-4444-4444-444444444444"
    error_message = "Each key should carry its own principal."
  }

  assert {
    condition     = alltrue([for r in values(azurerm_role_assignment.monitoring_publisher) : endswith(r.role_definition_id, "/3913510d-42f4-4e42-8a64-420c390055eb")])
    error_message = "Map grants should use Monitoring Metrics Publisher like list grants."
  }

  assert {
    condition     = alltrue([for r in values(azurerm_role_assignment.monitoring_publisher) : startswith(r.role_definition_id, "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/")])
    error_message = "Publisher grants should name their role under the subscription of the resource group, the form Azure stores."
  }

  assert {
    condition     = length(output.monitoring_publisher_role_assignment_ids) == 4
    error_message = "monitoring_publisher_role_assignment_ids should include both forms."
  }
}

# Map grants also trip the publishers-on-a-local-auth-component check.
run "publisher_map_with_local_auth_flagged" {
  command = plan

  variables {
    application_insights = {
      "appi-mixed" = {
        local_authentication_enabled = true
        monitoring_publisher_map     = { api = "11111111-1111-1111-1111-111111111111" }
      }
    }
  }

  expect_failures = [
    check.local_auth_optins_are_visible,
    check.publishers_imply_rbac_posture,
  ]
}

# Map keys that look like list keys would collide with them, so they are rejected.
run "rejects_reserved_publisher_map_key" {
  command = plan

  variables {
    application_insights = {
      "appi-bad" = {
        monitoring_publisher_map = { p0 = "11111111-1111-1111-1111-111111111111" }
      }
    }
  }

  expect_failures = [var.application_insights]
}

# The same principal in both forms would be a duplicate role assignment.
run "rejects_principal_in_both_publisher_forms" {
  command = plan

  variables {
    application_insights = {
      "appi-bad" = {
        monitoring_publishers    = ["11111111-1111-1111-1111-111111111111"]
        monitoring_publisher_map = { api = "11111111-1111-1111-1111-111111111111" }
      }
    }
  }

  expect_failures = [var.application_insights]
}

# API keys still plan, with the deprecation warning.
run "api_keys_warn_deprecated" {
  command = plan

  variables {
    application_insights = {
      "appi-keys" = {
        api_keys = {
          reader = { read_permissions = ["api"] }
        }
      }
    }
  }

  expect_failures = [check.api_keys_are_deprecated]

  assert {
    condition     = length(azurerm_application_insights_api_key.this) == 1
    error_message = "API keys should still be created while they are supported."
  }
}

# A standard test with only a url gets the module defaults: three locations, every 300 seconds,
# 30 second timeout, enabled with retries, expect 200, SSL check on for https.
run "standard_web_test_defaults" {
  command = apply

  variables {
    application_insights = {
      "appi-web" = {
        standard_web_tests = {
          health = { url = "https://app.example.com/health" }
        }
      }
    }
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].name == "health-appi-web"
    error_message = "The test name should default to \"key-component\"."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].geo_locations == tolist(["emea-ru-msa-edge", "emea-se-sto-edge", "emea-nl-ams-azr"])
    error_message = "geo_locations should default to UK South, UK West and West Europe."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].frequency == 300 && azurerm_application_insights_standard_web_test.this["appi-web|health"].timeout == 30
    error_message = "frequency and timeout should default to 300 and 30."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].enabled == true && azurerm_application_insights_standard_web_test.this["appi-web|health"].retry_enabled == true
    error_message = "Tests should default to enabled with retries."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].request[0].http_verb == "GET" && azurerm_application_insights_standard_web_test.this["appi-web|health"].request[0].follow_redirects_enabled == true && azurerm_application_insights_standard_web_test.this["appi-web|health"].request[0].parse_dependent_requests_enabled == false
    error_message = "Requests should default to GET, following redirects, without dependent requests."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].validation_rules[0].expected_status_code == 200 && azurerm_application_insights_standard_web_test.this["appi-web|health"].validation_rules[0].ssl_check_enabled == true
    error_message = "Validation should expect 200 and check SSL for an https url."
  }

  assert {
    condition     = length(azurerm_application_insights_standard_web_test.this["appi-web|health"].validation_rules[0].content) == 0
    error_message = "No content rule without content_match."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].application_insights_id == azurerm_application_insights.this["appi-web"].id && azurerm_application_insights_standard_web_test.this["appi-web|health"].location == "uksouth"
    error_message = "The test should bind to the component and sit in its region."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|health"].tags == tomap({ Environment = "tst" })
    error_message = "Module tags should apply to the test."
  }

  assert {
    condition     = keys(output.standard_web_test_ids) == ["appi-web|health"] && output.standard_web_tests["appi-web|health"].synthetic_monitor_id != null
    error_message = "The outputs should expose the id and synthetic monitor id."
  }
}

# Every request and validation option passes through; SSL checks default off for http.
run "standard_web_test_options" {
  command = apply

  variables {
    application_insights = {
      "appi-web" = {
        tags = { Component = "web" }
        standard_web_tests = {
          login = {
            name                             = "webtest-login"
            url                              = "http://app.example.com/login"
            http_verb                        = "POST"
            headers                          = { X-Customer-InstanceId = "ApplicationInsightsAvailability:login" }
            body                             = "{\"probe\":true}"
            follow_redirects_enabled         = false
            parse_dependent_requests_enabled = true
            expected_status_code             = 302
            content_match                    = "Sign in"
            geo_locations                    = ["emea-gb-db3-azr"]
            frequency                        = 900
            timeout                          = 60
            retry_enabled                    = false
            description                      = "Login page probe."
            tags                             = { Probe = "login" }
          }
          tls = {
            url                         = "https://app.example.com/"
            ssl_cert_remaining_lifetime = 14
          }
        }
      }
    }
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|login"].name == "webtest-login"
    error_message = "name should override the default."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|login"].request[0].header[0].name == "X-Customer-InstanceId" && azurerm_application_insights_standard_web_test.this["appi-web|login"].request[0].body == "{\"probe\":true}"
    error_message = "Headers and body should pass through."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|login"].validation_rules[0].ssl_check_enabled == false
    error_message = "SSL checks should default off for an http url."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|login"].validation_rules[0].content[0].content_match == "Sign in" && azurerm_application_insights_standard_web_test.this["appi-web|login"].validation_rules[0].content[0].pass_if_text_found == true
    error_message = "content_match should pass when the text is found by default."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|login"].tags == tomap({ Environment = "tst", Component = "web", Probe = "login" })
    error_message = "Module, component and test tags should merge."
  }

  assert {
    condition     = azurerm_application_insights_standard_web_test.this["appi-web|tls"].validation_rules[0].ssl_cert_remaining_lifetime == 14
    error_message = "The certificate lifetime check should pass through."
  }
}

# Frequencies other than 300, 600 and 900 are refused by Azure, so the plan refuses them first.
run "rejects_web_test_frequency" {
  command = plan

  variables {
    application_insights = {
      "appi-bad" = {
        standard_web_tests = {
          health = { url = "https://app.example.com/health", frequency = 60 }
        }
      }
    }
  }

  expect_failures = [var.application_insights]
}

# SSL checks need an https url.
run "rejects_ssl_check_on_http" {
  command = plan

  variables {
    application_insights = {
      "appi-bad" = {
        standard_web_tests = {
          health = { url = "http://app.example.com/health", ssl_check_enabled = true }
        }
      }
    }
  }

  expect_failures = [var.application_insights]
}

# Host and User-Agent are reserved by the availability service.
run "rejects_reserved_web_test_header" {
  command = plan

  variables {
    application_insights = {
      "appi-bad" = {
        standard_web_tests = {
          health = { url = "https://app.example.com/health", headers = { host = "other.example.com" } }
        }
      }
    }
  }

  expect_failures = [var.application_insights]
}

# A test needs at least one location.
run "rejects_web_test_without_locations" {
  command = plan

  variables {
    application_insights = {
      "appi-bad" = {
        standard_web_tests = {
          health = { url = "https://app.example.com/health", geo_locations = [] }
        }
      }
    }
  }

  expect_failures = [var.application_insights]
}
