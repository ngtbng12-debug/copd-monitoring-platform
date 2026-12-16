// =====================================================
// COPD MONITOR - ESP32-S3
// FLEX + NTC10K + DFRobot Gravity MAX30102 + OLED
// WiFi + MQTT + ThingSpeak
// =====================================================
//
// BAN CAP NHAT V45:
// V33: Giu Flex an toan, them tu khoi dong lai MAX30102 khi khong co HR/SpO2,
//      va bu lai NTC theo thuc te kep nach de khong bi thap 24-27 do C.
//
// - Flex doc moi 20ms
// - NTC doc moi 300ms
// - MAX30102 doc moi 0.5 giay
// - Serial cap nhat moi 1 giay
// - OLED cap nhat moi 0.5 giay
// - MQTT gui moi 1 giay, JSON rut gon de tranh MQTT FAIL
// - RR test dem 60 giay, RR=--- qua 1 phut thi reset dem lai tu dau
// - ThingSpeak gui moi 15 giay
//
// FLEX:
// - Baseline tu bam cham khi bung dung yen
// - Khong dem RR gia khi bung dung yen
// - Chi dem khi co chu ky: tang -> dinh -> giam
// - RR nhanh hien sau >= 2 nhip hop le, nhung canh bao nhanh can on dinh hon
// - RR thap van duoc ghi nhan neu la nhip tho hop le; khong SOS ngay neu chi xuat hien 1 lan
//
// CANH BAO:
// - Canh bao hien tai: xet RR + SpO2 + HR + Nhiet do
// - Neu MAX chua hop le: van xet RR va Nhiet do, khong khoa canh bao
// - Canh bao som: on dinh 3 phut dau sau khi deo cam bien
// - Sau 3 phut, thu du lieu ngam 2 phut va du bao nguy co truoc 5 phut
// - RR de bi mat tam thoi nen KHONG reset 300s chi vi RR=---
// - Neu mat RR ngan han, dung gia tri RR hop le gan nhat trong gioi han cho phep
// =====================================================


#include <Arduino.h>
#include <Wire.h>
#include <WiFi.h>
#include <PubSubClient.h>
#include <HTTPClient.h>
#include <U8g2lib.h>
#include "DFRobot_BloodOxygen_S.h"
#include <math.h>


// =====================================================
// WIFI - SUA LAI THEO WIFI CUA BAN
// =====================================================
// Thông tin WiFi/MQTT nằm trong secrets.h (không commit). Tạo từ secrets.example.h
#include "secrets.h"
const char* WIFI_SSID = SECRET_WIFI_SSID;
const char* WIFI_PASSWORD = SECRET_WIFI_PASSWORD;




// ==================== MQTT ====================
// Broker riêng có xác thực (thay broker công khai broker.emqx.io)
const char* MQTT_SERVER = SECRET_MQTT_SERVER;
const int MQTT_PORT = SECRET_MQTT_PORT;
const char* MQTT_USER = SECRET_MQTT_USER;
const char* MQTT_PASS = SECRET_MQTT_PASS;
const char* MQTT_TOPIC = "copd/patient1/data";
const char* MQTT_CLIENT_ID = "ESP32_COPD_01";

// V27: không gắn cứng patient_id trong ESP32.
// Backend sẽ tự lưu dữ liệu vào tài khoản đang đăng nhập nhờ app gọi /api/devices/claim-current.
const char* PATIENT_ID = "";




// ==================== THINGSPEAK ====================
// DÁN WRITE API KEY CỦA THINGSPEAK VÀO ĐÂY
String THINGSPEAK_API_KEY = SECRET_THINGSPEAK_API_KEY;
const char* THINGSPEAK_URL = "http://api.thingspeak.com/update";

// Tat ThingSpeak mac dinh de tranh HTTP GET lam khung Serial 5-6 giay.
// Du lieu app/backend van di qua MQTT. Neu can ThingSpeak, doi 0 thanh 1.
#define ENABLE_THINGSPEAK 0




// =====================================================
// CHAN KET NOI
// =====================================================
#define FLEX_PIN        1
#define NTC_PIN         5


#define OLED_SDA        6
#define OLED_SCL        7


#define MAX_SDA         10
#define MAX_SCL         9
#define MAX_I2C_ADDR    0x57


#define BUZZER_PIN      4
#define USE_BUZZER      0


// =====================================================
// TOC DO CAP NHAT NHANH
// =====================================================
const unsigned long FLEX_SAMPLE_INTERVAL_MS      = 20;       // Flex doc rat nhanh
const unsigned long NTC_READ_INTERVAL_MS         = 250;      // NTC doc nhanh
const unsigned long MAX_READ_INTERVAL_MS         = 500;      // MAX doc nhanh, kiem tra tay moi 0.5 giay
const unsigned long SERIAL_UPDATE_INTERVAL_MS    = 1000;     // Serial cap nhat moi 1 giay de tranh nghen
const unsigned long OLED_UPDATE_INTERVAL_MS      = 500;      // OLED giu 0.5 giay de hien thi nhanh
const unsigned long MQTT_UPDATE_INTERVAL_MS      = 1000;     // MQTT gui moi 1 giay de on dinh mang
const unsigned long THINGSPEAK_UPDATE_INTERVAL_MS = 15000;   // ThingSpeak nen 15 giay


const unsigned long RR_WINDOW_MS = 30000;                    // RR chinh thuc moi 30 giay
const unsigned long WIFI_RETRY_INTERVAL_MS = 10000;

// Chong khung 5-6 giay do MQTT connect/publish bi timeout lap lai
const unsigned long MQTT_RETRY_INTERVAL_MS = 10000;
unsigned long lastMQTTRetry = 0;
bool mqttConfigured = false;


// =====================================================
// OLED
// =====================================================
U8G2_SSD1306_128X64_NONAME_F_SW_I2C u8g2(
  U8G2_R0,
  OLED_SCL,
  OLED_SDA,
  U8X8_PIN_NONE
);


// =====================================================
// MAX30102
// =====================================================
DFRobot_BloodOxygen_S_I2C MAX30102(&Wire, MAX_I2C_ADDR);


bool max30102_found = false;
bool max30102_ok = false;


int currentHR = 0;
int currentSpO2 = 0;


unsigned long lastMaxRead = 0;

// lastValidMaxTime: dung cho CANH BAO SOM, cho phep giu gia tri hop le ngan han.
unsigned long lastValidMaxTime = 0;

// lastValidMaxCurrentTime: chi dung cho HIEN THI HIEN TAI.
// Neu bo tay ra khoi MAX30102 qua vai giay thi SpO2/HR phai ve --- ngay,
// khong duoc hien so cu.
unsigned long lastValidMaxCurrentTime = 0;

unsigned long lastMaxKeepAlive = 0;

// Doc RAW IR/RED tu MAX30102 de nhan biet co dat tay that hay khong.
long currentMAXRedRaw = 0;
long currentMAXIRRaw = 0;
bool maxFingerPresent = false;


const unsigned long MAX_KEEP_ALIVE_INTERVAL_MS = 60000;

// Neu sensor MAX30102 da khoi dong OK nhung trong thoi gian dai khong tra ve HR/SpO2 hop le,
// tu goi lai sensorStartCollect() de tranh bi treo trang thai CHO DAT TAY.
const unsigned long MAX_NO_VALID_RESTART_MS = 45000;

// MAX_VALUE_HOLD_MS: chi dung cho canh bao som, khong dung de hien thi hien tai.
const unsigned long MAX_VALUE_HOLD_MS = 25000;

// MAX_CURRENT_HOLD_MS: chi dung cho hien thi hien tai.
// Khong co tin hieu tay moi qua thoi gian nay thi hien SpO2/HR = ---.
const unsigned long MAX_CURRENT_HOLD_MS = 1200;  // khong co mau MAX moi >1.2s thi an HR/SpO2 ngay

// Neu IR thap hon nguong nay xem nhu chua dat tay.
// Neu dat tay that ma van bao CHO DAT TAY, giam 10000 -> 7000 -> 5000.
// Neu chua dat tay ma van DA CO TAY, tang 10000 -> 15000 -> 20000.
const long MAX_FINGER_IR_THRESHOLD = 10000;
const long MAX_NO_FINGER_STUCK_VALUE = 65536;
const long MAX_NO_FINGER_STUCK_MARGIN = 120;

// V47: mot so module DFRobot tra RAW quanh 65536 du co dat tay,
// nen khong duoc khoa viec doc HR/SpO2 chi vi RAW bi ket.
bool maxConnectedButNoValue = false;

unsigned long maxNoValidStartTime = 0;
unsigned long lastMaxRestartAttempt = 0;



// =====================================================
// FLEX SENSOR - RR
// Ban nay dua Flex ve nguong cu de giam dem gia khi de yen,
// nhung van gui MQTT moi 1 giay va hien RR nhanh sau 2 nhip hop le.
// Muc canh bao RR cao khong dung RR nhanh neu chua du 3 nhip on dinh.
// =====================================================
#define FILTER_SIZE 12
#define CALIBRATION_TIME 5000


// =====================================================
// FLEX - CAU HINH CHO BENH NHAN THO NONG / THO NHANH
// Vi tri deo: nam ngang giua bung tren ron
//
// Nguyen tac:
//   - Khong de nguong qua cao vi se mat nhip tho nong.
//   - Khong de nguong qua thap vi cam bien de yen se dem gia.
//   - Sau hieu chuan, nguong se tu tinh theo do nhieu thuc te.
// =====================================================
#define BREATH_START_DELTA_BASE   40
#define MIN_PEAK_DELTA_BASE       35
#define MIN_DROP_FROM_PEAK_BASE   14

//BREATH_START_DELTA_BASE tăng 5 đơn vị
//MIN_PEAK_DELTA_BASE tăng 5 đơn vị
//MIN_DROP_FROM_PEAK_BASE tăng 2–3 đơn vị

// Tho nhanh can debounce ngan hon de khong bo lo nhip.
// Khong nen de thap hon 650ms de tranh dem doi mot nhip.
#define DEBOUNCE_TIME             650

// Cac nguong nay se duoc tinh lai sau hieu chuan Flex
int breathStartThreshold = BREATH_START_DELTA_BASE;
int minPeakThreshold     = MIN_PEAK_DELTA_BASE;
int minDropThreshold     = MIN_DROP_FROM_PEAK_BASE;
int releaseThreshold     = 25;

// Bo loc chong dem gia:
// - Sau hieu chuan cho baseline on dinh ngan.
// - Bat dau nhip chi khi truoc do tin hieu ve gan muc nghi.
// - Ket thuc nhip chi khi song da giam ve gan muc nghi.
// Bộ lọc chống nhiễu và nhận nhịp thở nông
const unsigned long FLEX_SETTLE_AFTER_CAL_MS = 2500;   // giảm nhẹ thời gian ổn định sau hiệu chuẩn
const unsigned long QUIET_BEFORE_BREATH_MS   = 1800;
const unsigned long FLEX_STUCK_REBASE_MS     = 3500;
const int FLEX_SAMPLE_SPIKE_LIMIT            = 180;
const int FLEX_RAW_SPIKE_LIMIT               = 260;  // V47: loc nhieu ADC dot ngot khi Flex de tren ban

const unsigned long BREATH_MIN_DURATION_MS = 350;
const unsigned long BREATH_MAX_DURATION_MS = 10000;


const unsigned long RR_INSTANT_TIMEOUT_MS = 18000;   // khong co nhip moi >12s thi RR nhanh ve ---
const unsigned long RR_OFFICIAL_TIMEOUT_MS = 20000;  // khong giu RR chinh thuc qua lau de tranh hien so cu khi khong tho


#define MIN_BREATHS_FOR_RR     2        // V47: can 2 nhip lien tiep moi cong nhan RR, giam nhip gia khi de tren ban
#define MIN_BREATHS_FOR_ALERT  3        // nhung canh bao RR cao dung RR nhanh can >=3 nhip de giam bao gia

// =====================================================
// GIOI HAN RR DUOC CHAP NHAN DE HIEN THI / GUI DI
// NGUYEN TAC QUAN TRONG:
// - Thuat toan Flex van DEM TAT CA cac nhip tho hop le bat cu luc nao
//   neu tin hieu co du chu ky: tang -> dinh -> giam.
// - KHONG bo qua RR thap 2-4 neu do la ket qua dem duoc tu nhip tho hop le.
// - De tranh nhieu khi cam bien dung yen, RR < 6 KHONG SOS ngay lap tuc,
//   ma can lap lai qua nhieu cua so moi nang muc canh bao.
// - RR = 0 nghia la chua co nhip tho hop le / chua du du lieu.
// =====================================================
#define RR_MIN_VALID           1
#define RR_MAX_VALID           60


int flexReadings[FILTER_SIZE];
int flexIndex = 0;
long flexTotal = 0;


int rawFlex = 0;
int filteredFlex = 0;


float baselineFlexF = 0;
int baselineFlex = 0;
int deltaFlex = 0;


int calibrationNoise = 0;


bool breathCandidate = false;
unsigned long breathCandidateStart = 0;
int candidateStartDelta = 0;
int breathPeakDelta = 0;
int breathPeakFlex = 0;   // Gia tri ADC/Flex_filtered tai dinh that cua nhip tho
int breathRisingSamples = 0;
int breathFallingSamples = 0;
int lastDeltaFlexForDetection = 0;
int lastFilteredFlexForDetection = 0;
int lastRawFlexForDetection = 0;

// V47: xac nhan phien tho. Nhip dau chi la ung vien, nhip thu 2 hop le moi cong nhan.
bool rrSessionConfirmed = false;
bool pendingFirstBreath = false;
unsigned long pendingFirstBreathTime = 0;
const unsigned long PENDING_FIRST_BREATH_TIMEOUT_MS = 15000;

unsigned long lastQuietFlexTime = 0;
unsigned long flexSettleUntil = 0;
unsigned long highDeltaStartTime = 0;


int breathCount = 0;
int validBreathStreak = 0;


unsigned long lastBreathTime = 0;
unsigned long rrWindowStart = 0;
unsigned long lastFlexSample = 0;
unsigned long lastRRUpdateTime = 0;


