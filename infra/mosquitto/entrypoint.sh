#!/bin/sh
# Sinh file mật khẩu (băm) từ biến môi trường lúc khởi động -> không commit mật khẩu vào git.
set -eu
: "${MQTT_BACKEND_USER:?}" "${MQTT_BACKEND_PASSWORD:?}" "${MQTT_DEVICE_USER:?}" "${MQTT_DEVICE_PASSWORD:?}"
mkdir -p /mosquitto/auth
install -m 0700 /dev/null /mosquitto/auth/passwd
mosquitto_passwd -b /mosquitto/auth/passwd "$MQTT_BACKEND_USER" "$MQTT_BACKEND_PASSWORD"
mosquitto_passwd -b /mosquitto/auth/passwd "$MQTT_DEVICE_USER" "$MQTT_DEVICE_PASSWORD"
sed "s/^user backend$/user ${MQTT_BACKEND_USER}/; s/^user device$/user ${MQTT_DEVICE_USER}/" /mosquitto/config/acl > /mosquitto/auth/acl
chmod 0700 /mosquitto/auth/acl
chown -R mosquitto:mosquitto /mosquitto/auth /mosquitto/data
exec mosquitto -c /mosquitto/config/mosquitto.conf
