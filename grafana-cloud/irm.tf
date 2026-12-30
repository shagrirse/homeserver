# Pages the operator when the Pi's Watchdog stops pinging the heartbeat URL. The
# heartbeat itself (10 minutes, armed by the first ping) has no provider setting.
# See docs/runbooks/grafana-cloud.md.
locals {
  title         = "{% if payload.state == 'ok' %}Homeserver alerting is back{% else %}Homeserver alerting has gone silent{% endif %}"
  silent_text   = "No ping from the Pi's Watchdog for 10 minutes. The Pi, Grafana, telemetry or Telegram delivery is down, so other alerts may not arrive. If the link does not open, disconnect the phone from Tailscale: its DNS runs on the Pi.\nhttps://github.com/shagrirse/homeserver/blob/main/docs/runbooks/alerts.md#watchdog"
  restored_text = "Pings from the Pi have resumed."
  message       = "{% if payload.state == 'ok' %}${local.restored_text}{% else %}${local.silent_text}{% endif %}"
}

data "grafana_oncall_user" "operator" {
  username = var.irm_username
}

resource "grafana_oncall_escalation_chain" "operator" {
  name = "operator"
}

resource "grafana_oncall_escalation" "notify_operator" {
  escalation_chain_id = grafana_oncall_escalation_chain.operator.id
  position            = 0
  type                = "notify_persons"
  persons_to_notify   = [data.grafana_oncall_user.operator.id]
}

resource "grafana_oncall_user_notification_rule" "telegram" {
  user_id  = data.grafana_oncall_user.operator.id
  position = 0
  type     = "notify_by_telegram"
}

# Covers a broken Telegram account link and a Telegram outage.
resource "grafana_oncall_user_notification_rule" "email" {
  user_id  = data.grafana_oncall_user.operator.id
  position = 1
  type     = "notify_by_email"

  # Creates the rules one at a time, so they cannot race for a position.
  depends_on = [grafana_oncall_user_notification_rule.telegram]
}

resource "grafana_oncall_integration" "heartbeat" {
  name = "homeserver heartbeat"
  type = "webhook"

  default_route {
    escalation_chain_id = grafana_oncall_escalation_chain.operator.id
  }

  templates {
    telegram {
      title   = local.title
      message = local.message
    }

    email {
      title   = local.title
      message = local.message
    }
  }
}

output "heartbeat_url" {
  description = "URL the Pi pings. Anyone who has it can keep the heartbeat alive."
  value       = "${grafana_oncall_integration.heartbeat.link}heartbeat/"
  sensitive   = true
}