int currentRR = 0;
int instantRR = 0;
bool instantRRValid = false;


unsigned long intervalSum = 0;
int intervalCount = 0;


bool rrWindowUpdated = false;


int rrLowWarnRepeat = 0;
int rrLowHighRepeat = 0;
int rrVeryLowRepeat = 0;   // RR 1-5: chi canh bao manh khi lap lai, tranh nhieu/tho hut khong deu


// =====================================================
// RR KIEM THU DO CHINH XAC - DEM TRONG 60 GIAY
// Dung de so sanh voi nhip tho tham chieu: 12, 15, 20, 25 lan/phut.
// Moi lan test, chi can doi RR_REFERENCE_TARGET ben duoi.
// Neu khong can test do chinh xac, de RR_REFERENCE_TARGET = 0.
// =====================================================
const unsigned long RR_TEST_WINDOW_MS = 60000UL;
const unsigned long RR_NO_BREATH_RESET_MS = 60000UL;  // RR=--- qua 1 phut thi reset cua so test 60s
const int RR_REFERENCE_TARGET = 15;   // DOI THANH 12, 15, 20 HOAC 25 KHI TEST

int rr60s = 0;
int rrTestBreathCount = 0;
unsigned long rrTestWindowStart = 0;
bool rrTestWindowReady = false;
bool rrNoBreathResetPrinted = false;

float rrError = 0.0;
float rrAccuracy = 0.0;

// Khoa dem RR khi Flex chua co dau hieu deo on dinh tren bung.
// Luu y: Flex analog khong the nhan biet deo 100%, day la bo loc giam dem gia khi cam bien de ngoai.
bool flexWorn = false;
unsigned long flexWornStartTime = 0;
const int FLEX_WORN_RAW_MIN = 150;
const int FLEX_WORN_RAW_MAX = 3950;
const int FLEX_WORN_DELTA_MAX = 260;
const unsigned long FLEX_WORN_CONFIRM_MS = 2000;


// =====================================================
// NTC10K
// =====================================================
const float BETA = 3950.0;
const float R25 = 10000.0;
const float SERIES_RESISTOR = 10000.0;
const float T0 = 298.15;


// Neu nhiet do cao gia, giam: 9.5 -> 8.0 -> 7.0
// Neu nhiet do thap gia, tang: 9.5 -> 10.5 -> 11.5
float tempOffset = 9.5;
// GHI CHU QUAN TRONG:
// Log thuc te cua ban khi kep nach lien tuc chi hien 24-27 do C,
// trong khi nhiet do nach thuong can gan 35.5-37.5 do C sau khi on dinh.
// Vi vay ban nay bu +9.5 do C de dua NTC ve vung dung cho mo hinh thu nghiem.
// Cach can chinh hop le khi bao ve:
//   1) Kep NTC vao nach 2-3 phut.
//   2) Do song song bang nhiet ke that.
//   3) Neu he thong thap hon nhiet ke X do C -> tang tempOffset them X.
//   4) Neu he thong cao hon nhiet ke X do C -> giam tempOffset di X.
// Vi du: nhiet ke that 36.7, he thong 35.9 => tang tempOffset them 0.8.


const int NTC_FILTER_SIZE = 10;
int ntcReadings[NTC_FILTER_SIZE];
int ntcIndex = 0;
long ntcTotal = 0;


float currentTemp = 0.0;


// =====================================================
// CANH BAO HIEN TAI
// =====================================================
int alertLevel = 0;
String alertMessage = "DANG KHOI DONG";


// =====================================================
// CANH BAO SOM TRUOC 5 PHUT - KHONG DUNG AI
// Logic ngan gon:
// - 3 phut dau: on dinh sau khi deo cam bien.
// - RR co the bi RR=--- tam thoi nen KHONG reset 300s vi mat RR ngan.
// - Sau 3 phut dau: thu du lieu ngam 2 phut, sau do du bao nguy co truoc 5 phut.
// - Neu RR/SpO2/HR/T mat ngan han, dung gia tri hop le gan nhat trong gioi han cho phep.
// =====================================================
const unsigned long EARLY_SAMPLE_INTERVAL_MS = 1000;
const unsigned long EARLY_STABILIZATION_MS = 180000UL;      // 3 phut dau on dinh cam bien
const unsigned long EARLY_ANALYSIS_MS = 120000UL;           // 2 phut thu du lieu ngam
const unsigned long EARLY_FORECAST_MS = 300000UL;           // du bao nguy co truoc 5 phut
const unsigned long EARLY_PREDICT_INTERVAL_MS = 120000UL;     // sau khi san sang, moi 2 phut dua ra 1 ket qua du bao moi
const int EARLY_BUFFER_SIZE = 900;                          // luu toi da 15 phut mau 1 giay
const int EARLY_MIN_VALID_SAMPLES_120S = 80;                 // toi thieu 80 mau hop le trong 2 phut de du bao

// Gioi han mat du lieu cho SpO2/HR/Nhiet do trong cua so 2 phut.
// Rieng RR KHONG dung quy tac "mat >15 lan" de khoa du bao,
// vi RR la tin hieu theo chu ky tho, khong phai chi so co gia tri moi giay nhu SpO2/HR.
// Thay vao do, RR duoc kiem tra bang thoi gian tu lan RR hop le gan nhat.
const int EARLY_MAX_MISSING_PER_VITAL_120S = 36;

// Cho phep mat tin hieu ngan han ma KHONG reset giai doan on dinh/du bao
const unsigned long EARLY_RR_HOLD_MS = 60000UL;             // RR mat ngan: giu RR hop le gan nhat toi da 60s cho CANH BAO SOM
const unsigned long EARLY_RR_MAX_GAP_FOR_PREDICT_MS = 75000UL; // neu khong co RR hop le >75s thi KHONG du bao som
const unsigned long EARLY_MAX_HOLD_MS = 30000UL;            // SpO2/HR mat ngan: giu toi da 30s cho canh bao som
const unsigned long EARLY_TEMP_HOLD_MS = 20000UL;           // Nhiet do mat ngan: giu toi da 20s
const unsigned long EARLY_DEVICE_OFF_RESET_MS = 60000UL;    // Mat toan bo cam bien >60s moi reset hanh trinh

struct VitalSample {
  unsigned long t;
  int rr;
  int spo2;
  int hr;
  float temp;
  bool valid;
  bool rrRawOk;
  bool spo2RawOk;
  bool hrRawOk;
  bool tempRawOk;
};

VitalSample vitalBuffer[EARLY_BUFFER_SIZE];
int vitalBufferIndex = 0;
int vitalBufferCount = 0;

unsigned long lastEarlySample = 0;
unsigned long earlyStableStart = 0;
unsigned long earlyInitialCompletedTime = 0;
unsigned long earlyLastPredictTime = 0;
int earlyPredictionCount = 0;
int earlyNextPredictLeftSec = 0;
int earlyStableLeftSec = 180;

// Sau khi hoan thanh 3 phut dau, bien nay GIU true.
// Neu sau do mat MAX/RR trong thoi gian ngan, he thong KHONG quay lai cho 3 phut nua.
bool earlyInitialStabilized = false;

bool earlyPredictReady = false;
int earlyWarningLevel = 0;
String earlyWarningMessage = "DANG CHO DU 4 CHI SO";
String earlyWarningConclusion = "CHUA KET LUAN - CHUA DU 4 CHI SO";

// Gia tri hop le gan nhat de tranh RR=--- ngan han lam reset lien tuc
int earlyLastRR = 0;
int earlyLastSpO2 = 0;
int earlyLastHR = 0;
float earlyLastTemp = 0.0;
unsigned long earlyLastRRTime = 0;
unsigned long earlyLastMaxTime = 0;
unsigned long earlyLastTempTime = 0;
unsigned long earlyLastAnySensorTime = 0;
int earlyValidSamplesLast90 = 0;
int earlyValidSamplesPrev90 = 0;
int earlyTotalSamplesLast90 = 0;
int earlyMissingRRLast90 = 0;
int earlyMissingSpO2Last90 = 0;
int earlyMissingHRLast90 = 0;
int earlyMissingTempLast90 = 0;

float rrTrendPerMin = 0.0;
float spo2TrendPerMin = 0.0;
float hrTrendPerMin = 0.0;
float tempTrendPerMin = 0.0;

float rrPred2Min = 0.0;
float rrPred5Min = 0.0;
float spo2Pred2Min = 0.0;
float spo2Pred5Min = 0.0;
float hrPred2Min = 0.0;
float hrPred5Min = 0.0;
float tempPred2Min = 0.0;
float tempPred5Min = 0.0;

// Khai bao truoc cho ham hien thi trang thai canh bao som
bool isEarlyMissingOverLimit();


// =====================================================
// WIFI + MQTT
// =====================================================
WiFiClient espClient;
PubSubClient mqttClient(espClient);


bool wifiConnected = false;
bool mqttConnected = false;


unsigned long lastWiFiRetry = 0;
unsigned long lastNTCRead = 0;
unsigned long lastSerialUpdate = 0;
unsigned long lastOLEDUpdate = 0;
unsigned long lastMQTTSend = 0;
unsigned long lastThingSpeakSend = 0;


// =====================================================
// HAM PHU
// =====================================================
bool isMaxReady() {
  // Chi so SpO2/HR hien tai chi duoc xem la hop le khi:
  // - MAX30102 co module,
  // - IR cho thay co dat tay that,
  // - HR/SpO2 vua moi cap nhat trong vai giay gan day.
  if (!max30102_found) return false;
  if (!max30102_ok) return false;
  if (!maxFingerPresent) return false;
  if (currentHR <= 0 || currentSpO2 <= 0) return false;
  if (lastValidMaxCurrentTime == 0) return false;
  if (millis() - lastValidMaxCurrentTime > MAX_CURRENT_HOLD_MS) return false;
  return true;
}


bool isTemperatureReady() {
  return (currentTemp >= 34.0 && currentTemp <= 42.0);
}


String missingVitalsText() {
  String missing = "";

  if (getRRDisplay() <= 0) addCause(missing, "RR");
  if (!isMaxReady()) addCause(missing, "SpO2/HR");
  if (!isTemperatureReady()) addCause(missing, "Nhiet do");

  if (missing.length() == 0) return "KHONG THIEU";
  return missing;
}


bool isAllVitalsReadyForCurrent() {
  return (getRRDisplay() > 0 && isMaxReady() && isTemperatureReady());
}


String levelText(int level) {
  if (level == 0) return "Binh thuong";
  if (level == 1) return "Canh bao nhe";
  if (level == 2) return "Nguy co cao";
  return "NGUY CAP / SOS";
}


String getSystemStatusMessage() {
  if (!isAllVitalsReadyForCurrent()) return "CHO DU 4 CHI SO";
  return "DANG DANH GIA 4 CHI SO";
}


String getAlertLevelText() {
  if (!isAllVitalsReadyForCurrent()) return "KHONG HIEN THI - CHUA DU 4 CHI SO";
  return levelText(alertLevel);
}


String getEarlyLevelText() {
  if (!earlyPredictReady) return "CHUA SAN SANG";
  return levelText(earlyWarningLevel);
}


String getEarlyPhaseText() {
  if (!earlyInitialStabilized) {
    if (earlyStableStart == 0) {
      return "CHO_DEO_CAM_BIEN";
    }
    return "ON_DINH_CAM_BIEN_3_PHUT_DAU";
  }

  unsigned long now = millis();
  if (earlyInitialCompletedTime > 0 && now - earlyInitialCompletedTime < EARLY_ANALYSIS_MS) {
    return "DANG_THU_DU_LIEU_NGAM_2P";
  }

  if (earlyLastPredictTime > 0 && now - earlyLastPredictTime < EARLY_PREDICT_INTERVAL_MS) {
    return earlyPredictReady ? "GIU_KET_QUA_DU_BAO_GAN_NHAT" : "CHO_LAN_DU_BAO_TIEP_THEO";
  }

  if (isEarlyMissingOverLimit()) {
    return "KHONG_DU_BAO_MAT_DU_LIEU_QUA_GIOI_HAN";
  }

  if (!earlyPredictReady) {
    return "CHUA_DU_MAU_HOP_LE_DE_DU_BAO";
  }

  return "SAN_SANG_DU_BAO_TRUOC_5_PHUT";
}


String jsonEscape(String s) {
  s.replace("\\", "\\\\");
  s.replace("\"", "\\\"");
  s.replace("\n", " ");
  s.replace("\r", " ");
  return s;
}


void addCause(String &causes, String cause) {
  if (causes.length() > 0) causes += " | ";
  causes += cause;
}


void applyAlert(int level, String cause, int &newAlertLevel, String &causes) {
  if (level > newAlertLevel) {
    newAlertLevel = level;
  }


  addCause(causes, cause);
}


void beepAlert(int level) {
#if USE_BUZZER
  if (level >= 2) {
    for (int i = 0; i < 3; i++) {
      digitalWrite(BUZZER_PIN, HIGH);
      delay(80);
      digitalWrite(BUZZER_PIN, LOW);
      delay(80);
    }
  } else if (level == 1) {
    digitalWrite(BUZZER_PIN, HIGH);
    delay(200);
    digitalWrite(BUZZER_PIN, LOW);
  }
#endif
}


// =====================================================
// FLEX
// =====================================================
int getFilteredFlex(int rawValue) {
  flexTotal = flexTotal - flexReadings[flexIndex];
  flexReadings[flexIndex] = rawValue;
  flexTotal = flexTotal + flexReadings[flexIndex];


  flexIndex = (flexIndex + 1) % FILTER_SIZE;


  return flexTotal / FILTER_SIZE;
}


void resetRRInstant() {
  instantRR = 0;
  instantRRValid = false;
  intervalSum = 0;
  intervalCount = 0;
  validBreathStreak = 0;
}


void resetBreathCandidate() {
  breathCandidate = false;
  breathCandidateStart = 0;
  candidateStartDelta = 0;
  breathPeakDelta = 0;
  breathPeakFlex = 0;
  breathRisingSamples = 0;
  breathFallingSamples = 0;
}


