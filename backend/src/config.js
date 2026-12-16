// Toàn bộ cấu hình đọc từ biến môi trường (12-factor). Không có secret mặc định.
function required(name, env) {
  const v = env[name];
  if (!v) throw new Error(`Thiếu biến môi trường bắt buộc: ${name}`);
  return v;
}

export function loadConfig(env = process.env) {
  const jwtSecret = required("JWT_SECRET", env);
  if (jwtSecret.length < 32) throw new Error("JWT_SECRET phải dài tối thiểu 32 ký tự");

  return {
    env: env.NODE_ENV || "development",
    port: Number(env.PORT || 3000),
    databaseUrl: required("DATABASE_URL", env),
    jwtSecret,
    jwtExpiresIn: env.JWT_EXPIRES_IN || "7d",
    corsOrigins: (env.CORS_ORIGINS || "*").split(",").map((s) => s.trim()).filter(Boolean),
    rateLimit: {
      enabled: env.RATE_LIMIT_ENABLED !== "false",
      authMax: Number(env.RATE_LIMIT_AUTH_MAX || 20), // lần / 15 phút / IP
      apiMax: Number(env.RATE_LIMIT_API_MAX || 600), // lần / phút / IP
    },
    mqtt: {
      url: env.MQTT_URL || "mqtt://localhost:1883",
      username: env.MQTT_USERNAME || undefined,
      password: env.MQTT_PASSWORD || undefined,
      topic: env.MQTT_TOPIC || "copd/+/data",
      // Khi chạy nhiều replica: đặt MQTT_SHARED_GROUP để broker chia tải, tránh xử lý trùng bản tin.
      sharedGroup: env.MQTT_SHARED_GROUP || "",
      enabled: env.MQTT_ENABLED !== "false",
    },
    defaultPatientId: env.DEFAULT_PATIENT_ID || "",
  };
}
