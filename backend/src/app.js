import crypto from "node:crypto";
import express from "express";
import cors from "cors";
import helmet from "helmet";
import rateLimit from "express-rate-limit";
import { hashPassword, verifyPassword, signToken, verifyToken } from "./security.js";
import { normalizeSensorRow, toNumber } from "./sensor.js";
import { allowedPatientsFor, buildSafeUser, canAccessPatient, defaultPatientId } from "./access.js";

const REGISTERABLE_ROLES = ["patient", "family", "hospital"]; // admin KHÔNG được tự đăng ký
const APPOINTMENT_STATUSES = ["pending", "confirmed", "done", "cancelled"];
const DEVICE_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

const normalizeEmail = (email) => String(email || "").trim().toLowerCase();
const makeId = (prefix) => `${prefix}_${Date.now()}_${crypto.randomBytes(4).toString("hex")}`;
const clampLimit = (value, def, max) => Math.max(1, Math.min(toNumber(value, def) || def, max));

function dayRange(value) {
  const s = String(value || "").trim();
  if (!DATE_RE.test(s)) return null;
  const start = new Date(`${s}T00:00:00.000Z`);
  if (Number.isNaN(start.getTime())) return null;
  return { start: start.toISOString(), end: new Date(start.getTime() + 86_400_000).toISOString() };
}

// Bọc handler async để lỗi rơi vào error middleware thay vì làm treo request.
const wrap = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