void calibrateFlex() {
  Serial.println();
  Serial.println("====================================");
  Serial.println("HIEU CHUAN FLEX 5 GIAY");
  Serial.println("De dung nhat: deo Flex vao bung truoc");
  Serial.println("Trong 5 giay dau: ngoi yen, bung khong co tinh nhap nho");
  Serial.println("====================================");


  long sum = 0;
  int minVal = 4095;
  int maxVal = 0;
  int sampleCount = 0;


  unsigned long startTime = millis();


  while (millis() - startTime < CALIBRATION_TIME) {
    int v = analogRead(FLEX_PIN);


    sum += v;
    sampleCount++;


    if (v < minVal) minVal = v;
    if (v > maxVal) maxVal = v;


    delay(20);
  }


  baselineFlex = sum / sampleCount;
  baselineFlexF = baselineFlex;


  calibrationNoise = maxVal - minVal;


  for (int i = 0; i < FILTER_SIZE; i++) {
    flexReadings[i] = baselineFlex;
  }


  flexTotal = baselineFlex * FILTER_SIZE;


  rawFlex = baselineFlex;
  filteredFlex = baselineFlex;
  deltaFlex = 0;


  resetBreathCandidate();


  breathCount = 0;
  currentRR = 0;
  resetRRInstant();


  lastBreathTime = 0;
  rrWindowStart = millis();
  lastRRUpdateTime = 0;


  rrWindowUpdated = false;
  rrLowWarnRepeat = 0;
  rrLowHighRepeat = 0;
  rrVeryLowRepeat = 0;
  resetRRAccuracyTestWindow("");
  rrNoBreathResetPrinted = false;


  Serial.print("Baseline Flex = ");
  Serial.println(baselineFlex);


  Serial.print("Nhieu Flex luc hieu chuan = ");
  Serial.println(calibrationNoise);


  // =====================================================
  // TINH NGUONG DONG CHO BENH NHAN THO NONG / THO NHANH
  // Vi tri deo: nam ngang giua bung tren ron.
  // Ban V37 uu tien khong bo sot nhip nhe, nhung them quiet gate
  // va release gate de tranh cam bien de yen tu dem gia.
  // =====================================================
// Ngưỡng nhạy hơn để bắt nhịp thở nông/nhẹ
breathStartThreshold = constrain((calibrationNoise / 3) + 15, 24, 50);
minPeakThreshold     = constrain((calibrationNoise / 3) + 12, 22, 45);
minDropThreshold     = constrain((calibrationNoise / 6) + 4, 6, 14);
releaseThreshold     = constrain((breathStartThreshold * 85) / 100, 18, 42);

  lastDeltaFlexForDetection = 0;
  lastFilteredFlexForDetection = baselineFlex;
  lastRawFlexForDetection = baselineFlex;
  rrSessionConfirmed = false;
  pendingFirstBreath = false;
  pendingFirstBreathTime = 0;
  lastQuietFlexTime = millis();
  flexSettleUntil = millis() + FLEX_SETTLE_AFTER_CAL_MS;
  highDeltaStartTime = 0;


  Serial.print("Nguong bat dau nhip = ");
  Serial.println(breathStartThreshold);


  Serial.print("Nguong dinh toi thieu = ");
  Serial.println(minPeakThreshold);


  Serial.print("Giam tu dinh toi thieu = ");
  Serial.println(minDropThreshold);

  Serial.print("Nguong ve muc nghi = ");
  Serial.println(releaseThreshold);


  if (calibrationNoise > 120) {
    Serial.println("CANH BAO: Flex nhieu cao.");
    Serial.println("Neu bung dung yen van dem nhip, can kiem tra R10K, GND, tu 104, day tin hieu.");
  }


  Serial.println("====================================");
}


bool isFlexWornNow() {
  unsigned long now = millis();

  bool rawOk = (rawFlex > FLEX_WORN_RAW_MIN && rawFlex < FLEX_WORN_RAW_MAX);
  bool deltaOk = (deltaFlex >= 0 && deltaFlex <= FLEX_WORN_DELTA_MAX);

  // Neu ADC hop le va tin hieu khong vuot qua bien do bat thuong, xem la co kha nang dang deo.
  // Can duy tri lien tuc FLEX_WORN_CONFIRM_MS de tranh nhan do rung/cam bien vua cam len.
  if (rawOk && deltaOk) {
    if (flexWornStartTime == 0) flexWornStartTime = now;
    if (now - flexWornStartTime >= FLEX_WORN_CONFIRM_MS) flexWorn = true;
  } else {
    flexWornStartTime = 0;
    flexWorn = false;
  }

  return flexWorn;
}

void resetRRBecauseFlexNotWorn() {
  currentRR = 0;
  instantRR = 0;
  instantRRValid = false;
  breathCount = 0;
  validBreathStreak = 0;
  rrSessionConfirmed = false;
  pendingFirstBreath = false;
  pendingFirstBreathTime = 0;
  intervalSum = 0;
  intervalCount = 0;
  rrTestBreathCount = 0;
  rrTestWindowStart = 0;
  rrTestWindowReady = false;
  resetBreathCandidate();
}

void resetRRAccuracyTestWindow(String reason) {
  rr60s = 0;
  rrTestBreathCount = 0;
  rrTestWindowStart = 0;
  rrTestWindowReady = false;
  rrSessionConfirmed = false;
  pendingFirstBreath = false;
  pendingFirstBreathTime = 0;
  rrError = 0.0;
  rrAccuracy = 0.0;

  if (reason.length() > 0) {
    Serial.println();
    Serial.println("===== RESET KIEM THU RR 60 GIAY =====");
    Serial.println(reason);
    Serial.println("Cua so dem RR 60 giay se bat dau lai tu nhip tho hop le tiep theo.");
    Serial.println("=====================================");
  }
}

void checkRRNoBreathReset(unsigned long now) {
  // Neu khong co nhip tho hop le qua 1 phut, RR hien thi = --- va cua so dem 60s phai reset.
  // Muc dich: khi nguoi dung ngung tho / thao Flex / mat tin hieu, lan test tiep theo khong bi cong don so cu.
  if (lastBreathTime == 0) return;

  if (now - lastBreathTime > RR_NO_BREATH_RESET_MS) {
    currentRR = 0;
    resetRRInstant();

    if (!rrNoBreathResetPrinted || rrTestBreathCount > 0 || rrTestWindowStart > 0 || rr60s > 0) {
      resetRRAccuracyTestWindow("RR=--- qua 1 phut: khong co nhip tho hop le moi.");
      rrNoBreathResetPrinted = true;
    }
  }
}

void finishRRAccuracyWindow(unsigned long now) {
  rr60s = rrTestBreathCount;
  rrTestWindowReady = true;

  if (RR_REFERENCE_TARGET > 0) {
    rrError = fabs((float)rr60s - (float)RR_REFERENCE_TARGET);
    rrAccuracy = 100.0 - ((rrError / (float)RR_REFERENCE_TARGET) * 100.0);

    if (rrAccuracy < 0.0) rrAccuracy = 0.0;
    if (rrAccuracy > 100.0) rrAccuracy = 100.0;
  } else {
    rrError = 0.0;
    rrAccuracy = 0.0;
  }

  Serial.println();
  Serial.println("===== KET QUA KIEM THU RR 60 GIAY =====");
  Serial.print("RR he thong dem duoc = ");
  Serial.print(rr60s);
  Serial.println(" lan/phut");

  if (RR_REFERENCE_TARGET > 0) {
    Serial.print("RR tham chieu = ");
    Serial.print(RR_REFERENCE_TARGET);
    Serial.println(" lan/phut");

    Serial.print("Sai so = ");
    Serial.print(rrError, 1);
    Serial.println(" lan/phut");

    Serial.print("Do chinh xac = ");
    Serial.print(rrAccuracy, 1);
    Serial.println(" %");
  } else {
    Serial.println("RR tham chieu = CHUA CAI DAT");
    Serial.println("Neu muon test, doi RR_REFERENCE_TARGET = 12, 15, 20 hoac 25");
  }

  Serial.println("======================================");

  // Het 1 phut thi reset de bat dau cua so moi.
  rrTestBreathCount = 0;
  rrTestWindowStart = now;
}

void updateRRAccuracyTestByTime(unsigned long now) {
  // Neu chua phat hien nhip nao thi chua bat dau dem 1 phut.
  if (rrTestWindowStart == 0) return;

  // Du 60 giay thi chot ket qua va reset dem lai tu dau,
  // khong doi den nhip tho tiep theo moi chot.
  if (now - rrTestWindowStart >= RR_TEST_WINDOW_MS) {
    finishRRAccuracyWindow(now);
  }
}


