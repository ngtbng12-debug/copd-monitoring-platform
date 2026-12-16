// Logic thuần (không I/O) xử lý gói tin cảm biến — dễ unit test.

export function toNumber(value, defaultValue = 0) {
  if (value === null || value === undefined || value === "") return defaultValue;
  const n = Number(value);
  return Number.isFinite(n) ? n : defaultValue;
}

function toBooleanReady(value) {
  return value === true || value === 1 || value === "1" || value === "true";
}

function hasOwn(obj, key) {
  return obj && Object.prototype.hasOwnProperty.call(obj, key) && obj[key] !== null && obj[key] !== undefined;
}

function boolFlag(obj, keys, defaultValue = false) {
  for (const key of keys) if (hasOwn(obj, key)) return toBooleanReady(obj[key]);
  return defaultValue;
}

export function inRange(value, min, max) {
  const n = Number(value);
  return Number.isFinite(n) && n >= min && n <= max;
}

/** Chuẩn hóa 1 bản ghi cảm biến: chỉ trả số đo khi cờ hợp lệ, ngược lại trả 0 để app hiển thị "---". */
export function normalizeSensorRow(row) {
  const latest = { ...(row || {}) };
  if (latest.raw_payload && typeof latest.raw_payload === "object") Object.assign(latest, latest.raw_payload);

  const rrRaw = toNumber(latest.rr, 0);
  const spo2Raw = toNumber(latest.spo2, 0);
  const hrRaw = toNumber(latest.hr, 0);
  const tempRaw = toNumber(latest.temperature ?? latest.temp, 0);

  const maxReady = boolFlag(
    latest,
    ["max_ready", "finger_detected", "spo2_hr_ready", "max30102_ready"],
    toBooleanReady(latest.ready) && inRange(spo2Raw, 50, 100) && inRange(hrRaw, 30, 240),
  );
  const rrOk = boolFlag(latest, ["ui_show_rr", "rr_valid"], inRange(rrRaw, 3, 60)) && inRange(rrRaw, 3, 60);
  const spo2Ok = maxReady && boolFlag(latest, ["ui_show_spo2", "spo2_valid"], inRange(spo2Raw, 50, 100)) && inRange(spo2Raw, 50, 100);
  const hrOk = maxReady && boolFlag(latest, ["ui_show_hr", "hr_valid"], inRange(hrRaw, 30, 240)) && inRange(hrRaw, 30, 240);
  const tempOk = boolFlag(latest, ["ui_show_temp", "temp_valid", "body_temp_ready"], inRange(tempRaw, 30, 45) && (rrOk || maxReady)) && inRange(tempRaw, 30, 45);
  const fullOk = rrOk && spo2Ok && hrOk && tempOk;

  Object.assign(latest, {
    max_ready: maxReady ? 1 : 0,
    ui_show_rr: rrOk ? 1 : 0, ui_show_spo2: spo2Ok ? 1 : 0, ui_show_hr: hrOk ? 1 : 0, ui_show_temp: tempOk ? 1 : 0,
    rr_valid: rrOk ? 1 : 0, spo2_valid: spo2Ok ? 1 : 0, hr_valid: hrOk ? 1 : 0, temp_valid: tempOk ? 1 : 0,
    full_vitals_ready: fullOk ? 1 : 0,
    device_worn: rrOk || maxReady || tempOk || boolFlag(latest, ["device_worn", "worn"], false) ? 1 : 0,
    rr: rrOk ? rrRaw : 0,
    hr: hrOk ? hrRaw : 0,
    spo2: spo2Ok ? spo2Raw : 0,
    temperature: tempOk ? tempRaw : 0,
    temp: tempOk ? tempRaw : 0,
    temp_raw: tempRaw,
    ready: fullOk,
  });
  latest.alert_message = latest.alert_message || latest.current_message || latest.message || "DANG CAP NHAT DU LIEU CAM BIEN";
  return latest;
}

export function getAlertType(payload) {
  const msg = String(payload.message || payload.alert_message || "").toUpperCase();
  if (msg.includes("SPO2")) return "SpO2";
  if (msg.includes("HR")) return "HR";
  if (msg.includes("RR")) return "RR";
  if (msg.includes("NHIET") || msg.includes("TEMP")) return "Temp";
  return "General";
}

/** Kiểm tra gói MQTT: phải là object JSON và có số đo nằm trong miền vật lý hợp lý. */
export function validatePayload(payload) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return "payload phải là object JSON";
  const checks = [["rr", 0, 200], ["hr", 0, 300], ["spo2", 0, 100], ["temp", 0, 60], ["alert_level", 0, 3]];
  for (const [key, min, max] of checks) {
    if (hasOwn(payload, key) && !inRange(payload[key], min, max)) return `${key} ngoài miền hợp lệ`;
  }
  const device = payload.device ?? payload.device_id;
  if (device !== undefined && !/^[A-Za-z0-9_-]{1,64}$/.test(String(device))) return "device_id không hợp lệ";
  return null;
}

/** Biến payload ESP32 thành hàng sensor_data + danh sách cảnh báo cần ghi. */
export function buildSensorRecords(payload, { patientId, deviceId }) {
  const normalized = normalizeSensorRow({ ...payload, raw_payload: payload });
  const alertLevel = toNumber(payload.alert ?? payload.alert_level, 0);
  const alertMessage = payload.message || payload.alert_message || "";
  const ready = !!normalized.ready;
  const rr = toNumber(normalized.rr, 0);
  const hr = toNumber(normalized.hr, 0);
  const spo2 = toNumber(normalized.spo2, 0);
  const temperature = toNumber(normalized.temp ?? normalized.temperature, 0);

  const sensor = {
    patient_id: patientId, device_id: deviceId, ready, rr, hr, spo2, temperature,
    flex_raw: toNumber(payload.flex_raw, 0), flex_filtered: toNumber(payload.flex_filtered, 0),
    flex_baseline: toNumber(payload.flex_baseline, 0), flex_delta: toNumber(payload.flex_delta ?? payload.amp, 0),
    alert_level: alertLevel, alert_message: alertMessage, raw_payload: payload,
  };

  const alerts = [];
  if (ready && alertLevel > 0) {
    alerts.push({
      patient_id: patientId, device_id: deviceId, alert_level: alertLevel, alert_type: getAlertType(payload),
      alert_value: spo2 || hr || rr || temperature || 0, threshold_value: 0, message: alertMessage || "CANH BAO TU THIET BI",
    });
  }
  const predictReady = toNumber(payload.predict_ready ?? payload.early_warning_ready, 0) === 1;
  const predictLevel = toNumber(payload.predict_level ?? payload.early_warning_level, 0);
  if (predictReady && predictLevel > 0) {
    const count = String(payload.predict_count || "").trim() || "?";
    const text = String(payload.predict_conclusion || payload.predict_message || payload.early_warning_conclusion || payload.early_warning_message || "").trim();
    alerts.push({
      patient_id: patientId, device_id: deviceId, alert_level: predictLevel, alert_type: "EARLY_WARNING",
      alert_value: predictLevel, threshold_value: 0, message: `[Dự báo #${count}] ${text || "CANH BAO SOM TU THIET BI"}`,
      dedupe: true,
    });
  }
  return { sensor, alerts };
}
