// Quy tắc phân quyền dùng chung.

export function defaultPatientId(user) {
  if (user?.role === "patient") return user.patient_id;
  return user?.allowed_patients?.[0] || null;
}

export function canAccessPatient(user, patientId) {
  if (!user || !patientId) return false;
  if (user.role === "admin") return true;
  return Array.isArray(user.allowed_patients) && user.allowed_patients.includes(String(patientId));
}

export async function allowedPatientsFor(repo, user) {
  if (!user) return [];
  if (user.role === "admin") return repo.allPatientIds();
  if (user.role === "hospital") return user.hospital_id ? repo.patientIdsForHospital(user.hospital_id) : [];
  if (Array.isArray(user.allowed_patients) && user.allowed_patients.length) return user.allowed_patients.map(String);
  return user.patient_id ? [String(user.patient_id)] : [];
}

export async function buildSafeUser(repo, dbUser) {
  const base = {
    user_id: dbUser.user_id,
    email: dbUser.email,
    full_name: dbUser.full_name,
    phone: dbUser.phone || "",
    role: dbUser.role,
    patient_id: dbUser.patient_id || null,
    hospital_id: dbUser.hospital_id || null,
    allowed_patients: (dbUser.allowed_patients || []).map(String),
  };
  base.allowed_patients = await allowedPatientsFor(repo, base);
  return base;
}
