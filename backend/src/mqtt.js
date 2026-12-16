import mqtt from "mqtt";

export function startMqtt({ config, onMessage, metrics, logger = console }) {
  const { url, username, password, topic, sharedGroup } = config.mqtt;
  // Shared subscription: nhiều replica backend cùng group -> broker chia bản tin, không bị xử lý trùng.
  const subscription = sharedGroup ? `$share/${sharedGroup}/${topic}` : topic;
  const client = mqtt.connect(url, {
    clientId: `copd_backend_${Math.random().toString(16).slice(2, 10)}`,
    username, password, clean: true, reconnectPeriod: 5000, connectTimeout: 10_000,
  });

  client.on("connect", () => {
    metrics.mqttConnected.set(1);
    logger.info?.(`MQTT connected: ${url}`);
    client.subscribe(subscription, { qos: 1 }, (err) => {
      if (err) logger.error?.(`MQTT subscribe lỗi: ${err.message}`);
      else logger.info?.(`MQTT subscribed: ${subscription}`);
    });
  });
  client.on("close", () => metrics.mqttConnected.set(0));
  client.on("error", (err) => logger.error?.(`MQTT error: ${err.message}`));
  client.on("message", async (_topic, message) => {
    try {
      await onMessage(message);
    } catch (err) {
      metrics.mqttMessages.inc({ result: "error" });
      logger.error?.(`Lỗi xử lý bản tin MQTT: ${err.message}`);
    }
  });
  return client;
}
