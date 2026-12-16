// Tạo dữ liệu demo qua chính API (không ghi thẳng DB) -> đồng thời là smoke test luồng đăng ký.
// Dùng: API_URL=http://localhost:8080 DEMO_PASSWORD=... node src/seed.js
const API = process.env.API_URL || "http://localhost:3000";
const PASSWORD = process.env.DEMO_PASSWORD;
if (!PASSWORD || PASSWORD.length < 8) {
  console.error("Cần DEMO_PASSWORD (>= 8 ký tự)");
  process.exit(1);
}

async function call(method, path, body, token) {
  const res = await fetch(`${API}${path}`, {
    method,
    headers: { "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

async function registerOrLogin(body) {
  const reg = await call("POST", "/api/auth/register", body);
  if (reg.status === 201) return reg.data;
  if (reg.status !== 409) throw new Error(`Đăng ký ${body.email} lỗi: ${reg.status} ${JSON.stringify(reg.data)}`);
  const login = await call("POST", "/api/auth/login", { email: body.email, password: body.password });
  if (login.status !== 200) throw new Error(`Đăng nhập ${body.email} lỗi: ${login.status}`);
  return login.data;
}

const hospital = await registerOrLogin({ email: "hospital@demo.local", password: PASSWORD, full_name: "Bệnh viện Demo", role: "hospital", hospital_name: "Bệnh viện Demo COPD" });
const hospitalId = hospital.user.hospital_id;
const patient = await registerOrLogin({ email: "patient@demo.local", password: PASSWORD, full_name: "Bệnh nhân Demo", role: "patient", hospital_id: hospitalId, age: 65 });
const patientId = patient.user.patient_id;
await registerOrLogin({ email: "family@demo.local", password: PASSWORD, full_name: "Người nhà Demo", role: "family", hospital_id: hospitalId, patient_id: patientId });
const claim = await call("POST", "/api/devices/claim-current", { device_id: "COPD_01" }, patient.token);
if (claim.status !== 200) throw new Error(`Gán thiết bị lỗi: ${claim.status} ${JSON.stringify(claim.data)}`);

console.log(JSON.stringify({ hospital_id: hospitalId, patient_id: patientId, device: "COPD_01", accounts: ["hospital@demo.local", "patient@demo.local", "family@demo.local"] }));
