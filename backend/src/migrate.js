// Chạy các file migrations/*.sql theo thứ tự, ghi nhận vào bảng schema_migrations.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createPool } from "./db.js";

const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "migrations");

export async function migrate(pool, log = console.log) {
  // Advisory lock: nhiều replica/initContainer khởi động cùng lúc thì chỉ 1 tiến trình chạy migration.
  const lockClient = await pool.connect();
  try {
    await lockClient.query("SELECT pg_advisory_lock(727001)");
    await lockClient.query("CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())");
    const files = fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort();
    for (const file of files) {
      const { rowCount } = await lockClient.query("SELECT 1 FROM schema_migrations WHERE name=$1", [file]);
      if (rowCount) continue;
      try {
        await lockClient.query("BEGIN");
        await lockClient.query(fs.readFileSync(path.join(dir, file), "utf8"));
        await lockClient.query("INSERT INTO schema_migrations(name) VALUES ($1)", [file]);
        await lockClient.query("COMMIT");
        log(`Đã áp dụng migration: ${file}`);
      } catch (err) {
        await lockClient.query("ROLLBACK");
        throw new Error(`${file}: ${err.message}`, { cause: err });
      }
    }
    log("Migration hoàn tất");
  } finally {
    await lockClient.query("SELECT pg_advisory_unlock(727001)").catch(() => {});
    lockClient.release();
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  if (!process.env.DATABASE_URL) { console.error("Thiếu DATABASE_URL"); process.exit(1); }
  const pool = createPool(process.env.DATABASE_URL);
  migrate(pool).then(() => pool.end()).catch((e) => { console.error("Migration lỗi:", e.message); process.exit(1); });
}
