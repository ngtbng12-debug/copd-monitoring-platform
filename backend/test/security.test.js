import { test } from "node:test";
import assert from "node:assert/strict";
import { hashPassword, verifyPassword, signToken, verifyToken } from "../src/security.js";
import { loadConfig } from "../src/config.js";
import { testEnv } from "./helpers/setup.js";

const config = loadConfig(testEnv);

test("scrypt hash: đúng mật khẩu mới pass, mỗi lần hash khác nhau (salt)", () => {
  const h1 = hashPassword("matkhau123");
  const h2 = hashPassword("matkhau123");
  assert.notEqual(h1, h2);
  assert.ok(h1.startsWith("scrypt$"));
  assert.equal(verifyPassword(h1, "matkhau123"), true);
  assert.equal(verifyPassword(h1, "sai"), false);
  assert.equal(verifyPassword("rác", "matkhau123"), false);
});

test("JWT: token bị sửa hoặc ký bằng secret khác bị từ chối", () => {
  const token = signToken({ user_id: "U1" }, config);
  assert.equal(verifyToken(token, config).user_id, "U1");
  const [h, , s] = token.split(".");
  const forged = `${h}.${Buffer.from(JSON.stringify({ user_id: "ADMIN" })).toString("base64url")}.${s}`;
  assert.equal(verifyToken(forged, config), null);
  const other = signToken({ user_id: "U1" }, { ...config, jwtSecret: "x".repeat(40) });
  assert.equal(verifyToken(other, config), null);
});

test("config: thiếu JWT_SECRET hoặc quá ngắn thì không khởi động", () => {
  assert.throws(() => loadConfig({ DATABASE_URL: "x" }), /JWT_SECRET/);
  assert.throws(() => loadConfig({ DATABASE_URL: "x", JWT_SECRET: "short" }), /32/);
});