export function createApp({ repo, config, metrics, mqttStatus = () => false, logger = console }) {
  const app = express();
  app.disable("x-powered-by");
  app.set("trust proxy", 1); // chạy sau Nginx / Ingress
  app.use(helmet());
  app.use(cors({ origin: config.corsOrigins.includes("*") ? "*" : config.corsOrigins }));
  app.use(express.json({ limit: "100kb" }));

  // Đo thời gian mọi request cho Prometheus
  app.use((req, res, next) => {
    const end = metrics.httpDuration.startTimer();
    res.on("finish", () => end({ method: req.method, route: req.route?.path || "unmatched", status: res.statusCode }));
    next();
  });

  if (config.rateLimit.enabled) {
    app.use("/api/", rateLimit({ windowMs: 60_000, limit: config.rateLimit.apiMax, standardHeaders: "draft-7", legacyHeaders: false }));
    app.use("/api/auth/", rateLimit({
      windowMs: 15 * 60_000, limit: config.rateLimit.authMax, standardHeaders: "draft-7", legacyHeaders: false,
      message: { error: "TOO_MANY_REQUESTS", message: "Thử lại sau ít phút" },
    }));
  }

  const logActivity = async (user, action, details = {}, patientId = null) => {
    try {
      await repo.logActivity({
        user_id: user?.user_id || null, email: user?.email || null, role: user?.role || null,
        hospital_id: user?.hospital_id || null, patient_id: patientId || user?.patient_id || null, action, details,
      });
    } catch (err) {
      logger.error?.(`Lỗi ghi activity log: ${err.message}`);
    }
  };

  const issueToken = (safeUser) =>
    signToken({ user_id: safeUser.user_id, email: safeUser.email, role: safeUser.role }, config);

  // Luôn lấy quyền mới nhất từ DB; token chỉ chứng minh danh tính.
  const requireAuth = wrap(async (req, res, next) => {
    const token = String(req.headers.authorization || "").replace(/^Bearer\s+/i, "").trim();
    const claims = verifyToken(token, config);
    if (!claims?.user_id) return res.status(401).json({ error: "UNAUTHORIZED", message: "Bạn chưa đăng nhập hoặc token không hợp lệ" });
    const dbUser = await repo.findUserById(claims.user_id);
    if (!dbUser) return res.status(401).json({ error: "UNAUTHORIZED", message: "Tài khoản không còn hoạt động" });
    req.user = await buildSafeUser(repo, dbUser);
    next();
  });

  const requireRole = (...roles) => (req, res, next) =>
    roles.includes(req.user.role) ? next() : res.status(403).json({ error: "FORBIDDEN", message: "Bạn không có quyền thực hiện thao tác này" });

  const patientParam = (req, source = "query") =>
    String(req[source]?.patient_id || defaultPatientId(req.user) || "").trim();

  const forbidden = (res, message = "Bạn không có quyền truy cập bệnh nhân này") =>
    res.status(403).json({ error: "FORBIDDEN", message });

  async function sensorRows(patientId, limit, range = null) {
    const createdAt = await repo.patientCreatedAt(patientId);
    return repo.sensorRows(patientId, limit, createdAt, range);
  }

  // ---------------- System ----------------
  app.get("/", (_req, res) => res.json({ status: "OK", name: "COPD Monitor Backend", version: process.env.APP_VERSION || "dev" }));

  // Liveness: process còn sống. Không phụ thuộc DB để K8s không restart oan khi DB chậm.
  app.get("/health", (_req, res) => res.json({
    status: "OK", version: process.env.APP_VERSION || "dev", mqtt_connected: mqttStatus(), mqtt_topic: config.mqtt.topic, time: new Date().toISOString(),
  }));

  // Readiness: chỉ nhận traffic khi DB truy cập được.
  app.get("/ready", wrap(async (_req, res) => {
    try {
      await repo.ping();
      res.json({ status: "READY", database: "up", mqtt_connected: mqttStatus() });
    } catch (err) {
      res.status(503).json({ status: "NOT_READY", database: "down", error: err.message });
    }
  }));

  app.get("/metrics", wrap(async (_req, res) => {
    metrics.mqttConnected.set(mqttStatus() ? 1 : 0);
    res.set("Content-Type", metrics.registry.contentType);
    res.end(await metrics.registry.metrics());
  }));

  // ---------------- Auth ----------------
  app.get("/api/hospitals", wrap(async (_req, res) => res.json(await repo.listHospitals())));

  app.post("/api/auth/register", wrap(async (req, res) => {
    const body = req.body || {};
    const email = normalizeEmail(body.email);
    const password = String(body.password || "");
    const fullName = String(body.full_name || "").trim();
    const phone = String(body.phone || "").trim();
    const role = String(body.role || "patient").trim();

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || password.length < 8 || !fullName) {
      return res.status(400).json({ error: "MISSING_FIELDS", message: "Cần họ tên, email hợp lệ và mật khẩu tối thiểu 8 ký tự" });
    }
    if (!REGISTERABLE_ROLES.includes(role)) return res.status(400).json({ error: "INVALID_ROLE", message: "Vai trò không hợp lệ" });
    if (await repo.emailExists(email)) return res.status(409).json({ error: "EMAIL_EXISTS", message: "Email này đã được đăng ký" });

    let hospitalId = body.hospital_id ? String(body.hospital_id).trim() : null;
    let patientId = body.patient_id ? String(body.patient_id).trim() : null;
    const dateOfBirth = body.date_of_birth ? String(body.date_of_birth).trim() : null;
    const age = body.age !== undefined && body.age !== null && String(body.age).trim() !== "" ? toNumber(body.age, null) : null;
    let allowedPatients = [];

    if (role === "hospital") {
      hospitalId = `H${Date.now().toString().slice(-7)}`;
      await repo.createHospital({
        hospital_id: hospitalId, hospital_name: String(body.hospital_name || fullName).trim(),
        address: String(body.address || "Tư vấn online"), phone, email,
      });
    }
    if (["patient", "family"].includes(role) && !hospitalId) {
      return res.status(400).json({ error: "MISSING_HOSPITAL", message: "Cần chọn bệnh viện đã đăng ký trên hệ thống" });
    }
    if (role === "patient") {
      patientId = await repo.nextPatientId();
      allowedPatients = [patientId];
      await repo.createPatient({
        patient_id: patientId, full_name: fullName, phone, hospital_id: hospitalId,
        date_of_birth: dateOfBirth, age, diagnosis: "COPD cần theo dõi hô hấp",
      });
      await repo.linkHospitalPatient(hospitalId, patientId);
    }
    if (role === "family") {
      if (!patientId) return res.status(400).json({ error: "MISSING_PATIENT_ID", message: "Người nhà cần nhập mã bệnh nhân cần theo dõi" });
      if (!(await repo.isPatientLinked(hospitalId, patientId))) {
        return res.status(404).json({ error: "PATIENT_NOT_FOUND_IN_HOSPITAL", message: "Không tìm thấy mã bệnh nhân này trong bệnh viện đã chọn" });
      }
      allowedPatients = [patientId];
    }

    const dbUser = await repo.createUser({
      user_id: makeId("U"), email, password_hash: hashPassword(password), full_name: fullName, phone, role,
      date_of_birth: role === "patient" ? dateOfBirth : null, age: role === "patient" ? age : null,
      patient_id: patientId, hospital_id: hospitalId, allowed_patients: allowedPatients,
    });
    const safeUser = await buildSafeUser(repo, dbUser);
    await logActivity(safeUser, "REGISTER", { role, hospital_id: hospitalId }, patientId);
    res.status(201).json({ token: issueToken(safeUser), user: safeUser, message: "Đăng ký thành công" });
  }));

  app.post("/api/auth/login", wrap(async (req, res) => {
    const email = normalizeEmail(req.body?.email);
    const password = String(req.body?.password || "");
    const dbUser = email ? await repo.findUserByEmail(email) : null;
    if (!dbUser || !verifyPassword(dbUser.password_hash, password)) {
      metrics.authFailures.inc();
      return res.status(401).json({ error: "LOGIN_FAILED", message: "Email hoặc mật khẩu không đúng" });
    }
    const safeUser = await buildSafeUser(repo, dbUser);
    await logActivity(safeUser, "LOGIN", {}, safeUser.patient_id);
    res.json({ token: issueToken(safeUser), user: safeUser });
  }));

  app.get("/api/me", requireAuth, (req, res) => res.json({ user: req.user }));

  // ---------------- Patients / vitals ----------------
  app.get("/api/my/patients", requireAuth, wrap(async (req, res) => {
    const allowed = await allowedPatientsFor(repo, req.user);
    res.json(allowed.length ? await repo.getPatients(allowed) : []);
  }));

  app.get("/api/my/latest", requireAuth, wrap(async (req, res) => {
    const patientId = patientParam(req);
    if (!canAccessPatient(req.user, patientId)) return forbidden(res);
    const rows = await sensorRows(patientId, 1);
    res.json(rows.length ? normalizeSensorRow(rows[0]) : null);
  }));

  app.get("/api/my/history", requireAuth, wrap(async (req, res) => {
    const patientId = patientParam(req);
    if (!canAccessPatient(req.user, patientId)) return forbidden(res);
    const rows = await sensorRows(patientId, clampLimit(req.query.limit, 80, 500), dayRange(req.query.date));
    if (String(req.query.track || "") === "1") {
      await logActivity(req.user, "VIEW_MEASUREMENT_HISTORY", { date: req.query.date || "latest", count: rows.length }, patientId);
    }
    res.json(rows);
  }));

  app.get("/api/my/alerts", requireAuth, wrap(async (req, res) => {
    const patientId = patientParam(req);
    if (!canAccessPatient(req.user, patientId)) return forbidden(res);
    res.json(await repo.listAlerts(patientId, clampLimit(req.query.limit, 50, 200)));
  }));

  app.post("/api/my/sos", requireAuth, wrap(async (req, res) => {
    const patientId = patientParam(req, "body");
    if (!canAccessPatient(req.user, patientId)) return forbidden(res);
    const message = String(req.body?.message || "SOS khẩn cấp từ ứng dụng COPD Care").slice(0, 500);
    const alert = await repo.insertAlert({
      patient_id: patientId, device_id: "MOBILE_APP", alert_level: 3, alert_type: "SOS_APP", alert_value: 1, threshold_value: 1, message,
    });
    metrics.alertsCreated.inc({ type: "SOS_APP" });
    await logActivity(req.user, "SOS", { alert_id: alert.id }, patientId);
    res.json({ success: true, alert });
  }));

  app.get("/api/my/activity", requireAuth, wrap(async (req, res) => {
    const limit = clampLimit(req.query.limit, 50, 100);
    const { role, user_id, hospital_id } = req.user;
    const filter = role === "admin" ? {} : role === "hospital" ? { hospital_id: hospital_id || "__none__" } : { user_id };
    res.json(await repo.listActivity(filter, limit));
  }));

  // ---------------- Devices ----------------
  app.get("/api/devices", requireAuth, requireRole("hospital", "admin"), wrap(async (_req, res) => res.json(await repo.listDevices())));

  async function assignDevice(req, res, action) {
    const deviceId = String(req.body?.device_id || "COPD_01").trim();
    const patientId = patientParam(req, "body");
    if (!DEVICE_ID_RE.test(deviceId)) return res.status(400).json({ error: "INVALID_DEVICE_ID", message: "Mã thiết bị không hợp lệ" });
    if (!patientId) return res.status(400).json({ error: "MISSING_PATIENT_ID", message: "Thiếu mã bệnh nhân" });
    if (!canAccessPatient(req.user, patientId)) return forbidden(res, "Bạn không có quyền gắn thiết bị cho bệnh nhân này");
    const patient = await repo.getPatient(patientId);
    if (!patient) return res.status(404).json({ error: "PATIENT_NOT_FOUND", message: "Không tìm thấy bệnh nhân" });
    const device = await repo.assignDevice(deviceId, patientId, deviceId === "COPD_01" ? "ESP32-S3 COPD Monitor" : "COPD Care Device");
    await logActivity(req.user, action, { device_id: deviceId }, patientId);
    res.json({ success: true, message: `Thiết bị ${deviceId} đang gửi dữ liệu cho bệnh nhân ${patientId}`, patient_id: patientId, device });
  }

  app.post("/api/devices/assign", requireAuth, requireRole("hospital", "admin"), wrap((req, res) => assignDevice(req, res, "ASSIGN_DEVICE")));
  app.post("/api/devices/claim-current", requireAuth, wrap((req, res) => assignDevice(req, res, "CLAIM_CURRENT_DEVICE")));

  app.post("/api/devices/release-current", requireAuth, wrap(async (req, res) => {
    const deviceId = String(req.body?.device_id || "COPD_01").trim();
    const patientId = patientParam(req, "body");
    if (!DEVICE_ID_RE.test(deviceId)) return res.status(400).json({ error: "INVALID_DEVICE_ID", message: "Mã thiết bị không hợp lệ" });
    if (!patientId || !canAccessPatient(req.user, patientId)) return forbidden(res);
    const device = await repo.releaseDevice(deviceId, patientId);
    await logActivity(req.user, "RELEASE_CURRENT_DEVICE", { device_id: deviceId }, patientId);
    res.json({ success: true, message: `Đã ngừng lưu dữ liệu mới từ ${deviceId} cho tài khoản này`, device });
  }));

  // ---------------- Appointments ----------------
  app.post("/api/my/appointments", requireAuth, wrap(async (req, res) => {
    const body = req.body || {};
    const patientId = patientParam(req, "body");
    if (!canAccessPatient(req.user, patientId)) return forbidden(res);
    const date = String(body.appointment_date || "").trim();
    const time = String(body.appointment_time || "").trim();
    if (!dayRange(date) || !time) return res.status(400).json({ error: "MISSING_FIELDS", message: "Thiếu ngày (YYYY-MM-DD) hoặc khung giờ khám" });

    const patient = await repo.getPatient(patientId);
    // Lịch luôn đặt vào bệnh viện của bệnh nhân, không tin hospital_id từ client.
    const hospitalId = patient?.hospital_id || req.user.hospital_id;
    if (!hospitalId) return res.status(400).json({ error: "MISSING_HOSPITAL", message: "Không xác định được bệnh viện của bệnh nhân" });

    let appointment;
    try {
      appointment = await repo.createAppointment({
        hospital_id: hospitalId, patient_id: patientId,
        patient_name: patient?.full_name || req.user.full_name || patientId,
        requester_user_id: req.user.user_id, requester_name: req.user.full_name, requester_role: req.user.role,
        appointment_date: date, appointment_time: time, reason: String(body.reason || "Tái khám COPD định kỳ").slice(0, 500),
      });
    } catch (err) {
      if (err.code === "23505") return res.status(409).json({ error: "QUEUE_CONFLICT", message: "Khung giờ vừa có người đặt, vui lòng thử lại" });
      throw err;
    }
    await logActivity(req.user, "CREATE_APPOINTMENT", { appointment_id: appointment.appointment_id, date, time }, patientId);
    res.json({ success: true, appointment, message: `Đã đặt lịch. Số thứ tự trong khung ${time} là ${appointment.queue_number}` });
  }));

  app.get("/api/my/appointments", requireAuth, wrap(async (req, res) => {
    const patientId = patientParam(req);
    if (!canAccessPatient(req.user, patientId)) return forbidden(res);
    res.json(await repo.listPatientAppointments(patientId));
  }));

  app.get("/api/hospital/appointments", requireAuth, requireRole("hospital", "admin"), wrap(async (req, res) => {
    const hospitalId = req.user.role === "admin" ? null : req.user.hospital_id || "__none__";
    const status = String(req.query.status || "").trim() || null;
    res.json(await repo.listHospitalAppointments(hospitalId, status));
  }));

  app.patch("/api/hospital/appointments/:id/status", requireAuth, requireRole("hospital", "admin"), wrap(async (req, res) => {
    const status = String(req.body?.status || "").trim();
    if (!APPOINTMENT_STATUSES.includes(status)) return res.status(400).json({ error: "INVALID_STATUS", message: "Trạng thái không hợp lệ" });
    if (!/^\d+$/.test(req.params.id)) return res.status(400).json({ error: "INVALID_ID", message: "Mã lịch hẹn không hợp lệ" });
    // Bệnh viện chỉ sửa được lịch của chính mình (bản gốc cho sửa mọi lịch).
    const hospitalScope = req.user.role === "admin" ? null : req.user.hospital_id || "__none__";
    const appointment = await repo.updateAppointmentStatus(Number(req.params.id), status, hospitalScope);
    if (!appointment) return res.status(404).json({ error: "NOT_FOUND", message: "Không tìm thấy lịch hẹn thuộc bệnh viện của bạn" });
    await logActivity(req.user, "UPDATE_APPOINTMENT_STATUS", { appointment_id: appointment.appointment_id, status }, appointment.patient_id);
    res.json({ success: true, appointment });
  }));

  // ---------------- Errors ----------------
  app.use((_req, res) => res.status(404).json({ error: "NOT_FOUND" }));
  app.use((err, _req, res, _next) => {
    if (err.type === "entity.parse.failed") return res.status(400).json({ error: "INVALID_JSON" });
    logger.error?.(err);
    res.status(500).json({ error: "INTERNAL_ERROR", message: "Lỗi máy chủ" }); // không lộ chi tiết lỗi DB ra ngoài
  });

  return app;
}
