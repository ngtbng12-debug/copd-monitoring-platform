// Xử lý 1 bản tin MQTT từ thiết bị: xác định bệnh nhân, lưu sensor_data, ghi cảnh báo.
import { buildSensorRecords, validatePayload } from "./sensor.js";

export function createIngestor({ repo, metrics, config, logger = console }) {
  async function resolvePatientId(deviceId) {
    const device = await repo.getDevice(deviceId);
    if (device) {
      // Thiết bị đã bị bỏ gán (người dùng đăng xuất) -> không lưu vào tài khoản cũ.
      if (!device.active || !device.patient_id) return null;
      return (await repo.getPatient(device.patient_id)) ? device.patient_id : null;
    }
    // Bản gốc lấy "bệnh nhân mới tạo gần nhất" khi chưa gán thiết bị -> có thể ghi
    // dữ liệu y tế vào nhầm hồ sơ. Đã bỏ; chỉ dùng DEFAULT_PATIENT_ID nếu cấu hình tường minh.
    if (config.defaultPatientId && (await repo.getPatient(config.defaultPatientId))) return config.defaultPatientId;
    return null;
  }

  return async function handleMessage(raw) {
    let payload;
    try {
      payload = JSON.parse(raw.toString());
    } catch {
      metrics.mqttMessages.inc({ result: "invalid_json" });
      return { result: "invalid_json" };
    }
    const invalid = validatePayload(payload);
    if (invalid) {
      metrics.mqttMessages.inc({ result: "invalid_payload" });
      logger.warn?.(`Bỏ qua bản tin MQTT: ${invalid}`);
      return { result: "invalid_payload", reason: invalid };
    }

    const deviceId = String(payload.device || payload.device_id || "COPD_01");
    metrics.deviceLastSeen.set({ device_id: deviceId }, Date.now() / 1000);
    const patientId = await resolvePatientId(deviceId);
    if (!patientId) {
      await repo.touchDevice(deviceId, "ESP32-S3 COPD Monitor");
      metrics.mqttMessages.inc({ result: "unassigned_device" });
      return { result: "unassigned_device" };
    }

    const { sensor, alerts } = buildSensorRecords(payload, { patientId, deviceId });
    await repo.markDeviceSeen(deviceId);
    await repo.insertSensor(sensor);
    for (const alert of alerts) {
      if (alert.dedupe && (await repo.alertExists(alert))) continue;
      await repo.insertAlert(alert);
      metrics.alertsCreated.inc({ type: alert.alert_type });
    }
    metrics.mqttMessages.inc({ result: "saved" });
    return { result: "saved", patientId };
  };
}
