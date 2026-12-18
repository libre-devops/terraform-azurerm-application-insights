# check blocks run after every plan and apply and warn (without blocking) on configuration that would
# quietly weaken the module's posture.

# The module does nothing without at least one component.
check "creates_at_least_one_component" {
  assert {
    condition     = length(var.application_insights) > 0
    error_message = "No components would be created: set application_insights."
  }
}

# Instrumentation-key (local) auth is the legacy posture; opting into it should be a visible state,
# not a forgotten one.
check "local_auth_optins_are_visible" {
  assert {
    condition     = alltrue([for k, c in var.application_insights : !c.local_authentication_enabled])
    error_message = "These components accept instrumentation-key (local) ingestion: ${join(", ", sort([for k, c in var.application_insights : k if c.local_authentication_enabled]))}. The RBAC posture (local_authentication_enabled = false plus Monitoring Metrics Publisher grants) is the secure default."
  }
}

# A publisher grant on a local-auth component is legal but usually means the caller intended the RBAC
# posture and forgot to keep local auth off.
check "publishers_imply_rbac_posture" {
  assert {
    condition     = alltrue([for k, c in var.application_insights : !(c.local_authentication_enabled && length(c.monitoring_publishers) + length(c.monitoring_publisher_map) > 0)])
    error_message = "These components grant Monitoring Metrics Publisher but still accept instrumentation-key ingestion: ${join(", ", sort([for k, c in var.application_insights : k if c.local_authentication_enabled && length(c.monitoring_publishers) + length(c.monitoring_publisher_map) > 0]))}. Consider local_authentication_enabled = false so RBAC is the only ingestion path."
  }
}

# Querying Application Insights with API keys retires on 31 March 2027 (Microsoft extended it from
# 2026, and new keys may already be refused). Existing keys keep working until then; the
# replacement is Entra ID tokens with Reader on the component (the readers input).
check "api_keys_are_deprecated" {
  assert {
    condition     = alltrue([for k, c in var.application_insights : length(c.api_keys) == 0])
    error_message = "These components still create API keys: ${join(", ", sort([for k, c in var.application_insights : k if length(c.api_keys) > 0]))}. Querying with API keys retires on 31 March 2027; grant the callers Reader with the readers input and query with Entra ID tokens, then remove api_keys."
  }
}
