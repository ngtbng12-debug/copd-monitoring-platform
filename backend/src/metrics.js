import client from "prom-client";

export function createMetrics() {
  const registry = new client.Registry();
  client.collectDefaultMetrics({ register: registry, prefix: "copd_" });

  const httpDuration = new client.Histogram({
    name: "copd_http_request_duration_seconds",
    help: "Thời gian xử lý HTTP request",
    labelNames: ["method", "route", "status"],
    buckets: [0.01, 0.05, 0.1, 0.25, 0.5, 1, 2, 5],
    registers: [registry],
  });
  const mqttMessages = new client.Counter({
    name: "copd_mqtt_messages_total",
    help: "Số bản tin MQTT nhận được theo kết quả xử lý",
    labelNames: ["result"],
    registers: [registry],
  });
  const mqttConnected = new client.Gauge({
    name: "copd_mqtt_connected", help: "1 nếu backend đang kết nối MQTT broker", registers: [registry],
  });
  const alertsCreated = new client.Counter({
    name: "copd_alerts_created_total", help: "Số cảnh báo được ghi", labelNames: ["type"], registers: [registry],
  });
  const deviceLastSeen = new client.Gauge({
    name: "copd_device_last_seen_timestamp_seconds", help: "Thời điểm cuối thiết bị gửi dữ liệu", labelNames: ["device_id"], registers: [registry],
  });
  const authFailures = new client.Counter({
    name: "copd_auth_failures_total", help: "Số lần đăng nhập thất bại", registers: [registry],
  });

  return { registry, httpDuration, mqttMessages, mqttConnected, alertsCreated, deviceLastSeen, authFailures };
}
