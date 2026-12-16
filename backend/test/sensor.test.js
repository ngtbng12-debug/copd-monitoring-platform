import { test } from "node:test";
import assert from "node:assert/strict";
import { normalizeSensorRow, validatePayload, buildSensorRecords, getAlertType } from "../src/sensor.js";

const fullPayload = { device: "COPD_01", ready: 1, rr: 18, hr: 90, spo2: 96, temp: 36.8, alert_level: 0 };

test("đủ 4 chỉ số hợp lệ -> ready=true và giữ nguyên số đo", () => {
  const r = normalizeSensorRow(fullPayload);
  assert.equal(r.ready, true);
  assert.equal(r.full_vitals_ready, 1);
  assert.deepEqual([r.rr, r.hr, r.spo2, r.temperature], [18, 90, 96, 36.8]);
});

test("bỏ tay khỏi MAX30102 (spo2/hr null) -> trả 0 để app hiển thị ---", () => {
  const r = normalizeSensorRow({ ...fullPayload, ready: 0, spo2: null, hr: null });
  assert.equal(r.spo2, 0);
  assert.equal(r.hr, 0);
  assert.equal(r.ready, false);
  assert.equal(r.rr, 18);
});

test("nhiệt độ ngoài 30-45°C bị loại", () => {
  assert.equal(normalizeSensorRow({ ...fullPayload, temp: 25 }).temperature, 0);
});

test("validatePayload chặn dữ liệu rác", () => {
  assert.equal(validatePayload(fullPayload), null);
  assert.match(validatePayload([1, 2]), /object/);
  assert.match(validatePayload({ ...fullPayload, spo2: 150 }), /spo2/);
  assert.match(validatePayload({ ...fullPayload, device: "../etc" }), /device_id/);
});

test("cảnh báo hiện tại + cảnh báo sớm được tạo đúng", () => {
  const { sensor, alerts } = buildSensorRecords(
    { ...fullPayload, spo2: 88, alert_level: 2, message: "SPO2 THAP", predict_ready: 1, predict_level: 1, predict_count: 3 },
    { patientId: "01", deviceId: "COPD_01" },
  );
  assert.equal(sensor.patient_id, "01");
  assert.equal(alerts.length, 2);
  assert.equal(alerts[0].alert_type, "SpO2");
  assert.equal(alerts[1].alert_type, "EARLY_WARNING");
  assert.match(alerts[1].message, /#3/);
});

test("getAlertType", () => {
  assert.equal(getAlertType({ message: "NHIET DO CAO" }), "Temp");
  assert.equal(getAlertType({}), "General");
});
