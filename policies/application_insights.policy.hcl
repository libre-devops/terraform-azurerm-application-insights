# The secure defaults of this module's Application Insights components and availability tests. In an HCP
# Terraform or Terraform Enterprise policy set they check every azurerm_application_insights and
# azurerm_application_insights_standard_web_test in a plan, whichever module or resource block it comes from.
policy {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}

resource_policy "azurerm_application_insights" "local_authentication_off" {
  enforcement_level = "advisory"

  enforce {
    condition     = attrs.local_authentication_enabled == false
    error_message = "Set local_authentication_enabled to false, so that a leaked connection string is not enough to send telemetry. Ignore this for a sender that cannot use Microsoft Entra ID, such as the JavaScript SDK in a browser."
  }
}

resource_policy "azurerm_application_insights" "ip_masking_on" {
  enforcement_level = "advisory"

  enforce {
    condition     = attrs.ip_masking_enabled == true
    error_message = "Leave ip_masking_enabled out or set it to true, so that the IP addresses of your users are not stored. Ignore this if you need the addresses and may keep them."
  }
}

resource_policy "azurerm_application_insights_standard_web_test" "certificate_checked" {
  enforcement_level = "advisory"

  locals {
    checked    = core::anytrue([for rules in attrs.validation_rules : rules.ssl_check_enabled == true])
    plain_http = core::anytrue([for request in attrs.request : core::startswith(core::lower(request.url), "http://")])
  }

  enforce {
    condition     = core::anytrue([local.checked, local.plain_http])
    error_message = "Set ssl_check_enabled to true in validation_rules, so that the test fails when the site's certificate is not valid. Ignore this for a site that has a self-signed certificate on purpose."
  }
}