void registerBreath(unsigned long now) {
  // =====================================================
  // V47: CHONG RR GIA KHI FLEX DE TREN BAN
  // - Nhip dau tien chi duoc xem la "ung vien".
  // - Neu co nhip thu 2 hop le trong khoang 1.2s - 15s thi moi cong nhan phien tho.
  // - Khi da cong nhan, RR se hien tang dan: 2/1 phut, 3/1 phut...
  // Cach nay giam viec de tren ban bi nhay 1 nhip roi hien RR gia.
  // =====================================================
  if (!rrSessionConfirmed) {
    if (!pendingFirstBreath) {
      pendingFirstBreath = true;
      pendingFirstBreathTime = now;
      lastBreathTime = now;
      validBreathStreak = 1;

      Serial.println("FLEX: bat duoc 1 song nghi ngo | cho nhip thu 2 de xac nhan RR");
      return;
    }

    unsigned long firstInterval = now - pendingFirstBreathTime;

    if (firstInterval >= 1200 && firstInterval <= PENDING_FIRST_BREATH_TIMEOUT_MS) {
      rrSessionConfirmed = true;
      pendingFirstBreath = false;
      validBreathStreak = 2;

      intervalSum = firstInterval;
      intervalCount = 1;

      instantRR = 60000UL / firstInterval;
      instantRRValid = true;
      if (instantRR >= RR_MIN_VALID && instantRR <= RR_MAX_VALID) {
        currentRR = instantRR;
        lastRRUpdateTime = now;
      }

      lastBreathTime = now;
      breathCount += 2;
      rrNoBreathResetPrinted = false;

      if (rrTestWindowStart == 0) {
        rrTestWindowStart = pendingFirstBreathTime;
        rrTestBreathCount = 0;
        rrTestWindowReady = false;
      }
      rrTestBreathCount += 2;

      Serial.print("FLEX: xac nhan phien tho bang 2 nhip hop le | RR nhanh=");
      Serial.print(instantRR);
      Serial.println(" lan/phut");
      return;
    }

    // Nhip thu 2 den qua nhanh/qua cham: xem nhip truoc la nhieu, bat dau lai.
    pendingFirstBreath = true;
    pendingFirstBreathTime = now;
    lastBreathTime = now;
    validBreathStreak = 1;
    intervalSum = 0;
    intervalCount = 0;
    instantRR = 0;
    instantRRValid = false;

    Serial.println("FLEX: bo nhip nghi ngo cu | bat dau lai tu nhip moi");
    return;
  }

  // =====================================================
  // 1. TINH RR NHANH THEO KHOANG CACH GIUA 2 NHIP THO
  // =====================================================
  if (lastBreathTime > 0) {
    unsigned long interval = now - lastBreathTime;

    if (interval >= 1200 && interval <= 15000) {
      validBreathStreak++;

      intervalSum += interval;
      intervalCount++;

      if (validBreathStreak >= MIN_BREATHS_FOR_RR && intervalCount >= 1) {
        unsigned long avgInterval = intervalSum / intervalCount;

        if (avgInterval > 0) {
          instantRR = 60000UL / avgInterval;
          instantRRValid = true;

          if (instantRR >= RR_MIN_VALID && instantRR <= RR_MAX_VALID) {
            currentRR = instantRR;
            lastRRUpdateTime = now;
          }
        }
      }

      if (intervalCount >= 4) {
        intervalSum = interval;
        intervalCount = 1;
      }
    } else {
      // Mat chuoi tho lien tiep: xoa phien da xac nhan de tranh giu RR gia.
      resetRRInstant();
      rrSessionConfirmed = false;
      pendingFirstBreath = true;
      pendingFirstBreathTime = now;
      lastBreathTime = now;
      Serial.println("FLEX: mat chuoi RR | nhip nay thanh nhip nghi ngo moi");
      return;
    }
  }

  lastBreathTime = now;
  breathCount++;
  rrNoBreathResetPrinted = false;

  if (rrTestWindowStart == 0) {
    rrTestWindowStart = now;
    rrTestBreathCount = 0;
    rrTestWindowReady = false;
  }

  rrTestBreathCount++;

  Serial.print("FLEX: Phat hien 1 nhip tho hop le");

  if (instantRRValid) {
    Serial.print(" | RR nhanh=");
    Serial.print(instantRR);
    Serial.println(" lan/phut");
  } else {
    Serial.println(" | Dang cho nhip tiep theo de tinh RR");
  }
}
void updateBreathingRate() {
  unsigned long now = millis();

  if (now - lastFlexSample < FLEX_SAMPLE_INTERVAL_MS) return;
  lastFlexSample = now;

  rawFlex = analogRead(FLEX_PIN);
  filteredFlex = getFilteredFlex(rawFlex);

  int rawSampleJump = abs(rawFlex - lastRawFlexForDetection);
  lastRawFlexForDetection = rawFlex;

  int sampleJump = abs(filteredFlex - lastFilteredFlexForDetection);
  lastFilteredFlexForDetection = filteredFlex;

  // Tinh delta theo baseline hien tai
  deltaFlex = abs(filteredFlex - baselineFlex);

  // V45: chi cap nhat co flexWorn de gui MQTT/tham khao, KHONG khoa RR bang bien nay.
  // Neu khoa cứng flexWorn thi RR co the khong tang nhu ban cu.
  isFlexWornNow();

  // =====================================================
  // GIAI DOAN ON DINH NGAN SAU HIEU CHUAN
  // Muc dich: neu day deo/cam bien con vua thay doi vi tri,
  // khong dem nham thanh nhip tho gia.
  // =====================================================
  if (now < flexSettleUntil) {
    if (!breathCandidate) {
      baselineFlexF = baselineFlexF * 0.90 + filteredFlex * 0.10;
      baselineFlex = (int)baselineFlexF;
      deltaFlex = abs(filteredFlex - baselineFlex);
    }

    if (deltaFlex <= releaseThreshold) {
      lastQuietFlexTime = now;
    }

    lastDeltaFlexForDetection = deltaFlex;
    return;
  }

  // =====================================================
  // CAP NHAT RR TIMEOUT
  // =====================================================
  if (instantRRValid && lastBreathTime > 0) {
    if (now - lastBreathTime > RR_INSTANT_TIMEOUT_MS) {
      resetRRInstant();
    }
  }

  if (rrSessionConfirmed && currentRR > 0 && lastRRUpdateTime > 0) {
    if (now - lastRRUpdateTime > RR_OFFICIAL_TIMEOUT_MS) {
      currentRR = 0;
    }
  }

  if (pendingFirstBreath && !rrSessionConfirmed && now - pendingFirstBreathTime > PENDING_FIRST_BREATH_TIMEOUT_MS) {
    pendingFirstBreath = false;
    pendingFirstBreathTime = 0;
    lastBreathTime = 0;
    validBreathStreak = 0;
  }

  checkRRNoBreathReset(now);
  updateRRAccuracyTestByTime(now);

  // =====================================================
  // CAP NHAT BASELINE KHI KHONG DANG THEO DOI 1 NHỊP
  // - Neu tin hieu gan muc nghi: baseline bam cham.
  // - Neu tin hieu lech nhe: baseline bam vua.
  // - Neu tin hieu lech lon qua lau ma khong tao duoc chu ky tho:
  //   xem nhu lech vi tri cam bien, bam baseline nhanh de khong dem gia.
  // =====================================================
  if (!breathCandidate) {
    if (deltaFlex <= releaseThreshold) {
      lastQuietFlexTime = now;
      highDeltaStartTime = 0;
      baselineFlexF = baselineFlexF * 0.995 + filteredFlex * 0.005;
    } else if (deltaFlex < breathStartThreshold) {
      highDeltaStartTime = 0;
      baselineFlexF = baselineFlexF * 0.990 + filteredFlex * 0.010;
    } else {
      if (highDeltaStartTime == 0) highDeltaStartTime = now;

      // Neu delta cao lien tuc qua lau, day thuong la do cam bien bi doi vi tri
      // hoac baseline cu, khong nen dem thanh nhip tho.
      if (now - highDeltaStartTime > FLEX_STUCK_REBASE_MS) {
        baselineFlexF = baselineFlexF * 0.90 + filteredFlex * 0.10;
        baselineFlex = (int)baselineFlexF;
        deltaFlex = abs(filteredFlex - baselineFlex);
        highDeltaStartTime = 0;
        lastDeltaFlexForDetection = deltaFlex;
        return;
      }
    }

    baselineFlex = (int)baselineFlexF;
    deltaFlex = abs(filteredFlex - baselineFlex);
  }

  // =====================================================
  // BAT DAU UNG VIEN NHỊP THO
  // Dieu kien moi cua V37:
  // - Delta vuot nguong bat dau.
  // - Truoc do vua co trang thai yen/gan muc nghi.
  // - Khong phai spike ADC dot ngot.
  // - Qua debounce so voi nhip truoc.
  // =====================================================
  bool recentlyQuiet = (now - lastQuietFlexTime <= QUIET_BEFORE_BREATH_MS);
  bool notSpike = (sampleJump <= FLEX_SAMPLE_SPIKE_LIMIT) && (rawSampleJump <= FLEX_RAW_SPIKE_LIMIT);

  // V42: Cho phep bat nhip tho nhe/nong.
  // Khong bat buoc moi nhip deu phai co trang thai quiet that ro,
  // vi nguoi suy ho hap co the tho nong, tin hieu Flex khong ve sat baseline.
  bool quietEnoughForShallowBreath = recentlyQuiet || (deltaFlex <= breathStartThreshold + 18) || (lastBreathTime == 0);

  if (!breathCandidate && deltaFlex >= breathStartThreshold) {
    if (quietEnoughForShallowBreath && notSpike && (now - lastBreathTime >= DEBOUNCE_TIME)) {
      breathCandidate = true;
      breathCandidateStart = now;
      candidateStartDelta = deltaFlex;
      breathPeakDelta = deltaFlex;
      breathPeakFlex = filteredFlex;   // Luu dinh that theo gia tri Flex_filtered
      breathRisingSamples = 0;
      breathFallingSamples = 0;
    }
  }

  // =====================================================
  // THEO DOI UNG VIEN NHỊP THO
  // Mot nhip hop le can co dang song:
  //   tu muc nghi -> tang len dinh -> giam ve gan muc nghi.
  // Khong chi dua vao peak-drop de tranh nhieu khi cam bien dung yen.
  // =====================================================
  if (breathCandidate) {
    if (deltaFlex > breathPeakDelta) {
      breathPeakDelta = deltaFlex;
    }

    // Peak that cua song tho: lay truc tiep theo gia tri Flex_filtered.
    // Khi bung phong len, Flex cong hon va ADC tang len dinh.
    if (filteredFlex > breathPeakFlex) {
      breathPeakFlex = filteredFlex;
    }

    if (deltaFlex > lastDeltaFlexForDetection + 2) {
      breathRisingSamples++;
    }

    if (deltaFlex + 2 < lastDeltaFlexForDetection) {
      breathFallingSamples++;
    }

    unsigned long duration = now - breathCandidateStart;

    if (duration > BREATH_MAX_DURATION_MS) {
      resetBreathCandidate();

      // Ung vien qua dai thuong la do thay doi tu the / baseline lech.
      // Bam baseline nhanh hon de lan sau khong dem gia.
      baselineFlexF = baselineFlexF * 0.92 + filteredFlex * 0.08;
      baselineFlex = (int)baselineFlexF;
      deltaFlex = abs(filteredFlex - baselineFlex);
      lastDeltaFlexForDetection = deltaFlex;
      return;
    }

    bool validDuration = (duration >= BREATH_MIN_DURATION_MS && duration <= BREATH_MAX_DURATION_MS);
    bool validPeak = (breathPeakDelta >= minPeakThreshold);

    // =====================================================
    // SUA CONG THUC KIEM TRA DINH QUAN TRONG
    // Sai cu: breathPeakDelta - deltaFlex >= minDropThreshold
    // Dung moi: Peak - Flex_filtered >= Nguong_giam
    // Trong do Peak chinh la breathPeakFlex, con Flex_filtered la filteredFlex.
    // Cach nay dung voi thuc te: bung phong len -> ADC tang den dinh,
    // bung xep xuong -> ADC giam ve baseline.
    // =====================================================
   int dropFromPeak = breathPeakDelta - deltaFlex;
bool droppedEnough = (dropFromPeak >= minDropThreshold);

    // Diem quan trong de giam dem gia:
    // Tin hieu phai giam ve gan muc nghi, khong chi giam 1 doan nho tu dinh.
bool returnedNearRest = (deltaFlex <= releaseThreshold + 28);

    // Co it nhat mot doan tang va mot doan giam de xem la song tho that.
   bool waveShapeOk = (breathRisingSamples >= 1 && breathFallingSamples >= 1);

    if (validDuration && validPeak && droppedEnough && returnedNearRest && waveShapeOk) {
      registerBreath(now);
      resetBreathCandidate();

      lastQuietFlexTime = now;
      highDeltaStartTime = 0;

      baselineFlexF = baselineFlexF * 0.985 + filteredFlex * 0.015;
      baselineFlex = (int)baselineFlexF;
      deltaFlex = abs(filteredFlex - baselineFlex);
    }
  }

  lastDeltaFlexForDetection = deltaFlex;

  // =====================================================
  // KHONG CON TINH RR THEO CUA SO 30 GIAY
  // Ban cu: currentRR = breathCount * 2 sau moi 30 giay.
  // Ban moi: RR da duoc cap nhat ngay trong registerBreath()
  // bang cong thuc RR = 60000 / T.
  // Do do khoi nay chi reset bien dem phu, khong ghi de currentRR.
  // =====================================================
  if (now - rrWindowStart >= RR_WINDOW_MS) {
    rrWindowUpdated = true;

    Serial.print("RR hien tai theo chu ky tho = ");
    if (getRRDisplay() > 0) {
      Serial.print(getRRDisplay());
      Serial.println(" lan/phut");
    } else {
      Serial.println("---");
    }

    breathCount = 0;
    rrWindowStart = now;
  }
}

bool isRRValueValid(int rr) {
  return (rr >= RR_MIN_VALID && rr <= RR_MAX_VALID);
}

String getRRMinuteCounterText() {
  // Hien thi so nhip Flex da dem duoc trong cua so 1 phut hien tai.
  // Vi du: 1/1 phut, 2/1 phut,... Het 1 phut se reset lai.
  if (rrTestWindowStart == 0 || !rrSessionConfirmed) return "---";
  return String(rrTestBreathCount) + "/1 phut";
}

unsigned long getRRWindowElapsedSec() {
  if (rrTestWindowStart == 0) return 0;
  unsigned long elapsed = (millis() - rrTestWindowStart) / 1000UL;
  if (elapsed > 60) elapsed = 60;
  return elapsed;
}


int getRRDisplay() {
  unsigned long now = millis();

  // RR nhanh duoc hien neu nam trong gioi han 1-60 bpm.
  // Viec dem nhip khong bi khoa theo muc RR thap; RR thap se duoc xu ly o phan canh bao.
  if (rrSessionConfirmed && instantRRValid && lastBreathTime > 0 && validBreathStreak >= MIN_BREATHS_FOR_RR) {
    if (now - lastBreathTime <= RR_INSTANT_TIMEOUT_MS) {
      if (isRRValueValid(instantRR)) return instantRR;
    } else {
      resetRRInstant();
    }
  }


  // RR chinh thuc trong cua so 30s cung duoc hien neu co gia tri 1-60 bpm.
  // Neu RR < 6, he thong khong bo qua ma danh dau la RR rat thap;
  // chi nang canh bao manh khi tinh trang nay lap lai de tranh nhieu.
  if (rrSessionConfirmed && currentRR > 0 && lastRRUpdateTime > 0) {
    if (now - lastRRUpdateTime <= RR_OFFICIAL_TIMEOUT_MS) {
      if (isRRValueValid(currentRR)) return currentRR;
    } else {
      currentRR = 0;
    }
  }


  return 0;
}


int getRRForFastHighAlert() {
  unsigned long now = millis();


  int rrValue = 0;


  if (rrSessionConfirmed && currentRR > 0 && lastRRUpdateTime > 0) {
    if (now - lastRRUpdateTime <= RR_OFFICIAL_TIMEOUT_MS) {
      if (isRRValueValid(currentRR)) rrValue = currentRR;
    } else {
      currentRR = 0;
    }
  }


  if (rrSessionConfirmed && instantRRValid && lastBreathTime > 0 && validBreathStreak >= MIN_BREATHS_FOR_ALERT) {
    if (now - lastBreathTime <= RR_INSTANT_TIMEOUT_MS) {
      if (isRRValueValid(instantRR) && instantRR > rrValue) {
        rrValue = instantRR;
      }
    } else {
      resetRRInstant();
    }
  }


  return rrValue;
}


// =====================================================
// NTC10K
// =====================================================
float readTemperature() {
  int adcValue = analogRead(NTC_PIN);


  ntcTotal = ntcTotal - ntcReadings[ntcIndex];


  ntcReadings[ntcIndex] = adcValue;


  ntcTotal = ntcTotal + ntcReadings[ntcIndex];


  ntcIndex = (ntcIndex + 1) % NTC_FILTER_SIZE;


  int filteredADC = ntcTotal / NTC_FILTER_SIZE;


  float voltage = filteredADC * (3.3 / 4095.0);


  if (voltage >= 3.3) voltage = 3.29;
  if (voltage <= 0.0) voltage = 0.01;


  // Mạch đang dùng: 3.3V -> NTC -> ADC -> R10K -> GND
  // Công thức đúng cho kiểu mắc này:
  // Vout = Vcc * R10K / (R_NTC + R10K)
  // => R_NTC = R10K * (Vcc - Vout) / Vout
  // Nếu mắc ngược lại 3.3V -> R10K -> ADC -> NTC -> GND
  // thì mới dùng công thức: R_NTC = Vout * R10K / (Vcc - Vout)
  float ntcResistance = SERIES_RESISTOR * (3.3 - voltage) / voltage;


  float tempKelvin = 1.0 / (
    (1.0 / T0) + (1.0 / BETA) * log(ntcResistance / R25)
  );


  float tempCelsius = tempKelvin - 273.15 + tempOffset;

  // Không ép về 32°C nữa vì sẽ che lỗi đo nhiệt độ.
  // Nếu giá trị quá vô lý thì giữ giá trị cũ để tránh nhảy loạn.
  if (isnan(tempCelsius) || tempCelsius < 20.0 || tempCelsius > 50.0) {
    return currentTemp;
  }


  return tempCelsius;
}


void updateTemperatureFast() {
  unsigned long now = millis();


  if (now - lastNTCRead < NTC_READ_INTERVAL_MS) return;


  lastNTCRead = now;
  currentTemp = readTemperature();
}


// =====================================================
// MAX30102
// =====================================================
bool initMAX30102() {
  Serial.println("Khoi dong MAX30102...");
  Serial.println("MAX I2C: SDA=GPIO10 | SCL=GPIO9 | dia chi=0x57");

  max30102_found = false;
  max30102_ok = false;
  currentHR = 0;
  currentSpO2 = 0;
  lastValidMaxCurrentTime = 0;
  maxFingerPresent = false;
  maxConnectedButNoValue = false;
  currentMAXRedRaw = 0;
  currentMAXIRRaw = 0;

  Wire.end();
  delay(300);

  Wire.begin(MAX_SDA, MAX_SCL);
  Wire.setClock(100000);
  delay(1500);  // cho MAX san sang, tranh loi sang den nhung begin FAIL

  for (int i = 0; i < 5; i++) {
    if (MAX30102.begin()) {
      delay(300);
      MAX30102.sensorStartCollect();

      max30102_found = true;
      max30102_ok = false;
      lastValidMaxTime = millis();
      lastMaxKeepAlive = millis();
      maxNoValidStartTime = millis();
      lastMaxRestartAttempt = millis();

      Serial.println("MAX30102 OK");
      return true;
    }

    Serial.print("Thu lai MAX30102 lan ");
    Serial.println(i + 1);
    delay(800);
  }

  max30102_found = false;
  max30102_ok = false;
  lastMaxRestartAttempt = millis();
  Serial.println("MAX30102 FAIL");
  return false;
}

