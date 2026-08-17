# A hard cost ceiling with alerts, created before the cluster it guards.
#
# The failure mode this exists for is not the demo - a build, a look around and
# a teardown is about 20 cents. It is walking away with the cluster up. At
# ~$0.22/hour a forgotten cluster spends the entire budget in under a day, and
# nothing in AWS will tell you unless something is configured to.

variable "monthly_budget_usd" {
  description = "Hard ceiling for this project's monthly spend."
  type        = number
  default     = 5
}

variable "budget_alert_email" {
  description = <<-EOT
    Where budget alerts go. Leave empty to skip the budget entirely - but then
    nothing warns you, so `make up` prints a warning when it is unset.
  EOT
  type        = string
  default     = ""
}

resource "aws_budgets_budget" "project" {
  count = var.budget_alert_email == "" ? 0 : 1

  name         = "${var.cluster_name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Scoped by tag, so this measures THIS project rather than the whole account
  # - which is the reason every resource carries CostCenter=portfolio.
  cost_filter {
    name   = "TagKeyValue"
    values = ["user:CostCenter$portfolio"]
  }

  # 50% actual - early enough to act.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_alert_email]
  }

  # 80% FORECASTED. This is the one that actually saves money: it fires based
  # on run rate, so a cluster left up on day 2 triggers it long before the
  # spend has happened. An actual-only alert tells you after the fact.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_alert_email]
  }
}

output "budget_status" {
  value = var.budget_alert_email == "" ? "NO BUDGET ALERT - set budget_alert_email to get warned before you overspend" : format("budget $%d/month, alerts to %s at 50%% actual, 80%% forecast, 100%% actual", var.monthly_budget_usd, var.budget_alert_email)
}
