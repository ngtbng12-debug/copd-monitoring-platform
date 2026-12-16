// Tầng truy cập dữ liệu (PostgreSQL). Route chỉ gọi các hàm này nên có thể thay bằng fake khi test.

export function createRepo(pool) {
  const q = (text, params) => pool.query(text, params);
  const one = async (text, params) => (await q(text, params)).rows[0] || null;
  const many = async (text, params) => (await q(text, params)).rows;

  return {
    ping: async () => { await q("SELECT 1"); return true; },

    // --- hospitals / users / patients ---
    listHospitals: () => many("SELECT hospital_id,hospital_name,address,phone,email,active FROM hospitals WHERE active ORDER BY hospital_name"),
    createHospital: (h) => q(
      "INSERT INTO hospitals(hospital_id,hospital_name,address,phone,email) VALUES ($1,$2,$3,$4,$5)",
      [h.hospital_id, h.hospital_name, h.address, h.phone, h.email]),
    findUserByEmail: (email) => one("SELECT * FROM app_users WHERE email=$1 AND active", [email]),
    emailExists: async (email) => !!(await one("SELECT 1 FROM app_users WHERE email=$1", [email])),
    findUserById: (id) => one("SELECT * FROM app_users WHERE user_id=$1 AND active", [id]),
    createUser: (u) => one(
      `INSERT INTO app_users(user_id,email,password_hash,full_name,phone,role,date_of_birth,age,patient_id,hospital_id,allowed_patients)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING *`,
      [u.user_id, u.email, u.password_hash, u.full_name, u.phone, u.role, u.date_of_birth, u.age, u.patient_id, u.hospital_id, u.allowed_patients]),
    nextPatientId: async () => {
      const { n } = await one("SELECT nextval('patient_id_seq') AS n");
      const num = Number(n);
      return num < 100 ? String(num).padStart(2, "0") : String(num);
    },
    createPatient: (p) => q(
      `INSERT INTO patients(patient_id,full_name,phone,hospital_id,date_of_birth,age,diagnosis)
       VALUES ($1,$2,$3,$4,$5,$6,$7)`,
      [p.patient_id, p.full_name, p.phone, p.hospital_id, p.date_of_birth, p.age, p.diagnosis]),
    linkHospitalPatient: (hospitalId, patientId) => q(
      "INSERT INTO hospital_patient_links(hospital_id,patient_id) VALUES ($1,$2) ON CONFLICT DO NOTHING", [hospitalId, patientId]),
    isPatientLinked: async (hospitalId, patientId) =>
      !!(await one("SELECT 1 FROM hospital_patient_links WHERE hospital_id=$1 AND patient_id=$2 AND status='active'", [hospitalId, patientId])),
    patientIdsForHospital: async (hospitalId) =>
      (await many("SELECT patient_id FROM hospital_patient_links WHERE hospital_id=$1 AND status='active' LIMIT 1000", [hospitalId])).map((r) => r.patient_id),
    allPatientIds: async () => (await many("SELECT patient_id FROM patients ORDER BY patient_id LIMIT 1000")).map((r) => r.patient_id),
    getPatient: (id) => one("SELECT * FROM patients WHERE patient_id=$1", [id]),
    getPatients: (ids) => many("SELECT * FROM patients WHERE patient_id = ANY($1) ORDER BY patient_id", [ids]),
    patientCreatedAt: async (id) => (await one("SELECT created_at FROM patients WHERE patient_id=$1", [id]))?.created_at || null,

    // --- devices ---
    listDevices: () => many("SELECT * FROM devices ORDER BY device_id"),
    getDevice: (id) => one("SELECT * FROM devices WHERE device_id=$1", [id]),
    assignDevice: (deviceId, patientId, name) => one(
      `INSERT INTO devices(device_id,patient_id,device_name,active,online,last_seen_at)
       VALUES ($1,$2,$3,true,true,now())
       ON CONFLICT (device_id) DO UPDATE SET patient_id=$2, device_name=$3, active=true, online=true, last_seen_at=now(), updated_at=now()
       RETURNING *`, [deviceId, patientId, name]),
    releaseDevice: (deviceId, patientId) => one(
      `UPDATE devices SET active=false, online=false, updated_at=now()
       WHERE device_id=$1 AND ($2::text IS NULL OR patient_id=$2) RETURNING *`, [deviceId, patientId || null]),
    touchDevice: (deviceId, name) => q(
      `INSERT INTO devices(device_id,device_name,active,online,last_seen_at) VALUES ($1,$2,false,true,now())
       ON CONFLICT (device_id) DO UPDATE SET online=true, last_seen_at=now(), updated_at=now()`, [deviceId, name]),
    markDeviceSeen: (deviceId) => q("UPDATE devices SET online=true, last_seen_at=now(), updated_at=now() WHERE device_id=$1", [deviceId]),

    // --- sensor / alerts ---
    insertSensor: (r) => q(
      `INSERT INTO sensor_data(patient_id,device_id,ready,rr,hr,spo2,temperature,flex_raw,flex_filtered,flex_baseline,flex_delta,alert_level,alert_message,raw_payload)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
      [r.patient_id, r.device_id, r.ready, r.rr, r.hr, r.spo2, r.temperature, r.flex_raw, r.flex_filtered, r.flex_baseline, r.flex_delta, r.alert_level, r.alert_message, JSON.stringify(r.raw_payload)]),
    sensorRows: (patientId, limit, createdAt, range) => many(
      `SELECT * FROM sensor_data WHERE patient_id=$1
         AND ($3::timestamptz IS NULL OR "timestamp" >= $3)
         AND ($4::timestamptz IS NULL OR "timestamp" >= $4)
         AND ($5::timestamptz IS NULL OR "timestamp" < $5)
       ORDER BY "timestamp" DESC LIMIT $2`,
      [patientId, limit, createdAt || null, range?.start || null, range?.end || null]),
    listAlerts: (patientId, limit) => many('SELECT * FROM alerts_log WHERE patient_id=$1 ORDER BY "timestamp" DESC LIMIT $2', [patientId, limit]),
    insertAlert: (a) => one(
      `INSERT INTO alerts_log(patient_id,device_id,alert_level,alert_type,alert_value,threshold_value,message)
       VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING *`,
      [a.patient_id, a.device_id, a.alert_level, a.alert_type, a.alert_value, a.threshold_value, a.message]),
    alertExists: async (a) => !!(await one(
      "SELECT 1 FROM alerts_log WHERE patient_id=$1 AND device_id=$2 AND alert_type=$3 AND message=$4 LIMIT 1",
      [a.patient_id, a.device_id, a.alert_type, a.message])),

    // --- appointments ---
    createAppointment: (a) => one(
      `INSERT INTO appointments(hospital_id,patient_id,patient_name,requester_user_id,requester_name,requester_role,appointment_date,appointment_time,reason,queue_number)
       SELECT $1,$2,$3,$4,$5,$6,$7,$8,$9, COALESCE(MAX(queue_number),0)+1
         FROM appointments WHERE hospital_id=$1 AND appointment_date=$7 AND appointment_time=$8
       RETURNING *`,
      [a.hospital_id, a.patient_id, a.patient_name, a.requester_user_id, a.requester_name, a.requester_role, a.appointment_date, a.appointment_time, a.reason]),
    listPatientAppointments: (patientId) => many(
      "SELECT * FROM appointments WHERE patient_id=$1 ORDER BY appointment_date, appointment_time, queue_number LIMIT 100", [patientId]),
    listHospitalAppointments: (hospitalId, status) => many(
      `SELECT * FROM appointments WHERE ($1::text IS NULL OR hospital_id=$1) AND ($2::text IS NULL OR status=$2)
       ORDER BY appointment_date, appointment_time, queue_number LIMIT 300`, [hospitalId || null, status || null]),
    updateAppointmentStatus: (id, status, hospitalId) => one(
      `UPDATE appointments SET status=$2, updated_at=now()
       WHERE appointment_id=$1 AND ($3::text IS NULL OR hospital_id=$3) RETURNING *`, [id, status, hospitalId || null]),

    // --- activity ---
    logActivity: (l) => q(
      "INSERT INTO app_activity_logs(user_id,email,role,hospital_id,patient_id,action,details) VALUES ($1,$2,$3,$4,$5,$6,$7)",
      [l.user_id, l.email, l.role, l.hospital_id, l.patient_id, l.action, JSON.stringify(l.details || {})]),
    listActivity: (filter, limit) => many(
      `SELECT * FROM app_activity_logs WHERE ($1::text IS NULL OR user_id=$1) AND ($2::text IS NULL OR hospital_id=$2)
       ORDER BY created_at DESC LIMIT $3`, [filter.user_id || null, filter.hospital_id || null, limit]),
  };
}
