variable "resource_group_id" {
  description = "Resource id of the resource group to create the components in. The name is parsed from it (pass the rg module's ids output)."
  type        = string

  validation {
    condition     = try(provider::azurerm::parse_resource_id(var.resource_group_id).resource_type, "") == "resourceGroups"
    error_message = "resource_group_id must be a resource group id of the form /subscriptions/<sub>/resourceGroups/<name>."
  }
}

variable "location" {
  description = "Azure region for the components."
  type        = string
}

variable "tags" {
  description = "Tags applied to every component (merged with any per-component tags)."
  type        = map(string)
  default     = {}
}

variable "workspace_id" {
  description = "Default Log Analytics workspace the components are based on (classic Application Insights is retired, so every component must be workspace-based). Overridable per component with its own workspace_id."
  type        = string
  default     = null
}

variable "application_insights" {
  description = <<DESC
The Application Insights components to create, keyed by component name. Every component is
workspace-based (set the module-level workspace_id or a per-component override; classic components
are retired).

AUTH POSTURE (RBAC vs instrumentation key): local_authentication_enabled defaults to FALSE, meaning
ingestion requires Entra ID (RBAC) auth and a bare instrumentation key or connection string is not
enough to send telemetry. Grant senders the Monitoring Metrics Publisher role on the component by
listing their principal ids in monitoring_publishers or monitoring_publisher_map (the module
creates the role assignments), or grant it elsewhere. Set local_authentication_enabled = true for
classic instrumentation-key ingestion; a plan-time check makes that opt-in visible.

Per-component attributes: application_type (default web); workspace_id; retention_in_days (default
90); daily_data_cap_in_gb and daily_data_cap_notifications_enabled; sampling_percentage;
ip_masking_enabled; internet_ingestion_enabled / internet_query_enabled;
force_customer_storage_for_profiler; tags.

Role grants on the component:

- monitoring_publisher_map: map of a stable key you choose to a principal object id, granted
  Monitoring Metrics Publisher (Entra ID ingestion). Keyed "component|key", so removing or
  reordering entries never recreates the other grants. Keys of the form p<digits> are reserved for
  the list form. Prefer this form.
- monitoring_publishers: list of principal object ids, granted Monitoring Metrics Publisher. Keyed
  by position ("component|p0", "component|p1", ...), so removing an entry recreates every grant
  after it. Kept for existing callers; to move a principal to the map form without recreating its
  grant, add a moved block in the calling configuration from
  module.<name>.azurerm_role_assignment.monitoring_publisher["component|pN"] to
  module.<name>.azurerm_role_assignment.monitoring_publisher["component|key"].
- readers: map of a stable key you choose to a principal object id, granted Reader on the
  component so the principal can query its data through the Application Insights API
  (https://api.applicationinsights.io/v1/apps/<app id>/query, app ids in the app_ids output) with
  Entra ID tokens. This is the replacement for query API keys. Keyed "component|key".

Conditional sub-resources, all keyed by name within the component:

- api_keys: DEPRECATED. Querying Application Insights with API keys retires on 31 March 2027 and
  new keys may already be refused; use readers (Entra ID tokens) instead. Components with
  local_authentication_enabled = false (the default) already refuse API key data access. A
  plan-time check warns while any are set. read_permissions (agentconfig, aggregate, api, draft,
  extendqueries, search) and write_permissions (annotations). The generated api_key secret is only
  available at creation and is exported in the sensitive api_keys output.
- analytics_items: saved Log Analytics artefacts. type (query, function, folder, recent; default
  query), scope (shared or user; default shared; functions must be shared), content, function_alias
  (required for functions).
- smart_detection_rules: keyed by the built-in rule name (Slow page load time, Slow server response
  time, Long dependency duration, Degradation in server response time, Degradation in dependency
  duration, Degradation in trace severity ratio, Abnormal rise in exception volume, Abnormal rise in
  daily data volume, Potential memory leak detected, Potential security issue detected). enabled
  (default true), send_emails_to_subscription_owners (default true), additional_email_recipients.
  Note: Microsoft's alert-based smart detection (preview) does not carry over Slow page load time,
  Slow server response time, Long dependency duration, Potential security issue detected or
  Abnormal rise in daily data volume; once a component is migrated to it, tuning for those rules
  has no effect.
- standard_web_tests: standard availability tests (the classic URL ping test retires on 30
  September 2028 and is not offered). COST: billed per scheduled run at every location, so the
  default is none; runs per day per test are locations x 86400 / frequency. See
  https://azure.microsoft.com/pricing/details/monitor/ before adding any. Fields: url (http or
  https); http_verb (default GET); headers (map; Host and User-Agent are reserved by Azure); body;
  follow_redirects_enabled (default true); parse_dependent_requests_enabled (default false, so only
  the URL itself is fetched); expected_status_code (default 200); ignore_status_code (default
  false); ssl_check_enabled (default true for https URLs, false otherwise);
  ssl_cert_remaining_lifetime (days, 1 to 365, https only); content_match with
  content_ignore_case (default false) and content_pass_if_text_found (default true: the test passes
  when the text is found); geo_locations (default UK South, UK West and West Europe; Microsoft
  recommends five for X of Y location alerts, at extra cost); frequency (300, 600 or 900 seconds;
  default 300); timeout (seconds, default 30); enabled (default true); retry_enabled (default
  true); description; tags; name (default "<key>-<component>", since web tests are resource group
  level resources).
DESC
  type = map(object({
    application_type                     = optional(string, "web")
    workspace_id                         = optional(string)
    retention_in_days                    = optional(number, 90)
    daily_data_cap_in_gb                 = optional(number)
    daily_data_cap_notifications_enabled = optional(bool)
    sampling_percentage                  = optional(number)
    ip_masking_enabled                   = optional(bool)
    local_authentication_enabled         = optional(bool, false)
    internet_ingestion_enabled           = optional(bool, true)
    internet_query_enabled               = optional(bool, true)
    force_customer_storage_for_profiler  = optional(bool, false)
    tags                                 = optional(map(string))

    monitoring_publishers    = optional(list(string), [])
    monitoring_publisher_map = optional(map(string), {})
    readers                  = optional(map(string), {})

    api_keys = optional(map(object({
      read_permissions  = optional(list(string), [])
      write_permissions = optional(list(string), [])
    })), {})

    analytics_items = optional(map(object({
      content        = string
      type           = optional(string, "query")
      scope          = optional(string, "shared")
      function_alias = optional(string)
    })), {})

    smart_detection_rules = optional(map(object({
      enabled                            = optional(bool, true)
      send_emails_to_subscription_owners = optional(bool)
      additional_email_recipients        = optional(list(string))
    })), {})

    standard_web_tests = optional(map(object({
      url                              = string
      http_verb                        = optional(string, "GET")
      headers                          = optional(map(string), {})
      body                             = optional(string)
      follow_redirects_enabled         = optional(bool, true)
      parse_dependent_requests_enabled = optional(bool, false)
      expected_status_code             = optional(number, 200)
      ignore_status_code               = optional(bool, false)
      ssl_check_enabled                = optional(bool)
      ssl_cert_remaining_lifetime      = optional(number)
      content_match                    = optional(string)
      content_ignore_case              = optional(bool, false)
      content_pass_if_text_found       = optional(bool, true)
      geo_locations                    = optional(list(string), ["emea-ru-msa-edge", "emea-se-sto-edge", "emea-nl-ams-azr"])
      frequency                        = optional(number, 300)
      timeout                          = optional(number, 30)
      enabled                          = optional(bool, true)
      retry_enabled                    = optional(bool, true)
      description                      = optional(string)
      tags                             = optional(map(string))
      name                             = optional(string)
    })), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for c in values(var.application_insights) : contains(["ios", "java", "MobileCenter", "Node.JS", "other", "phone", "store", "web"], c.application_type)])
    error_message = "application_type must be one of: ios, java, MobileCenter, Node.JS, other, phone, store, web."
  }

  validation {
    condition     = alltrue([for c in values(var.application_insights) : contains([30, 60, 90, 120, 180, 270, 365, 550, 730], c.retention_in_days)])
    error_message = "retention_in_days must be one of: 30, 60, 90, 120, 180, 270, 365, 550, 730."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for k in values(c.api_keys) : (
          alltrue([for p in k.read_permissions : contains(["agentconfig", "aggregate", "api", "draft", "extendqueries", "search"], p)]) &&
          alltrue([for p in k.write_permissions : contains(["annotations"], p)]) &&
          length(k.read_permissions) + length(k.write_permissions) > 0
        )
      ]
    ]))
    error_message = "Each api_keys entry needs at least one permission; read_permissions from agentconfig/aggregate/api/draft/extendqueries/search, write_permissions only annotations."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for i in values(c.analytics_items) : (
          contains(["query", "function", "folder", "recent"], i.type) &&
          contains(["shared", "user"], i.scope) &&
          (i.type != "function" || (i.function_alias != null && i.scope == "shared"))
        )
      ]
    ]))
    error_message = "analytics_items: type must be query/function/folder/recent, scope shared/user, and functions need a function_alias with shared scope."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for name, r in c.smart_detection_rules : contains([
          "Slow page load time", "Slow server response time", "Long dependency duration",
          "Degradation in server response time", "Degradation in dependency duration",
          "Degradation in trace severity ratio", "Abnormal rise in exception volume",
          "Abnormal rise in daily data volume", "Potential memory leak detected",
          "Potential security issue detected",
        ], name)
      ]
    ]))
    error_message = "smart_detection_rules keys must be the built-in rule names (for example \"Slow server response time\"); see the variable description for the full list."
  }

  validation {
    condition     = alltrue([for c in values(var.application_insights) : c.sampling_percentage == null || (coalesce(c.sampling_percentage, 100) > 0 && coalesce(c.sampling_percentage, 100) <= 100)])
    error_message = "sampling_percentage, when set, must be between 0 (exclusive) and 100 (inclusive)."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for k in keys(c.monitoring_publisher_map) : length(regexall("^p[0-9]+$", k)) == 0
      ]
    ]))
    error_message = "monitoring_publisher_map keys of the form p<digits> (p0, p1, ...) are reserved for the list form (monitoring_publishers); choose a descriptive key such as the identity's name."
  }

  validation {
    condition = alltrue([
      for c in values(var.application_insights) :
      length(setintersection(toset(c.monitoring_publishers), toset(values(c.monitoring_publisher_map)))) == 0
    ])
    error_message = "A principal is listed in both monitoring_publishers and monitoring_publisher_map for the same component; Azure refuses the duplicate role assignment. Keep it in one of them."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for t in values(c.standard_web_tests) : (
          length(regexall("^https?://", lower(t.url))) > 0 &&
          contains(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"], t.http_verb) &&
          contains([300, 600, 900], t.frequency) &&
          t.timeout > 0 &&
          length(t.geo_locations) > 0 && length(t.geo_locations) <= 16 &&
          length(distinct(t.geo_locations)) == length(t.geo_locations) &&
          (t.body == null ? true : length(t.body) > 0) &&
          (t.content_match == null ? true : length(t.content_match) > 0)
        )
      ]
    ]))
    error_message = "standard_web_tests: url must start with http:// or https://, http_verb one of GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS, frequency 300/600/900, timeout above 0, geo_locations 1 to 16 distinct entries, and body/content_match non-empty when set."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for t in values(c.standard_web_tests) : (
          startswith(lower(t.url), "https://") || (t.ssl_check_enabled != true && t.ssl_cert_remaining_lifetime == null)
        ) && (t.ssl_cert_remaining_lifetime == null ? true : t.ssl_cert_remaining_lifetime >= 1 && t.ssl_cert_remaining_lifetime <= 365)
      ]
    ]))
    error_message = "standard_web_tests: ssl_check_enabled = true and ssl_cert_remaining_lifetime need an https:// url, and ssl_cert_remaining_lifetime must be 1 to 365 days."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.application_insights) : [
        for t in values(c.standard_web_tests) : [
          for h in keys(t.headers) : !contains(["host", "user-agent"], lower(h))
        ]
      ]
    ]))
    error_message = "standard_web_tests: the Host and User-Agent headers are reserved by Azure availability tests and cannot be set."
  }
}
