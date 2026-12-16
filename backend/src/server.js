import { loadConfig } from "./config.js";
import { createPool } from "./db.js";
import { createRepo } from "./repo.js";
import { createMetrics } from "./metrics.js";
import { createApp } from "./app.js";
import { createIngestor } from "./ingest.js";
import { startMqtt } from "./mqtt.js";
import { migrate } from "./migrate.js";
import { logger } from "./logger.js";

const config = loadConfig();
const pool = createPool(config.databaseUrl);
const repo = createRepo(pool);
const metrics = createMetrics();

if (process.env.MIGRATE_ON_START === "true") await migrate(pool, logger.info);

let mqttClient = null;
if (config.mqtt.enabled) {
  const onMessage = createIngestor({ repo, metrics, config, logger });
  mqttClient = startMqtt({ config, onMessage, metrics, logger });
}

const app = createApp({ repo, config, metrics, logger, mqttStatus: () => !!mqttClient?.connected });
const server = app.listen(config.port, () => logger.info(`COPD backend listening on :${config.port} (${config.env})`));

// Tắt êm khi nhận SIGTERM (docker stop / K8s rolling update): ngừng nhận request, đóng MQTT, đóng pool DB.
let shuttingDown = false;
async function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  logger.info(`Nhận ${signal}, đang tắt...`);
  const force = setTimeout(() => process.exit(1), 10_000).unref();
  server.close(async () => {
    await new Promise((r) => (mqttClient ? mqttClient.end(false, {}, r) : r()));
    await pool.end();
    clearTimeout(force);
    logger.info("Đã tắt sạch");
    process.exit(0);
  });
}
process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