void restartMAX30102() {
  unsigned long now = millis();

  // Neu MAX dang loi, khong restart lien tuc moi vong lap.
  // Restart lien tuc lam Serial khung va MAX kho bat lai.
  if (lastMaxRestartAttempt > 0 && now - lastMaxRestartAttempt < MAX_NO_VALID_RESTART_MS) {
    return;
  }

  lastMaxRestartAttempt = now;

  Serial.println("MAX30102: thu khoi dong lai cham");

  max30102_found = false;
  max30102_ok = false;
  currentHR = 0;
  currentSpO2 = 0;
  lastValidMaxCurrentTime = 0;
  maxFingerPresent = false;
  maxConnectedButNoValue = false;
  currentMAXRedRaw = 0;
  currentMAXIRRaw = 0;

  Wire.end();
  delay(300);

  Wire.begin(MAX_SDA, MAX_SCL);
  Wire.setClock(100000);
  delay(1200);

  if (MAX30102.begin()) {
    delay(300);
    MAX30102.sensorStartCollect();

    max30102_found = true;
    max30102_ok = false;
    lastValidMaxTime = now;
    lastMaxKeepAlive = now;
    maxNoValidStartTime = now;

    Serial.println("MAX30102 restart OK");
  } else {
    max30102_found = false;
    max30102_ok = false;
    Serial.println("MAX30102 restart FAIL - se thu lai sau 45 giay");
  }
}


void keepMAX30102Alive() {
  unsigned long now = millis();


  if (!max30102_found) {
    restartMAX30102();
    return;
  }


  if (now - lastMaxKeepAlive >= MAX_KEEP_ALIVE_INTERVAL_MS) {
    lastMaxKeepAlive = now;
    MAX30102.sensorStartCollect();
  }
}



bool readMAX30102Raw(long &red, long &ir) {
  // Doc 1 mau RAW tu FIFO DATA cua MAX30102.
  // Thu tu 6 byte thuong la RED[18bit] + IR[18bit].
  // Dung de phan biet co dat tay hay khong, tranh hien SpO2/HR cu.
  red = 0;
  ir = 0;

  Wire.beginTransmission(MAX_I2C_ADDR);
  Wire.write(0x07); // FIFO_DATA register
  if (Wire.endTransmission(false) != 0) {
    return false;
  }

  uint8_t n = Wire.requestFrom(MAX_I2C_ADDR, 6);
  if (n < 6) {
    while (Wire.available()) Wire.read();
    return false;
  }

  uint8_t b0 = Wire.read();
  uint8_t b1 = Wire.read();
  uint8_t b2 = Wire.read();
  uint8_t b3 = Wire.read();
  uint8_t b4 = Wire.read();
  uint8_t b5 = Wire.read();

  red = ((long)(b0 & 0x03) << 16) | ((long)b1 << 8) | b2;
  ir  = ((long)(b3 & 0x03) << 16) | ((long)b4 << 8) | b5;

  return true;
}

void updateHRandSpO2() {
  unsigned long now = millis();

  if (now - lastMaxRead < MAX_READ_INTERVAL_MS) return;
  lastMaxRead = now;

  if (!max30102_found) {
    currentHR = 0;
    currentSpO2 = 0;
    lastValidMaxCurrentTime = 0;
    maxFingerPresent = false;
    maxConnectedButNoValue = false;
    max30102_ok = false;
    restartMAX30102();
    return;
  }

  // 1) Cap nhat RAW de hien thi/chan doan.
  long redRaw = 0;
  long irRaw = 0;
  bool rawOk = readMAX30102Raw(redRaw, irRaw);

  bool rawLooksLikeFinger = false;
  bool rawLooksStuckNoFinger = false;

  if (rawOk) {
    currentMAXRedRaw = redRaw;
    currentMAXIRRaw = irRaw;

    bool irStuckNoFinger = (abs(irRaw - MAX_NO_FINGER_STUCK_VALUE) <= MAX_NO_FINGER_STUCK_MARGIN);
    bool redStuckNoFinger = (abs(redRaw - MAX_NO_FINGER_STUCK_VALUE) <= MAX_NO_FINGER_STUCK_MARGIN);

    rawLooksStuckNoFinger = (irStuckNoFinger && redStuckNoFinger);
    rawLooksLikeFinger = (irRaw >= MAX_FINGER_IR_THRESHOLD && !rawLooksStuckNoFinger);
  }

  // 2) V47: van goi thu vien tinh HR/SpO2 ke ca khi RAW dang quanh 65536.
  // Ly do: voi mot so module DFRobot, RAW FIFO doc truc tiep co the gan nhu dung yen,
  // nhung ham getHeartbeatSPO2() van co the tra ket qua sau vai giay dat tay.
  MAX30102.getHeartbeatSPO2();

  int hr = MAX30102._sHeartbeatSPO2.Heartbeat;
  int spo2 = MAX30102._sHeartbeatSPO2.SPO2;

  bool validMaxValue = (hr >= 35 && hr <= 220 && spo2 >= 70 && spo2 <= 100);

  if (validMaxValue) {
    currentHR = hr;
    currentSpO2 = spo2;

    max30102_ok = true;
    maxFingerPresent = true;
    maxConnectedButNoValue = false;

    lastValidMaxTime = now;
    lastValidMaxCurrentTime = now;
    maxNoValidStartTime = 0;
    return;
  }

  // 3) Chua co HR/SpO2 hop le.
  // Neu RAW cho thay kha nang co tay, hien trang thai "co ket noi - dang doi tin hieu".
  // Neu RAW bi ket 655xx, KHONG restart lien tuc; module dang OK nhung chua co chi so.
  max30102_ok = false;
  maxFingerPresent = false;
  maxConnectedButNoValue = (rawLooksLikeFinger || rawLooksStuckNoFinger || rawOk);

  if (lastValidMaxCurrentTime == 0 || now - lastValidMaxCurrentTime > MAX_CURRENT_HOLD_MS) {
    currentHR = 0;
    currentSpO2 = 0;
  }

  if (maxNoValidStartTime == 0) maxNoValidStartTime = now;

  // V47: neu MAX da begin OK thi khong restart chi vi chua dat tay/chua co HR SpO2.
  // Chi goi sensorStartCollect rat cham de giu che do do, tranh khung serial/app.
  if (maxNoValidStartTime > 0 && now - maxNoValidStartTime > MAX_NO_VALID_RESTART_MS) {
    Serial.println("MAX30102: da ket noi nhung chua co HR/SpO2 hop le >45s, khoi dong lai che do do");
    MAX30102.sensorStartCollect();
    maxNoValidStartTime = now;
  }
}

// =====================================================
// RR LOW REPEAT
// =====================================================
void updateRRLowRepeatCounters() {
  if (!rrWindowUpdated) return;


  rrWindowUpdated = false;


  // RR 1-5 bpm: van ghi nhan vi day co the la tho rat cham.
  // Nhung de tranh nhieu do Flex bat thieu nhip, chi canh bao nang khi lap lai.
  if (currentRR >= 1 && currentRR <= 5) {
    rrVeryLowRepeat++;
  } else {
    rrVeryLowRepeat = 0;
  }


  if (currentRR >= 8 && currentRR <= 11) {
    rrLowWarnRepeat++;
  } else {
    rrLowWarnRepeat = 0;
  }


  if (currentRR >= 6 && currentRR <= 7) {
    rrLowHighRepeat++;
  } else {
    rrLowHighRepeat = 0;
  }


  if (currentRR == 0) {
    rrLowWarnRepeat = 0;
    rrLowHighRepeat = 0;
    rrVeryLowRepeat = 0;
  }
}


// =====================================================
// NGUONG CANH BAO THAM KHAO Y KHOA CHO COPD
// - SpO2 88-92%: tham khao GOLD/NICE cho benh nhan COPD co nguy co tang CO2.
// - RR, HR, nhiet do: tham khao cach phan tang dau hieu sinh ton cua NEWS2.
// Luu y: He thong KHONG ap dung NEWS2 day du vi chua do huyet ap,
// y thuc va tinh trang tho oxy.
// =====================================================
int getRRLevelMedical(int rr) {
  if (rr <= 0) return -1;

  if (rr <= 8 || rr >= 31) return 3;
  if ((rr >= 9 && rr <= 11) || (rr >= 25 && rr <= 30)) return 2;
  if (rr >= 21 && rr <= 24) return 1;
  if (rr >= 12 && rr <= 20) return 0;

  return 1;
}

int getSpo2LevelCOPD(int spo2) {
  if (spo2 <= 0) return -1;

  if (spo2 <= 85) return 3;
  if ((spo2 >= 86 && spo2 <= 87) || spo2 >= 95) return 2;
  if (spo2 >= 93 && spo2 <= 94) return 1;
  if (spo2 >= 88 && spo2 <= 92) return 0;

  return 1;
}

int getHRLevelMedical(int hr) {
  if (hr <= 0) return -1;

  if (hr <= 40 || hr >= 131) return 3;
  if ((hr >= 41 && hr <= 50) || (hr >= 111 && hr <= 130)) return 2;
  if (hr >= 91 && hr <= 110) return 1;
  if (hr >= 51 && hr <= 90) return 0;

  return 1;
}

int getTempLevelMedical(float temp) {
  if (temp < 20.0 || temp > 50.0) return -1;

  if (temp <= 35.0) return 3;
  if ((temp >= 35.1 && temp <= 35.9) || temp >= 39.1) return 2;
  if (temp >= 38.1 && temp <= 39.0) return 1;
  if (temp >= 36.0 && temp <= 38.0) return 0;

  return 1;
}

String levelCauseText(String name, int level, String valueText) {
  if (level <= 0) return "";

  String s = name + " BAT THUONG (" + valueText + ")";
  if (level == 1) s += " - M1";
  else if (level == 2) s += " - M2";
  else if (level == 3) s += " - M3";
  return s;
}

// =====================================================
// CANH BAO 4 CHI SO
// =====================================================
void evaluateAlert() {
  unsigned long now = millis();

  int rrNowForAlert = getRRDisplay();
  int rrFast = getRRForFastHighAlert();

  // Neu co RR nhanh hop le va du it nhat 3 nhip, uu tien RR nhanh cho canh bao RR cao.
  if (rrFast > 0) {
    rrNowForAlert = rrFast;
  }

  int newAlertLevel = 0;
  String causes = "";
  alertLevel = 0;
  alertMessage = "";

  // Neu RR ve lai >=6 thi xoa bo dem RR thap cu de tranh giu canh bao sai.
  if (rrNowForAlert >= 6) {
    rrVeryLowRepeat = 0;
    rrLowWarnRepeat = 0;
    rrLowHighRepeat = 0;
  }

  // Chua du 4 chi so thi khong ket luan canh bao.
  if (!isAllVitalsReadyForCurrent()) {
    alertLevel = 0;
    alertMessage = "CHUA DU 4 CHI SO - KHONG KET LUAN CANH BAO | THIEU: " + missingVitalsText();
    return;
  }

  // =====================================================
  // DANH GIA THEO BO NGUONG M0-M3 THAM KHAO GOLD/NICE/NEWS2
  // =====================================================
  int rrLevel = getRRLevelMedical(rrNowForAlert);
  int spo2Level = getSpo2LevelCOPD(currentSpO2);
  int hrLevel = getHRLevelMedical(currentHR);
  int tempLevel = getTempLevelMedical(currentTemp);

  if (rrLevel < 0 || spo2Level < 0 || hrLevel < 0 || tempLevel < 0) {
    alertLevel = 0;
    alertMessage = "DU LIEU KHONG HOP LE - KHONG KET LUAN CANH BAO | THIEU: " + missingVitalsText();
    return;
  }

  newAlertLevel = max(max(rrLevel, spo2Level), max(hrLevel, tempLevel));

  if (rrLevel > 0) {
    addCause(causes, levelCauseText("RR", rrLevel, String(rrNowForAlert) + " lan/phut"));
  }

  if (spo2Level > 0) {
    addCause(causes, levelCauseText("SpO2", spo2Level, String(currentSpO2) + " %"));
  }

  if (hrLevel > 0) {
    addCause(causes, levelCauseText("HR", hrLevel, String(currentHR) + " lan/phut"));
  }

  if (tempLevel > 0) {
    addCause(causes, levelCauseText("Nhiet do", tempLevel, String(currentTemp, 1) + " C"));
  }

  // =====================================================
  // CANH BAO KET HOP - UU TIEN COPD
  // =====================================================
  if (rrNowForAlert >= 25 && currentSpO2 <= 87) {
    applyAlert(3, "RR CAO + SpO2 THAP", newAlertLevel, causes);
  }
  else if (rrNowForAlert >= 21 && currentSpO2 <= 87) {
    applyAlert(2, "RR TANG + SpO2 THAP", newAlertLevel, causes);
  }

  if (rrNowForAlert >= 25 && currentHR >= 111) {
    applyAlert(2, "RR CAO + HR TANG", newAlertLevel, causes);
  }

  if (currentSpO2 <= 87 && currentHR >= 111) {
    applyAlert(2, "SpO2 THAP + HR TANG", newAlertLevel, causes);
  }

  // =====================================================
  // KET LUAN BINH THUONG
  // =====================================================
  if (causes.length() == 0) {
    causes = "DU 4 CHI SO - BINH THUONG THEO BO NGUONG COPD M0-M3";
    newAlertLevel = 0;
  }

  alertLevel = newAlertLevel;
  alertMessage = causes;

  beepAlert(alertLevel);
}

