import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import request from "supertest";
import { setup } from "./helpers/setup.js";
import { createIngestor } from "../src/ingest.js";

let ctx;
const PASS = "demo-password-1";

async function seed() {
  const h = await request(ctx.app).post("/api/auth/register").send({ email: "bv@x.vn", password: PASS, full_name: "BV A", role: "hospital" });
  const hospitalId = h.body.user.hospital_id;
  const p = await request(ctx.app).post("/api/auth/register").send({ email: "bn@x.vn", password: PASS, full_name: "BN A", role: "patient", hospital_id: hospitalId });
  return { hospital: h.body, patient: p.body, hospitalId, patientId: p.body.user.patient_id };
}

beforeEach(() => { ctx = setup(); });

test("health và metrics", async () => {
  assert.equal((await request(ctx.app).get("/health")).status, 200);
  assert.equal((await request(ctx.app).get("/ready")).status, 200);
  const m = await request(ctx.app).get("/metrics");
  assert.match(m.text, /copd_http_request_duration_seconds/);
});

test("API dữ liệu bệnh nhân bắt buộc đăng nhập", async () => {
  for (const path of ["/api/my/latest", "/api/my/history", "/api/my/alerts", "/api/me"]) {
    assert.equal((await request(ctx.app).get(path)).status, 401, path);
  }
  // endpoint công khai cũ đã bị gỡ
  assert.equal((await request(ctx.app).get("/api/history?patient_id=01")).status, 404);
});

test("không thể tự đăng ký quyền admin", async () => {
  const r = await request(ctx.app).post("/api/auth/register").send({ email: "a@x.vn", password: PASS, full_name: "A", role: "admin" });
  assert.equal(r.status, 400);
  assert.equal(r.body.error, "INVALID_ROLE");
});

test("đăng ký -> đăng nhập -> sai mật khẩu", async () => {
  await seed();
  const ok = await request(ctx.app).post("/api/auth/login").send({ email: "BN@x.vn", password: PASS });
  assert.equal(ok.status, 200);
  assert.ok(ok.body.token);
  const bad = await request(ctx.app).post("/api/auth/login").send({ email: "bn@x.vn", password: "wrong-pass" });
  assert.equal(bad.status, 401);
});

test("bệnh nhân khác không xem được dữ liệu của nhau", async () => {
  const { hospitalId, patientId } = await seed();
  const other = await request(ctx.app).post("/api/auth/register").send({ email: "bn2@x.vn", password: PASS, full_name: "BN B", role: "patient", hospital_id: hospitalId });
  const r = await request(ctx.app).get(`/api/my/latest?patient_id=${patientId}`).set("Authorization", `Bearer ${other.body.token}`);
  assert.equal(r.status, 403);
});

test("luồng đầy đủ: gán thiết bị -> MQTT -> app đọc số đo mới nhất", async () => {
  const { patient } = await seed();
  const auth = { Authorization: `Bearer ${patient.token}` };
  assert.equal((await request(ctx.app).post("/api/devices/claim-current").set(auth).send({ device_id: "COPD_01" })).status, 200);

  const ingest = createIngestor({ repo: ctx.repo, metrics: ctx.metrics, config: ctx.config, logger: ctx.silent });
  const out = await ingest(Buffer.from(JSON.stringify({ device: "COPD_01", ready: 1, rr: 20, hr: 95, spo2: 89, temp: 37.5, alert_level: 2, message: "SPO2 THAP" })));
  assert.equal(out.result, "saved");

  const latest = await request(ctx.app).get("/api/my/latest").set(auth);
  assert.equal(latest.status, 200);
  assert.equal(latest.body.spo2, 89);
  const alerts = await request(ctx.app).get("/api/my/alerts").set(auth);
  assert.equal(alerts.body[0].alert_type, "SpO2");
});

test("thiết bị chưa gán thì không ghi dữ liệu vào bệnh nhân nào", async () => {
  await seed();
  const ingest = createIngestor({ repo: ctx.repo, metrics: ctx.metrics, config: ctx.config, logger: ctx.silent });
  const out = await ingest(Buffer.from(JSON.stringify({ device: "COPD_99", rr: 18 })));
  assert.equal(out.result, "unassigned_device");
  assert.equal(ctx.repo.db.sensors.length, 0);
});

test("bệnh viện chỉ cập nhật được lịch hẹn của mình", async () => {
  const { patient } = await seed();
  const appt = await request(ctx.app).post("/api/my/appointments").set("Authorization", `Bearer ${patient.token}`)
    .send({ appointment_date: "2027-01-10", appointment_time: "08:00" });
  assert.equal(appt.status, 200);
  const otherHospital = await request(ctx.app).post("/api/auth/register").send({ email: "bv2@x.vn", password: PASS, full_name: "BV B", role: "hospital" });
  const r = await request(ctx.app).patch(`/api/hospital/appointments/${appt.body.appointment.appointment_id}/status`)
    .set("Authorization", `Bearer ${otherHospital.body.token}`).send({ status: "confirmed" });
  assert.equal(r.status, 404);
});
