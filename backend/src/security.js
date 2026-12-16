import crypto from "node:crypto";
import jwt from "jsonwebtoken";

const SCRYPT = { N: 16384, r: 8, p: 1, keylen: 64 };

// Mật khẩu: scrypt + salt ngẫu nhiên (thay cho SHA-256 một vòng của bản gốc).
export function hashPassword(password) {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(password, salt, SCRYPT.keylen, { N: SCRYPT.N, r: SCRYPT.r, p: SCRYPT.p });
  return `scrypt$${SCRYPT.N}$${salt.toString("hex")}$${hash.toString("hex")}`;
}

export function verifyPassword(stored, password) {
  try {
    const [scheme, n, saltHex, hashHex] = String(stored || "").split("$");
    if (scheme !== "scrypt") return false;
    const expected = Buffer.from(hashHex, "hex");
    const actual = crypto.scryptSync(password, Buffer.from(saltHex, "hex"), expected.length, {
      N: Number(n), r: SCRYPT.r, p: SCRYPT.p,
    });
    return crypto.timingSafeEqual(expected, actual);
  } catch {
    return false;
  }
}

export function signToken(payload, config) {
  return jwt.sign(payload, config.jwtSecret, { algorithm: "HS256", expiresIn: config.jwtExpiresIn });
}

export function verifyToken(token, config) {
  try {
    return jwt.verify(token, config.jwtSecret, { algorithms: ["HS256"] });
  } catch {
    return null;
  }
}