// =====================================================
// CANH BAO SOM TRUOC 5 PHUT - XU HUONG 4 CHI SO
// Giai thich:
// - 3 phut dau sau khi co du 4 chi so: chi thu thap du lieu nen va on dinh cam bien.
// - Trong 3 phut nay, khong dua ra ket luan canh bao som de tranh du bao sai.
// - Canh bao hien tai van hoat dong binh thuong trong luc cho 3 phut.
// - Sau 3 phut va 2 phut thu du lieu ngam, he thong du bao nguy co trong 5 phut tiep theo.
// =====================================================
bool isDeviceWornForEarly() {
  // Chi can co dau hieu dang deo cam bien thi bat dau dem 3 phut.
  // Khong bat buoc RR phai luon hien vi RR de bi --- trong qua trinh test.
  int rr = getRRDisplay();
  bool rrSeen = (rr > 0);
  bool maxSeen = isMaxReady();
  bool tempSeen = isTemperatureReady();

  if (rrSeen || maxSeen || tempSeen) {
    earlyLastAnySensorTime = millis();
    return true;
  }

  if (earlyLastAnySensorTime > 0 && millis() - earlyLastAnySensorTime <= EARLY_DEVICE_OFF_RESET_MS) {
    return true;
  }

  return false;
}


bool getEarlyVitalsTolerant(int &rr, int &spo2, int &hr, float &temp) {
  unsigned long now = millis();

  int rrNow = getRRDisplay();
  if (rrNow > 0) {
    earlyLastRR = rrNow;
    earlyLastRRTime = now;
  }

  if (isMaxReady()) {
    earlyLastSpO2 = currentSpO2;
    earlyLastHR = currentHR;
    earlyLastMaxTime = now;
  }

  if (isTemperatureReady()) {
    earlyLastTemp = currentTemp;
    earlyLastTempTime = now;
  }

  bool rrOk = (earlyLastRR > 0 && earlyLastRRTime > 0 && now - earlyLastRRTime <= EARLY_RR_HOLD_MS);
  bool maxOk = (earlyLastSpO2 > 0 && earlyLastHR > 0 && earlyLastMaxTime > 0 && now - earlyLastMaxTime <= EARLY_MAX_HOLD_MS);
  bool tempOk = (earlyLastTemp >= 34.0 && earlyLastTemp <= 42.0 && earlyLastTempTime > 0 && now - earlyLastTempTime <= EARLY_TEMP_HOLD_MS);

  if (!rrOk || !maxOk || !tempOk) {
    rr = 0;
    spo2 = 0;
    hr = 0;
    temp = 0.0;
    return false;
  }

  rr = earlyLastRR;
  spo2 = earlyLastSpO2;
  hr = earlyLastHR;
  temp = earlyLastTemp;
  return true;
}


bool isAllVitalsReadyForEarly() {
  int rr, spo2, hr;
  float temp;
  return getEarlyVitalsTolerant(rr, spo2, hr, temp);
}


void clearEarlyPredictionValues() {
  rrTrendPerMin = 0.0;
  spo2TrendPerMin = 0.0;
  hrTrendPerMin = 0.0;
  tempTrendPerMin = 0.0;

  rrPred2Min = 0.0;
  rrPred5Min = 0.0;
  spo2Pred2Min = 0.0;
  spo2Pred5Min = 0.0;
  hrPred2Min = 0.0;
  hrPred5Min = 0.0;
  tempPred2Min = 0.0;
  tempPred5Min = 0.0;
}


void resetEarlyWarning(String msg) {
  // Chi reset ve giai doan 3 phut dau neu CHUA hoan thanh on dinh ban dau.
  // Sau khi da on dinh 3 phut dau, mat tin hieu ngan se KHONG quay lai dem 3 phut.
  if (!earlyInitialStabilized) {
    vitalBufferIndex = 0;
    vitalBufferCount = 0;
    earlyStableStart = 0;
    earlyInitialCompletedTime = 0;
    earlyLastPredictTime = 0;
    earlyPredictionCount = 0;
    earlyNextPredictLeftSec = 0;
    earlyStableLeftSec = 180;
  } else {
    earlyStableLeftSec = 0;
  }

  earlyPredictReady = false;
  earlyWarningLevel = 0;
  earlyWarningMessage = msg;
  earlyValidSamplesLast90 = 0;
  earlyValidSamplesPrev90 = 0;
  earlyTotalSamplesLast90 = 0;
  earlyMissingRRLast90 = 0;
  earlyMissingSpO2Last90 = 0;
  earlyMissingHRLast90 = 0;
  earlyMissingTempLast90 = 0;

  if (!earlyInitialStabilized) {
    earlyWarningConclusion = "CHUA KET LUAN SOM";
  } else {
    earlyWarningConclusion = "CHUA KET LUAN SOM";
  }

  clearEarlyPredictionValues();
}


bool pushVitalSample(unsigned long now) {
  // Ham nay luu 1 mau moi moi giay cho canh bao som.
  // LUU Y QUAN TRONG:
  // - SpO2/HR tu MAX30102 co the bi thu vien tra ve loi trong vai giay
  //   du tay van dat tren cam bien.
  // - Vi vay canh bao som khong dem mat mau dua tren gia tri "tuc thoi" qua gat.
  // - Mau duoc xem la hop le neu con gia tri hop le gan nhat trong gioi han HOLD.
  // - Cach nay khong lam Flex de dem nhịp gia, vi thuat toan dem RR van giu dieu kien tang -> dinh -> giam.

  int rr = 0;
  int spo2 = 0;
  int hr = 0;
  float temp = 0.0;

  bool tolerantOk = getEarlyVitalsTolerant(rr, spo2, hr, temp);

  // Cac co nay dung de dem mat du lieu trong 2 phut sau khi da ap dung co che giu ngan han.
  // Neu cam bien chi chap chon ngan han nhung van duoc deo lien tuc thi khong khoa canh bao som.
  bool rrForEarlyOk = (rr > 0);
  bool spo2ForEarlyOk = (spo2 > 0);
  bool hrForEarlyOk = (hr > 0);
  bool tempForEarlyOk = (temp >= 32.0 && temp <= 42.0);

  vitalBuffer[vitalBufferIndex].t = now;
  vitalBuffer[vitalBufferIndex].rr = rr;
  vitalBuffer[vitalBufferIndex].spo2 = spo2;
  vitalBuffer[vitalBufferIndex].hr = hr;
  vitalBuffer[vitalBufferIndex].temp = temp;
  vitalBuffer[vitalBufferIndex].valid = tolerantOk;
  vitalBuffer[vitalBufferIndex].rrRawOk = rrForEarlyOk;
  vitalBuffer[vitalBufferIndex].spo2RawOk = spo2ForEarlyOk;
  vitalBuffer[vitalBufferIndex].hrRawOk = hrForEarlyOk;
  vitalBuffer[vitalBufferIndex].tempRawOk = tempForEarlyOk;

  vitalBufferIndex = (vitalBufferIndex + 1) % EARLY_BUFFER_SIZE;
  if (vitalBufferCount < EARLY_BUFFER_SIZE) {
    vitalBufferCount++;
  }

  return tolerantOk;
}


bool averageWindow(unsigned long now, unsigned long minAgeMs, unsigned long maxAgeMs,
                   float &avgRR, float &avgSpO2, float &avgHR, float &avgTemp, int &count) {
  float sumRR = 0.0;
  float sumSpO2 = 0.0;
  float sumHR = 0.0;
  float sumTemp = 0.0;
  count = 0;

  for (int i = 0; i < vitalBufferCount; i++) {
    if (!vitalBuffer[i].valid || vitalBuffer[i].t == 0) continue;
    if (now < vitalBuffer[i].t) continue;

    unsigned long age = now - vitalBuffer[i].t;

    if (age >= minAgeMs && age < maxAgeMs) {
      sumRR += vitalBuffer[i].rr;
      sumSpO2 += vitalBuffer[i].spo2;
      sumHR += vitalBuffer[i].hr;
      sumTemp += vitalBuffer[i].temp;
      count++;
    }
  }

  // Chi can toi thieu 10 mau hop le trong cua so de tranh bi ket o "chua du du lieu".
  // Moi mau duoc lay 1 giay/lần.
  if (count < 10) {
    avgRR = 0.0;
    avgSpO2 = 0.0;
    avgHR = 0.0;
    avgTemp = 0.0;
    return false;
  }

  avgRR = sumRR / count;
  avgSpO2 = sumSpO2 / count;
  avgHR = sumHR / count;
  avgTemp = sumTemp / count;
  return true;
}


void countMissingWindow(unsigned long now, unsigned long minAgeMs, unsigned long maxAgeMs,
                        int &total, int &missingRR, int &missingSpO2, int &missingHR, int &missingTemp) {
  total = 0;
  missingRR = 0;
  missingSpO2 = 0;
  missingHR = 0;
  missingTemp = 0;

  for (int i = 0; i < vitalBufferCount; i++) {
    if (vitalBuffer[i].t == 0) continue;
    if (now < vitalBuffer[i].t) continue;

    unsigned long age = now - vitalBuffer[i].t;
    if (age >= minAgeMs && age < maxAgeMs) {
      total++;
      if (!vitalBuffer[i].rrRawOk) missingRR++;
      if (!vitalBuffer[i].spo2RawOk) missingSpO2++;
      if (!vitalBuffer[i].hrRawOk) missingHR++;
      if (!vitalBuffer[i].tempRawOk) missingTemp++;
    }
  }
}


bool isEarlyRRGoneTooLong() {
  // RR la tin hieu theo chu ky nen khong bat buoc moi giay deu co RR moi.
  // Quy tac dung de bao ve: chi khoa canh bao som neu khong co RR hop le qua 60 giay.
  // Cach nay KHONG lam Flex de dem nhịp gia, vi khong thay doi thuat toan dem nhip.
  return (earlyLastRRTime == 0 || millis() - earlyLastRRTime > EARLY_RR_MAX_GAP_FOR_PREDICT_MS);
}


bool isEarlyMissingOverLimit() {
  return (isEarlyRRGoneTooLong() ||
          earlyMissingSpO2Last90 > EARLY_MAX_MISSING_PER_VITAL_120S ||
          earlyMissingHRLast90 > EARLY_MAX_MISSING_PER_VITAL_120S ||
          earlyMissingTempLast90 > EARLY_MAX_MISSING_PER_VITAL_120S);
}


String earlyMissingOverLimitText() {
  String s = "";
  if (isEarlyRRGoneTooLong()) addCause(s, "RR khong co gia tri hop le qua 60 giay");
  if (earlyMissingSpO2Last90 > EARLY_MAX_MISSING_PER_VITAL_120S) addCause(s, "SpO2 mat qua gioi han");
  if (earlyMissingHRLast90 > EARLY_MAX_MISSING_PER_VITAL_120S) addCause(s, "HR mat qua gioi han");
  if (earlyMissingTempLast90 > EARLY_MAX_MISSING_PER_VITAL_120S) addCause(s, "Nhiet do mat qua gioi han");
  if (s.length() == 0) return "KHONG";
  return s;
}


void applyEarlyAlert(int level, String cause, int &newLevel, String &causes) {
  if (level > newLevel) {
    newLevel = level;
  }
  addCause(causes, cause);
}


String buildEarlyConclusion(int level) {
  if (level == 0) {
    return "KET LUAN SOM: Xu huong on dinh, chua phat hien nguy co bat thuong trong 5 phut toi.";
  }

  if (level == 1) {
    return "KET LUAN SOM: Co dau hieu nguy co nhe trong 5 phut toi. Can theo doi sat, nghi ngoi va kiem tra lai cam bien.";
  }

  if (level == 2) {
    return "KET LUAN SOM: Nguy co cao trong 5 phut toi. Can bao nguoi cham soc, do lai chi so va chuan bi lien he y te neu khong cai thien.";
  }

  return "KET LUAN SOM: Nguy co rat cao/SOS trong 5 phut toi. Can xu ly kip thoi, lien he nguoi cham soc/y te hoac den co so y te gan nhat.";
}


void evaluateEarlyWarningRules() {
  int newEarlyLevel = 0;
  String earlyCauses = "";

  int rrPredRound = (int)round(rrPred5Min);
  int spo2PredRound = (int)round(spo2Pred5Min);
  int hrPredRound = (int)round(hrPred5Min);

  int rrLevel = getRRLevelMedical(rrPredRound);
  int spo2Level = getSpo2LevelCOPD(spo2PredRound);
  int hrLevel = getHRLevelMedical(hrPredRound);
  int tempLevel = getTempLevelMedical(tempPred5Min);

  if (rrLevel > 0) applyEarlyAlert(rrLevel, "DU BAO RR=" + String(rrPred5Min, 1) + " TRONG 5 PHUT", newEarlyLevel, earlyCauses);
  if (spo2Level > 0) applyEarlyAlert(spo2Level, "DU BAO SpO2=" + String(spo2Pred5Min, 1) + " TRONG 5 PHUT", newEarlyLevel, earlyCauses);
  if (hrLevel > 0) applyEarlyAlert(hrLevel, "DU BAO HR=" + String(hrPred5Min, 1) + " TRONG 5 PHUT", newEarlyLevel, earlyCauses);
  if (tempLevel > 0) applyEarlyAlert(tempLevel, "DU BAO T=" + String(tempPred5Min, 1) + " TRONG 5 PHUT", newEarlyLevel, earlyCauses);

  // Canh bao ket hop theo huong COPD: SpO2 giam kem RR/HR tang nguy hiem hon tung chi so rieng le.
  if (spo2Pred5Min <= 87.0 && rrPred5Min >= 25.0) {
    applyEarlyAlert(3, "DU BAO RR CAO + SpO2 THAP", newEarlyLevel, earlyCauses);
  } else if (spo2Pred5Min <= 87.0 && rrPred5Min >= 21.0) {
    applyEarlyAlert(2, "DU BAO RR TANG + SpO2 THAP", newEarlyLevel, earlyCauses);
  }

  if (spo2Pred5Min <= 87.0 && hrPred5Min >= 111.0) {
    applyEarlyAlert(2, "DU BAO SpO2 THAP + HR TANG", newEarlyLevel, earlyCauses);
  }

  // Xu huong xau: uu tien khi SpO2 dang giam va RR/HR dang tang.
  if (spo2TrendPerMin <= -0.5 && rrTrendPerMin >= 1.0 && hrTrendPerMin >= 2.0) {
    applyEarlyAlert(3, "XU HUONG XAU: SpO2 GIAM + RR TANG + HR TANG", newEarlyLevel, earlyCauses);
  } else if (spo2TrendPerMin <= -0.3 && rrTrendPerMin >= 0.8) {
    applyEarlyAlert(2, "XU HUONG XAU: SpO2 GIAM + RR TANG", newEarlyLevel, earlyCauses);
  }

  if (earlyCauses.length() == 0) {
    earlyCauses = "XU HUONG ON DINH - CHUA THAY NGUY CO 5 PHUT TOI";
  }

  earlyPredictReady = true;
  earlyWarningLevel = newEarlyLevel;
  earlyWarningMessage = earlyCauses;
  earlyWarningConclusion = buildEarlyConclusion(newEarlyLevel);
}


