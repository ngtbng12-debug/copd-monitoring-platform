import pg from "pg";

// date -> chuỗi 'YYYY-MM-DD' (app Flutter so sánh theo chuỗi), bigint -> number
pg.types.setTypeParser(1082, (v) => v);
pg.types.setTypeParser(20, (v) => parseInt(v, 10));

export function createPool(connectionString) {
  return new pg.Pool({ connectionString, max: 10, idleTimeoutMillis: 30_000 });
}
