// Repo giả lập trong bộ nhớ, cùng interface với src/repo.js, để test API không cần Postgres.
export function createFakeRepo() {
  const db = { hospitals: [], users: [], patients: [], links: [], devices: [], sensors: [], alerts: [], appts: [], activity: [] };
  let seq = 0, id = 0;
  const now = () => new Date();
  return {
    db,
    ping: async () => true,
    listHospitals: async () => db.hospitals.filter((h) => h.active),
    createHospital: async (h) => db.hospitals.push({ active: true, ...h }),
    findUserByEmail: async (e) => db.users.find((u) => u.email === e && u.active) || null,
    emailExists: async (e) => db.users.some((u) => u.email === e),
    findUserById: async (i) => db.users.find((u) => u.user_id === i && u.active) || null,
    createUser: async (u) => { const row = { active: true, created_at: now(), ...u }; db.users.push(row); return row; },
    nextPatientId: async () => String(++seq).padStart(2, "0"),
    createPatient: async (p) => db.patients.push({ created_at: new Date(0), ...p }),
    linkHospitalPatient: async (h, p) => db.links.push({ hospital_id: h, patient_id: p, status: "active" }),
    isPatientLinked: async (h, p) => db.links.some((l) => l.hospital_id === h && l.patient_id === p),
    patientIdsForHospital: async (h) => db.links.filter((l) => l.hospital_id === h).map((l) => l.patient_id),
    allPatientIds: async () => db.patients.map((p) => p.patient_id),
    getPatient: async (i) => db.patients.find((p) => p.patient_id === i) || null,
    getPatients: async (ids) => db.patients.filter((p) => ids.includes(p.patient_id)),
    patientCreatedAt: async (i) => db.patients.find((p) => p.patient_id === i)?.created_at || null,
    listDevices: async () => db.devices,
    getDevice: async (i) => db.devices.find((d) => d.device_id === i) || null,
    assignDevice: async (device_id, patient_id, device_name) => {
      const d = db.devices.find((x) => x.device_id === device_id);
      const row = { device_id, patient_id, device_name, active: true, online: true };
      if (d) Object.assign(d, row); else db.devices.push(row);
      return row;
    },
    releaseDevice: async (i, p) => { const d = db.devices.find((x) => x.device_id === i && (!p || x.patient_id === p)); if (d) d.active = false; return d || null; },
    touchDevice: async (i, n) => { if (!db.devices.find((d) => d.device_id === i)) db.devices.push({ device_id: i, device_name: n, active: false }); },
    markDeviceSeen: async () => {},
    insertSensor: async (r) => db.sensors.push({ id: ++id, timestamp: now(), ...r }),
    sensorRows: async (p, limit) => db.sensors.filter((s) => s.patient_id === p).reverse().slice(0, limit),
    listAlerts: async (p, limit) => db.alerts.filter((a) => a.patient_id === p).slice(0, limit),
    insertAlert: async (a) => { const row = { id: ++id, timestamp: now(), ...a }; db.alerts.push(row); return row; },
    alertExists: async (a) => db.alerts.some((x) => x.patient_id === a.patient_id && x.alert_type === a.alert_type && x.message === a.message),
    createAppointment: async (a) => {
      const q = db.appts.filter((x) => x.hospital_id === a.hospital_id && x.appointment_date === a.appointment_date && x.appointment_time === a.appointment_time).length;
      const row = { appointment_id: ++id, status: "pending", queue_number: q + 1, ...a };
      db.appts.push(row);
      return row;
    },
    listPatientAppointments: async (p) => db.appts.filter((a) => a.patient_id === p),
    listHospitalAppointments: async (h, s) => db.appts.filter((a) => (!h || a.hospital_id === h) && (!s || a.status === s)),
    updateAppointmentStatus: async (i, s, h) => { const a = db.appts.find((x) => x.appointment_id === i && (!h || x.hospital_id === h)); if (a) a.status = s; return a || null; },
    logActivity: async (l) => db.activity.push(l),
    listActivity: async () => db.activity,
  };
}