void evaluateEarlyWarning() {
  unsigned long now = millis();

  if (now - lastEarlySample < EARLY_SAMPLE_INTERVAL_MS) return;
  lastEarlySample = now;

  bool deviceWorn = isDeviceWornForEarly();
  bool readyNow = isAllVitalsReadyForEarly();

  // Neu thao het cam bien qua lau thi moi reset lai tu dau.
  // Khong reset giai doan on dinh chi vi RR tam thoi bi ---.
  if (!deviceWorn) {
    // Chi khi thao/mat TOAN BO cam bien qua lau moi khoi dong lai tu dau.
    // Truong hop nay khac voi RR=--- ngan han.
    earlyInitialStabilized = false;
    resetEarlyWarning("CHO DEO CAM BIEN");
    return;
  }

  // GIAI DOAN 1: 3 PHUT DAU SAU KHI DEO CAM BIEN
  // Dong ho on dinh chi chay mot lan, khong quay lai giai doan on dinh khi RR mat ngan.
  if (!earlyInitialStabilized) {
    if (earlyStableStart == 0) {
      earlyStableStart = now;
    }

    if (readyNow) {
      pushVitalSample(now);
    }

    unsigned long stableTime = now - earlyStableStart;
    if (stableTime < EARLY_STABILIZATION_MS) {
      earlyStableLeftSec = (EARLY_STABILIZATION_MS - stableTime + 999) / 1000;
      earlyPredictReady = false;
      earlyWarningLevel = 0;
      earlyWarningMessage = "DANG ON DINH CAM BIEN 3 PHUT DAU";
      earlyWarningConclusion = "CHUA KET LUAN SOM";
      clearEarlyPredictionValues();
      return;
    }

    // Da het 3 phut dau. Tu luc nay tro di KHONG reset lai 3 phut vi RR=--- ngan han.
    earlyInitialStabilized = true;
    earlyInitialCompletedTime = now;
    earlyLastPredictTime = 0;
    earlyPredictionCount = 0;
    earlyNextPredictLeftSec = EARLY_ANALYSIS_MS / 1000;
    earlyStableLeftSec = 0;
    earlyPredictReady = false;
    earlyWarningLevel = 0;
    earlyWarningMessage = "DANG THU DU LIEU NGAM 2P";
    earlyWarningConclusion = "CHUA KET LUAN SOM";
    clearEarlyPredictionValues();
    return;
  }

  // GIAI DOAN 2: SAU 3 PHUT DAU, THU DU LIEU NGAM 2P
  // Moi giay deu luu 1 mau de dem so lan tung chi so bi mat.
  // RR/SpO2/HR/T mat ngan han van co the dung gia tri hop le gan nhat,
  // nhung neu bat ky chi so nao mat >15 lan trong 2 phut thi KHONG dua ra canh bao som.
  pushVitalSample(now);

  if (earlyInitialCompletedTime > 0 && now - earlyInitialCompletedTime < EARLY_ANALYSIS_MS) {
    unsigned long left = EARLY_ANALYSIS_MS - (now - earlyInitialCompletedTime);
    earlyNextPredictLeftSec = (left + 999) / 1000;
    earlyPredictReady = false;
    earlyWarningLevel = 0;
    earlyWarningMessage = "DANG THU DU LIEU NGAM 2P";
    earlyWarningConclusion = "CHUA KET LUAN SOM";
    clearEarlyPredictionValues();
    return;
  }

  // Da co du 2 phut du lieu moi nhat. Tu day tro di chi tinh toan va in ket qua du bao MOI moi 2 phut/lần.
  // Giua hai lan cap nhat, van tiep tuc thu mau moi nhung giu ket qua du bao gan nhat.
  if (earlyLastPredictTime > 0 && now - earlyLastPredictTime < EARLY_PREDICT_INTERVAL_MS) {
    unsigned long left = EARLY_PREDICT_INTERVAL_MS - (now - earlyLastPredictTime);
    earlyNextPredictLeftSec = (left + 999) / 1000;
    return;
  }
  earlyNextPredictLeftSec = 0;

  float rrNowAvg, spo2NowAvg, hrNowAvg, tempNowAvg;
  float rrPrev, spo2Prev, hrPrev, tempPrev;
  int countNow = 0;
  int countPrev = 0;

  bool okNow = averageWindow(now, 0, EARLY_ANALYSIS_MS, rrNowAvg, spo2NowAvg, hrNowAvg, tempNowAvg, countNow);
  bool okPrev = averageWindow(now, EARLY_ANALYSIS_MS, EARLY_ANALYSIS_MS * 2, rrPrev, spo2Prev, hrPrev, tempPrev, countPrev);

  earlyValidSamplesLast90 = countNow;
  earlyValidSamplesPrev90 = countPrev;

  countMissingWindow(now, 0, EARLY_ANALYSIS_MS,
                     earlyTotalSamplesLast90,
                     earlyMissingRRLast90,
                     earlyMissingSpO2Last90,
                     earlyMissingHRLast90,
                     earlyMissingTempLast90);

  // Trong 2 phut, neu bat ky chi so nao bi mat >15 lan thi KHONG dua ra canh bao som.
  // Dieu nay tranh du bao sai khi cam bien chap chon qua nhieu.
  if (isEarlyMissingOverLimit()) {
    earlyLastPredictTime = now;
    earlyPredictionCount++;
    earlyPredictReady = false;
    earlyWarningLevel = 0;
    earlyWarningMessage = "KHONG DU BAO: " + earlyMissingOverLimitText();
    earlyWarningConclusion = "CHUA KET LUAN SOM - DU LIEU CAM BIEN KHONG ON DINH";
    clearEarlyPredictionValues();
    return;
  }

  // 2 phut co khoang 90 mau. Chi can du 30 mau hop le de du bao.
  // RR=--- vai lan KHONG lam mat du bao, neu khong vuot qua 15 lan/2 phut.
  if (!okNow || countNow < EARLY_MIN_VALID_SAMPLES_120S) {
    earlyLastPredictTime = now;
    earlyPredictionCount++;
    earlyPredictReady = false;
    earlyWarningLevel = 0;
    earlyWarningMessage = "CHUA DU MAU HOP LE DE DU BAO SOM";
    earlyWarningConclusion = "CHUA KET LUAN SOM";
    clearEarlyPredictionValues();
    return;
  }

  float rrNow = rrNowAvg;
  float spo2Now = spo2NowAvg;
  float hrNow = hrNowAvg;
  float tempNow = tempNowAvg;

  if (okPrev && countPrev >= EARLY_MIN_VALID_SAMPLES_120S) {
    float analysisMinutes = EARLY_ANALYSIS_MS / 60000.0;
    rrTrendPerMin = (rrNow - rrPrev) / analysisMinutes;
    spo2TrendPerMin = (spo2Now - spo2Prev) / analysisMinutes;
    hrTrendPerMin = (hrNow - hrPrev) / analysisMinutes;
    tempTrendPerMin = (tempNow - tempPrev) / analysisMinutes;
  } else {
    rrTrendPerMin = 0.0;
    spo2TrendPerMin = 0.0;
    hrTrendPerMin = 0.0;
    tempTrendPerMin = 0.0;
  }

  // Gioi han toc do thay doi de tranh du bao qua da khi cam bien nhieu.
  // Đây là giới hạn kỹ thuật bảo vệ, không phải kết luận y khoa.
  rrTrendPerMin = constrain(rrTrendPerMin, -4.0, 4.0);
  spo2TrendPerMin = constrain(spo2TrendPerMin, -3.0, 1.0);
  hrTrendPerMin = constrain(hrTrendPerMin, -12.0, 12.0);
  tempTrendPerMin = constrain(tempTrendPerMin, -0.5, 0.5);

  rrPred2Min = rrNow + rrTrendPerMin * 2.0;
  rrPred5Min = rrNow + rrTrendPerMin * 5.0;

  spo2Pred2Min = spo2Now + spo2TrendPerMin * 2.0;
  spo2Pred5Min = spo2Now + spo2TrendPerMin * 5.0;

  hrPred2Min = hrNow + hrTrendPerMin * 2.0;
  hrPred5Min = hrNow + hrTrendPerMin * 5.0;

  tempPred2Min = tempNow + tempTrendPerMin * 2.0;
  tempPred5Min = tempNow + tempTrendPerMin * 5.0;

  if (rrPred2Min < 0) rrPred2Min = 0;
  if (rrPred5Min < 0) rrPred5Min = 0;
  if (spo2Pred2Min < 0) spo2Pred2Min = 0;
  if (spo2Pred5Min < 0) spo2Pred5Min = 0;
  if (spo2Pred2Min > 100) spo2Pred2Min = 100;
  if (spo2Pred5Min > 100) spo2Pred5Min = 100;
  if (hrPred2Min < 0) hrPred2Min = 0;
  if (hrPred5Min < 0) hrPred5Min = 0;

  evaluateEarlyWarningRules();
  earlyLastPredictTime = now;
  earlyPredictionCount++;
}



// =====================================================
// WIFI
// =====================================================
void connectWiFi(bool forceConnect) {
  if (WiFi.status() == WL_CONNECTED) {
    wifiConnected = true;
    return;
  }


  unsigned long now = millis();


  if (!forceConnect && now - lastWiFiRetry < WIFI_RETRY_INTERVAL_MS) {
    wifiConnected = false;
    return;
  }


  lastWiFiRetry = now;


  Serial.print("Dang ket noi WiFi");


  WiFi.disconnect(false);
  delay(200);


  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  // Khi dang chay loop, khong cho WiFi reconnect chan chuong trinh 4-5 giay.
  // Chi setup ban dau moi duoc doi ket noi.
  if (!forceConnect) {
    wifiConnected = false;
    return;
  }

  int attempt = 0;


  while (WiFi.status() != WL_CONNECTED && attempt < 15) {
    delay(300);
    Serial.print(".");
    attempt++;
  }


  if (WiFi.status() == WL_CONNECTED) {
    wifiConnected = true;
    Serial.println(" OK");
  } else {
    wifiConnected = false;
    Serial.println(" FAIL");
  }
}


// =====================================================
// MQTT
// =====================================================
void connectMQTT() {
  if (WiFi.status() != WL_CONNECTED) {
    mqttConnected = false;
    return;
  }

  if (mqttClient.connected()) {
    mqttConnected = true;
    return;
  }

  unsigned long now = millis();
  if (now - lastMQTTRetry < MQTT_RETRY_INTERVAL_MS) {
    mqttConnected = false;
    return;
  }
  lastMQTTRetry = now;

  if (!mqttConfigured) {
    mqttClient.setServer(MQTT_SERVER, MQTT_PORT);
    mqttClient.setKeepAlive(30);
    mqttClient.setSocketTimeout(1);    // giam timeout de khong bi khung 5-6 giay
    mqttClient.setBufferSize(4096);    // du cho JSON rut gon, nhe hon 8192
    mqttConfigured = true;
  }

  String clientId = String(MQTT_CLIENT_ID) + "_" + String((uint32_t)ESP.getEfuseMac(), HEX);

  if (mqttClient.connect(clientId.c_str(), MQTT_USER, MQTT_PASS)) {
    mqttConnected = true;
    Serial.println("MQTT CONNECT: OK");
  } else {
    mqttConnected = false;
    Serial.print("MQTT CONNECT: FAIL, state=");
    Serial.println(mqttClient.state());
  }
}

