// Log JSON 1 dòng/1 sự kiện -> dễ gom bằng Loki/ELK, không cần thêm thư viện.
const write = (level, msg) => {
  const message = msg instanceof Error ? msg.stack : String(msg);
  const line = JSON.stringify({ time: new Date().toISOString(), level, msg: message });
  (level === "error" ? process.stderr : process.stdout).write(line + "\n");
};
export const logger = {
  info: (m) => write("info", m),
  warn: (m) => write("warn", m),
  error: (m) => write("error", m),
};
