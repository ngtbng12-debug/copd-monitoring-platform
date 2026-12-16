// Giả lập thiết bị ESP32-S3: gửi gói JSON giống hệt firmware mỗi giây.
// SCENARIO=normal | deteriorating (SpO2 giảm dần, RR/HR tăng -> sinh cảnh báo) | flaky (mất tín hiệu ngẫu nhiên)
import mqtt from "mqtt";

const url = process.env.MQTT_URL || "mqtt://localhost:1883";
const topic = process.env.MQTT_TOPIC || "copd/patient1/data";
const devices = (process.env.DEVICE_IDS || "COPD_01").split(",").map((s) => s.trim());
const scenario = process.env.SCENARIO || "deteriorating";
const intervalMs = Number(process.env.INTERVAL_MS || 1000);

const client = mqtt.connect(url, {
  clientId: `sim_${Math.random().toString(16).slice(2, 8)}`,
  username: process.env.MQTT_USERNAME, password: process.env.MQTT_PASSWORD, reconnectPeriod: 3000,
});

const jitter = (v, d) => v + (Math.random() * 2 - 1) * d;
const round = (v, n = 0) => Number(v.toFixed(n));

function alertLevel({ rr, hr, spo2, temp }) {
  if (spo2 < 88 || rr > 30) return 3;
  if (spo2 < 90 || rr > 25 || hr > 120) return 2;
  if (spo2 < 93 || rr > 22 || hr > 105 || temp > 37.8) return 1;
  return 0;
}

let t = 0;
function sample(deviceId) {
  const k = scenario === "deteriorating" ? Math.min(t / 600, 1) : 0; // xấu dần trong 10 phút rồi giữ
  let v = {
    rr: round(jitter(17 + 12 * k, 1)),
    hr: round(jitter(82 + 35 * k, 3)),
    spo2: round(Math.min(100, jitter(97 - 10 * k, 0.6))),
    temp: round(jitter(36.7 + 1.2 * k, 0.1), 1),
  };
  const lost = scenario === "flaky" && Math.random() < 0.2;
  const level = alertLevel(v);
  const msg = ["BINH THUONG", "CANH BAO NHE", "SPO2 THAP - NGUY CO CAO", "NGUY CAP - SPO2 RAT THAP"][level];
  const predictLevel = scenario === "deteriorating" && t > 120 ? Math.min(3, level + 1) : 0;
  return {
    device: deviceId,
    ready: lost ? 0 : 1,
    device_worn: 1,
    rr: v.rr,
    spo2: lost ? null : v.spo2,
    hr: lost ? null : v.hr,
    temp: v.temp,
    alert_level: lost ? 0 : level,
    message: msg,
    predict_ready: t > 120 ? 1 : 0,
    predict_level: predictLevel,
    predict_count: Math.floor(t / 120),
    predict_conclusion: predictLevel ? "Xu huong SpO2 giam, nguy co suy ho hap trong 5 phut" : "",
    wifi: 1,
    mqtt: 1,
  };
}

client.on("connect", () => console.log(`[sim] connected ${url}, scenario=${scenario}, devices=${devices.join(",")}`));
client.on("error", (e) => console.error(`[sim] ${e.message}`));
setInterval(() => {
  if (!client.connected) return;
  t += intervalMs / 1000;
  for (const d of devices) client.publish(topic, JSON.stringify(sample(d)), { qos: 1 });
  if (Math.round(t) % 30 === 0) console.log(`[sim] t=${Math.round(t)}s đã gửi`);
}, intervalMs);

process.on("SIGTERM", () => client.end(false, {}, () => process.exit(0)));