void sendMQTTData() {
  unsigned long now = millis();


  if (now - lastMQTTSend < MQTT_UPDATE_INTERVAL_MS) return;


  lastMQTTSend = now;


  if (WiFi.status() != WL_CONNECTED) {
    wifiConnected = false;
    mqttConnected = false;
    connectWiFi(false);
    return;
  }


  wifiConnected = true;


  if (!mqttClient.connected()) {
    mqttConnected = false;
    connectMQTT();
  }


  if (!mqttClient.connected()) {
    mqttConnected = false;
    return;
  }


  mqttClient.loop();


  int rrDisplayNow = getRRDisplay();
  bool rrValidNow = isRRValueValid(rrDisplayNow);
  bool maxReadyNow = isMaxReady();
  bool spo2ValidNow = (maxReadyNow && currentSpO2 >= 50 && currentSpO2 <= 100);
  bool hrValidNow = (maxReadyNow && currentHR >= 30 && currentHR <= 240);

  // NTC co the van doc nhiet do moi truong khi khong deo.
  // De tranh giao dien hien sai khi khong deo cam bien, chi hien nhiet do khi he thong
  // dang co dau hieu dang deo it nhat 1 cam bien chinh: Flex co RR hop le hoac MAX co tay.
  bool tempRawValidNow = isTemperatureReady();
  bool tempDisplayNow = (tempRawValidNow && (rrValidNow || maxReadyNow));

  bool fullVitalsReadyNow = (rrValidNow && spo2ValidNow && hrValidNow && tempDisplayNow);
  bool deviceWornNow = (rrValidNow || maxReadyNow || tempDisplayNow);

  int readyValue = fullVitalsReadyNow ? 1 : 0;
  int alertValue = alertLevel;                    // CANH BAO HIEN TAI
  int predictValue = earlyPredictReady ? earlyWarningLevel : 0;


  String json = "{";
  json += "\"device\":\"COPD_01\",";
  json += "\"ready\":" + String(readyValue) + ",";
  json += "\"device_worn\":" + String(deviceWornNow ? 1 : 0) + ",";
  json += "\"rr\":" + String(rrValidNow ? rrDisplayNow : 0) + ",";
  json += "\"rr_text\":\"" + jsonEscape(getRRMinuteCounterText()) + "\",";
  json += "\"rr_count_60s\":" + String(rrTestBreathCount) + ",";
  json += "\"rr_window_elapsed_sec\":" + String(getRRWindowElapsedSec()) + ",";

  if (spo2ValidNow) json += "\"spo2\":" + String(currentSpO2) + ",";
  else json += "\"spo2\":null,";

  if (hrValidNow) json += "\"hr\":" + String(currentHR) + ",";
  else json += "\"hr\":null,";

  if (tempDisplayNow) json += "\"temp\":" + String(currentTemp, 1) + ",";
  else json += "\"temp\":null,";

  json += "\"alert_level\":" + String(alertLevel) + ",";
  json += "\"predict_ready\":" + String(earlyPredictReady ? 1 : 0) + ",";
  json += "\"predict_level\":" + String(predictValue) + ",";
  json += "\"predict_count\":" + String(earlyPredictionCount) + ",";
  json += "\"stable_left_sec\":" + String(earlyStableLeftSec) + ",";
  json += "\"valid_samples_120s\":" + String(earlyValidSamplesLast90) + ",";
  json += "\"rr_pred_5min\":" + String(rrPred5Min, 1) + ",";
  json += "\"spo2_pred_5min\":" + String(spo2Pred5Min, 1) + ",";
  json += "\"hr_pred_5min\":" + String(hrPred5Min, 1) + ",";
  json += "\"temp_pred_5min\":" + String(tempPred5Min, 1) + ",";
  json += "\"wifi\":" + String(WiFi.status() == WL_CONNECTED ? 1 : 0) + ",";
  json += "\"mqtt\":" + String(mqttClient.connected() ? 1 : 0);
  json += "}";

  bool sent = mqttClient.publish(MQTT_TOPIC, json.c_str());
  mqttConnected = sent;

  if (!sent) {
    Serial.print("MQTT PUBLISH: FAIL | len=");
    Serial.print(json.length());
    Serial.print(" | buffer=4096 | state=");
    Serial.println(mqttClient.state());
  }
}



// =====================================================
// THINGSPEAK
// =====================================================
void sendThingSpeakData() {
#if !ENABLE_THINGSPEAK
  return;
#endif

  unsigned long now = millis();


  if (now - lastThingSpeakSend < THINGSPEAK_UPDATE_INTERVAL_MS) return;


  lastThingSpeakSend = now;


  if (WiFi.status() != WL_CONNECTED) {
    wifiConnected = false;
    connectWiFi(false);
    return;
  }


  HTTPClient http;
  http.setTimeout(700);


  String url = String(THINGSPEAK_URL) +
               "?api_key=" + THINGSPEAK_API_KEY +
               "&field1=" + String(getRRDisplay()) +
               "&field2=" + String(isMaxReady() ? currentHR : 0) +
               "&field3=" + String(isMaxReady() ? currentSpO2 : 0) +
               "&field4=" + String(currentTemp, 1) +
               "&field5=" + String(deltaFlex) +
               "&field6=" + String(alertLevel) +
               "&field7=" + String(earlyPredictReady ? earlyWarningLevel : 0) +
               "&field8=" + String(spo2Pred5Min, 1);


  http.begin(url);
  http.GET();
  http.end();
}


// =====================================================
// OLED
// =====================================================
void displayOLED() {
  unsigned long now = millis();

  if (now - lastOLEDUpdate < OLED_UPDATE_INTERVAL_MS) return;
  lastOLEDUpdate = now;

  int rrShow = getRRDisplay();

  // Ket qua canh bao hien tai
  String currentResult;
  if (!isAllVitalsReadyForCurrent()) {
    currentResult = "CHUA DU";
  } else if (alertLevel >= 3) {
    currentResult = "SOS";
  } else if (alertLevel == 2) {
    currentResult = "NGUY CO";
  } else if (alertLevel == 1) {
    currentResult = "THEO DOI";
  } else {
    currentResult = "BINH THUONG";
  }

  // Ket qua canh bao som
  String earlyResult;
  if (!earlyPredictReady) {
    earlyResult = "CHUA SS";
  } else if (earlyWarningLevel >= 3) {
    earlyResult = "SOS";
  } else if (earlyWarningLevel == 2) {
    earlyResult = "NGUY CO";
  } else if (earlyWarningLevel == 1) {
    earlyResult = "THEO DOI";
  } else {
    earlyResult = "BINH THUONG";
  }

  bool sosBlink = (alertLevel >= 3 || (earlyPredictReady && earlyWarningLevel >= 3));
  bool blinkOn = ((millis() / 500) % 2 == 0);

  u8g2.clearBuffer();
  u8g2.drawFrame(0, 0, 128, 64);

  u8g2.setFont(u8g2_font_6x10_tf);
  u8g2.setCursor(24, 8);
  u8g2.print("COPD MONITOR");

  // Dong 1: RR dem theo cua so 1 phut va HR
  u8g2.setCursor(5, 22);
  u8g2.print("RR:");
  u8g2.print(getRRMinuteCounterText());

  u8g2.setCursor(68, 22);
  u8g2.print("HR:");
  if (isMaxReady()) u8g2.print(currentHR);
  else u8g2.print("---");

  // Dong 2: SpO2 va nhiet do
  u8g2.setCursor(5, 34);
  u8g2.print("O2:");
  if (isMaxReady()) {
    u8g2.print(currentSpO2);
    u8g2.print("%");
  } else {
    u8g2.print("---");
  }

  u8g2.setCursor(68, 34);
  u8g2.print("T:");
  if (isTemperatureReady()) u8g2.print(currentTemp, 1);
  else u8g2.print("---");

  // Dong 3: Ket qua canh bao hien tai
  u8g2.setCursor(5, 48);
  if (sosBlink && !blinkOn) {
    u8g2.print("HT: !!! SOS !!!");
  } else {
    u8g2.print("HT: ");
    u8g2.print(currentResult);
  }

  // Dong 4: Ket qua canh bao som
  u8g2.setCursor(5, 60);
  if (sosBlink && !blinkOn && earlyPredictReady && earlyWarningLevel >= 3) {
    u8g2.print("SOM: !!! SOS !!!");
  } else {
    u8g2.print("SOM: ");
    u8g2.print(earlyResult);
  }

  u8g2.sendBuffer();
}


// =====================================================
// SERIAL
// =====================================================
void outputSerialStatus() {
  unsigned long now = millis();


  if (now - lastSerialUpdate < SERIAL_UPDATE_INTERVAL_MS) return;


  lastSerialUpdate = now;


  int rrShow = getRRDisplay();


  Serial.println();
  Serial.println("----- COPD STATUS -----");


  Serial.print("MAX: ");
  if (isMaxReady()) Serial.println("DA CO TAY");
  else if (max30102_found && maxConnectedButNoValue) Serial.println("DA KET NOI - CHUA CO CHI SO");
  else Serial.println("CHO DAT TAY");

  Serial.print("MAX IR Raw: ");
  Serial.println(currentMAXIRRaw);


  Serial.print("RR: ");
  Serial.println(getRRMinuteCounterText());


  Serial.print("SpO2: ");
  if (isMaxReady()) {
    Serial.print(currentSpO2);
    Serial.println(" %");
  } else {
    Serial.println("---");
  }


  Serial.print("HR: ");
  if (isMaxReady()) {
    Serial.print(currentHR);
    Serial.println(" bpm");
  } else {
    Serial.println("---");
  }


  Serial.print("Temp: ");
  if (isTemperatureReady()) {
    Serial.print(currentTemp, 1);
    Serial.println(" *C");
  } else {
    Serial.println("---");
  }


  Serial.print("Flex Raw: ");
  Serial.println(rawFlex);


  Serial.print("Flex Filtered: ");
  Serial.println(filteredFlex);


  Serial.print("Flex Baseline: ");
  Serial.println(baselineFlex);


  Serial.print("Flex Delta: ");
  Serial.println(deltaFlex);


  Serial.print("Trang thai: ");
  Serial.println(getSystemStatusMessage());


  Serial.println();
  Serial.println("=== CANH BAO HIEN TAI ===");
  Serial.print("Chi so hien tai: RR=");
  Serial.print(getRRMinuteCounterText());
  Serial.print(" | SpO2=");
  if (isMaxReady()) Serial.print(currentSpO2); else Serial.print("---");
  Serial.print(" | HR=");
  if (isMaxReady()) Serial.print(currentHR); else Serial.print("---");
  Serial.print(" | T=");
  if (isTemperatureReady()) {
    Serial.print(currentTemp, 1);
    Serial.println(" *C");
  } else {
    Serial.println("---");
  }

  Serial.print("Muc canh bao hien tai: ");
  Serial.println(getAlertLevelText());



  Serial.println();
  Serial.println("=== CANH BAO SOM TRUOC 5 PHUT ===");

  Serial.print("Chi so du bao: RR=");
  if (earlyLastRR > 0 && millis() - earlyLastRRTime <= EARLY_RR_HOLD_MS) Serial.print(earlyLastRR); else Serial.print("---");
  Serial.print(" | SpO2=");
  if (earlyLastSpO2 > 0 && millis() - earlyLastMaxTime <= EARLY_MAX_HOLD_MS) Serial.print(earlyLastSpO2); else Serial.print("---");
  Serial.print(" | HR=");
  if (earlyLastHR > 0 && millis() - earlyLastMaxTime <= EARLY_MAX_HOLD_MS) Serial.print(earlyLastHR); else Serial.print("---");
  Serial.print(" | T=");
  if (earlyLastTemp >= 32.0 && earlyLastTemp <= 42.0 && millis() - earlyLastTempTime <= EARLY_TEMP_HOLD_MS) Serial.print(earlyLastTemp, 1); else Serial.print("---");
  Serial.println(" *C");

  Serial.print("So lan du bao: ");
  Serial.println(earlyPredictionCount);

  Serial.print("On dinh con lai: ");
  Serial.print(earlyStableLeftSec);
  Serial.println(" giay");

  Serial.print("Mau hop le 2 phut: ");
  Serial.println(earlyValidSamplesLast90);

  Serial.print("Muc canh bao som: ");
  Serial.println(getEarlyLevelText());
  Serial.println();
  Serial.print("WiFi: ");
  Serial.println(wifiConnected ? "OK" : "FAIL");


  Serial.print("MQTT: ");
  Serial.println(mqttConnected ? "OK" : "FAIL");


  Serial.println("-----------------------");
}


// =====================================================
// SETUP
// =====================================================
void setup() {
  Serial.begin(115200);
  delay(2000);


  Serial.println();
  Serial.println("==========================================");
  Serial.println(" COPD MONITOR - ESP32-S3");
  Serial.println(" Ban cap nhat V47: MAX GPIO10/9 + doc HR/SpO2 khong khoa boi RAW + giam RR gia tren ban");
  Serial.println(" Canh bao hien tai: RR + SpO2 + HR + Nhiet do");
  Serial.println(" Canh bao som: khong reset vi RR=--- ngan, du bao truoc 5 phut");
  Serial.println("==========================================");
  Serial.print("RR_REFERENCE_TARGET = ");
  Serial.println(RR_REFERENCE_TARGET);


  pinMode(FLEX_PIN, INPUT);
  pinMode(NTC_PIN, INPUT);


#if USE_BUZZER
  pinMode(BUZZER_PIN, OUTPUT);
  digitalWrite(BUZZER_PIN, LOW);
#endif


  analogReadResolution(12);
  analogSetAttenuation(ADC_11db);


  calibrateFlex();


  int initNTC = analogRead(NTC_PIN);


  for (int i = 0; i < NTC_FILTER_SIZE; i++) {
    ntcReadings[i] = initNTC;
  }


  ntcTotal = initNTC * NTC_FILTER_SIZE;


  currentTemp = readTemperature();


  initMAX30102();


  Serial.println("Khoi dong OLED...");
  u8g2.begin();
  u8g2.clearBuffer();
  u8g2.setFont(u8g2_font_ncenB08_tr);
  u8g2.setCursor(8, 32);
  u8g2.print("COPD START");
  u8g2.sendBuffer();


  connectWiFi(true);


  if (wifiConnected) {
    connectMQTT();
  }


  resetEarlyWarning("DANG CHO DU 4 CHI SO: RR + SpO2 + HR + Nhiet do");


  Serial.println();
  Serial.println("HE THONG SAN SANG - V47 MAX/FLEX FIX");
  Serial.println("Flex doc moi 20ms, RR dem tang dan 1/1 phut, 2/1 phut...");
  Serial.println("NTC doc moi 300ms");
  Serial.println("MAX30102 doc moi 0.5 giay, giu GPIO10/9, khong restart khi chi la chua co tay");
  Serial.println("Serial cap nhat moi 1 giay");
  Serial.println("OLED cap nhat moi 0.5 giay");
  Serial.println("MQTT gui moi 1 giay");
  Serial.println("ThingSpeak: TAM TAT de tranh khung, du lieu app gui qua MQTT");
  Serial.println("Canh bao som: khong reset vi RR=--- ngan, du bao truoc 5 phut");
  Serial.println("==========================================");
}


// =====================================================
// LOOP
// =====================================================
void loop() {
  // 1. Doc Flex lien tuc moi 20ms
  updateBreathingRate();


  // 2. Doc NTC moi 300ms
  updateTemperatureFast();


  // 3. Giu MAX30102 hoat dong
  keepMAX30102Alive();


  // 4. Doc HR/SpO2 moi 1 giay
  updateHRandSpO2();


  // 5. Danh gia canh bao hien tai
  evaluateAlert();


  // 5b. Danh gia canh bao som truoc 5 phut
  evaluateEarlyWarning();


  // 6. In Serial moi 1 giay
  outputSerialStatus();


  // 7. Cap nhat OLED moi 1 giay
  displayOLED();


  // 8. MQTT loop
  if (mqttClient.connected()) {
    mqttClient.loop();
  }


  // 9. Gui MQTT moi 1 giay
  sendMQTTData();


  // 10. Gui ThingSpeak moi 15 giay
  sendThingSpeakData();


  delay(5);
}

