-- Schema khởi tạo, suy ra từ code backend gốc (Supabase). Idempotent.

CREATE SEQUENCE IF NOT EXISTS patient_id_seq START 1;

CREATE TABLE IF NOT EXISTS hospitals (
  hospital_id   text PRIMARY KEY,
  hospital_name text NOT NULL,
  address       text,
  phone         text,
  email         text,
  active        boolean NOT NULL DEFAULT true,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS patients (
  patient_id    text PRIMARY KEY,
  full_name     text NOT NULL,
  phone         text,
  hospital_id   text REFERENCES hospitals(hospital_id),
  date_of_birth text,
  age           integer,
  diagnosis     text,
  created_at    timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS hospital_patient_links (
  hospital_id text NOT NULL REFERENCES hospitals(hospital_id),
  patient_id  text NOT NULL REFERENCES patients(patient_id),
  status      text NOT NULL DEFAULT 'active',
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (hospital_id, patient_id)
);

CREATE TABLE IF NOT EXISTS app_users (
  user_id           text PRIMARY KEY,
  email             text NOT NULL UNIQUE,
  password_hash     text NOT NULL,
  full_name         text NOT NULL,
  phone             text,
  role              text NOT NULL CHECK (role IN ('patient','family','hospital','admin')),
  date_of_birth     text,
  age               integer,
  patient_id        text,
  hospital_id       text,
  allowed_patients  text[] NOT NULL DEFAULT '{}',
  active            boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS devices (
  device_id    text PRIMARY KEY,
  patient_id   text,
  device_name  text,
  active       boolean NOT NULL DEFAULT true,
  online       boolean NOT NULL DEFAULT false,
  last_seen_at timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS sensor_data (
  id             bigserial PRIMARY KEY,
  patient_id     text NOT NULL,
  device_id      text,
  "timestamp"    timestamptz NOT NULL DEFAULT now(),
  ready          boolean NOT NULL DEFAULT false,
  rr             double precision NOT NULL DEFAULT 0,
  hr             double precision NOT NULL DEFAULT 0,
  spo2           double precision NOT NULL DEFAULT 0,
  temperature    double precision NOT NULL DEFAULT 0,
  flex_raw       double precision NOT NULL DEFAULT 0,
  flex_filtered  double precision NOT NULL DEFAULT 0,
  flex_baseline  double precision NOT NULL DEFAULT 0,
  flex_delta     double precision NOT NULL DEFAULT 0,
  alert_level    integer NOT NULL DEFAULT 0,
  alert_message  text,
  raw_payload    jsonb
);
CREATE INDEX IF NOT EXISTS idx_sensor_patient_time ON sensor_data (patient_id, "timestamp" DESC);

CREATE TABLE IF NOT EXISTS alerts_log (
  id              bigserial PRIMARY KEY,
  patient_id      text NOT NULL,
  device_id       text,
  alert_level     integer NOT NULL DEFAULT 0,
  alert_type      text,
  alert_value     double precision,
  threshold_value double precision,
  message         text,
  "timestamp"     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_alerts_patient_time ON alerts_log (patient_id, "timestamp" DESC);

CREATE TABLE IF NOT EXISTS appointments (
  appointment_id    bigserial PRIMARY KEY,
  hospital_id       text NOT NULL,
  patient_id        text NOT NULL,
  patient_name      text,
  requester_user_id text,
  requester_name    text,
  requester_role    text,
  appointment_date  date NOT NULL,
  appointment_time  text NOT NULL,
  queue_number      integer NOT NULL,
  reason            text,
  status            text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','confirmed','done','cancelled')),
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (hospital_id, appointment_date, appointment_time, queue_number)
);
CREATE INDEX IF NOT EXISTS idx_appt_patient ON appointments (patient_id, appointment_date);

CREATE TABLE IF NOT EXISTS app_activity_logs (
  id          bigserial PRIMARY KEY,
  user_id     text,
  email       text,
  role        text,
  hospital_id text,
  patient_id  text,
  action      text NOT NULL,
  details     jsonb,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_activity_user ON app_activity_logs (user_id, created_at DESC);
