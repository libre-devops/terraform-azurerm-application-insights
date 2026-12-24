policytest {
  targets = ["application_insights.policy.hcl"]
}

# What the module builds when only the required inputs are given. It leaves ip_masking_enabled out, and the
# provider fills in true.
resource "azurerm_application_insights" "module_defaults" {
  attrs = {
    local_authentication_enabled = false
    ip_masking_enabled           = true
  }
}

resource "azurerm_application_insights" "local_authentication_on" {
  expect_failure = true
  attrs = {
    local_authentication_enabled = true
    ip_masking_enabled           = true
  }
}

resource "azurerm_application_insights" "local_authentication_null" {
  expect_failure = true
  attrs = {
    local_authentication_enabled = null
    ip_masking_enabled           = true
  }
}

resource "azurerm_application_insights" "ip_addresses_stored" {
  expect_failure = true
  attrs = {
    local_authentication_enabled = false
    ip_masking_enabled           = false
  }
}

# What the module builds when only the url of a test is given, and it is https.
resource "azurerm_application_insights_standard_web_test" "module_defaults" {
  attrs = {
    request          = [{ url = "https://app.example.com/health" }]
    validation_rules = [{ ssl_check_enabled = true }]
  }
}

# A plain http address has no certificate to check.
resource "azurerm_application_insights_standard_web_test" "plain_http" {
  attrs = {
    request          = [{ url = "http://app.example.com/health" }]
    validation_rules = [{ ssl_check_enabled = false }]
  }
}

resource "azurerm_application_insights_standard_web_test" "plain_http_in_capitals" {
  attrs = {
    request          = [{ url = "HTTP://app.example.com/health" }]
    validation_rules = []
  }
}

resource "azurerm_application_insights_standard_web_test" "certificate_not_checked" {
  expect_failure = true
  attrs = {
    request          = [{ url = "https://app.example.com/health" }]
    validation_rules = [{ ssl_check_enabled = false }]
  }
}

resource "azurerm_application_insights_standard_web_test" "certificate_check_null" {
  expect_failure = true
  attrs = {
    request          = [{ url = "https://app.example.com/health" }]
    validation_rules = [{ ssl_check_enabled = null }]
  }
}

resource "azurerm_application_insights_standard_web_test" "no_validation_rules" {
  expect_failure = true
  attrs = {
    request          = [{ url = "https://app.example.com/health" }]
    validation_rules = []
  }
}
