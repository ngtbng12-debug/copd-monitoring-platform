// Sao chép file này thành secrets.h rồi điền giá trị thật. secrets.h đã nằm trong .gitignore.
#pragma once

#define SECRET_WIFI_SSID      "your-wifi-ssid"
#define SECRET_WIFI_PASSWORD  "your-wifi-password"

// IP/hostname của máy chạy docker compose (Mosquitto), cùng mạng LAN với ESP32
#define SECRET_MQTT_SERVER    "192.168.1.10"
#define SECRET_MQTT_PORT      1883
// Trùng MQTT_DEVICE_USER / MQTT_DEVICE_PASSWORD trong file .env
#define SECRET_MQTT_USER      "device"
#define SECRET_MQTT_PASS      "change-me"

#define SECRET_THINGSPEAK_API_KEY ""
