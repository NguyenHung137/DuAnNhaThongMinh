/*
 * ESP32 IoT Demo Firmware
 * Nâng cấp với LDR, PIR, và Cảm biến Độ ẩm Đất
 */

#include <Arduino.h>
#include <WiFi.h>
#include <PubSubClient.h>
#include <ArduinoJson.h>
#include <time.h>
#include <DHT.h>
#include <Preferences.h>

// =============================================================================
// CONFIGURATION
// =============================================================================

// WiFi Configuration
const char* WIFI_SSID = "Hoi Coffee 1";
const char* WIFI_PASSWORD = "12356789";

// MQTT Broker Configuration
const char* MQTT_HOST = "192.168.1.216";
const int MQTT_PORT = 1883;
const char* MQTT_USERNAME = "user1";
const char* MQTT_PASSWORD = "pass1";

// NTP Server Configuration
const char* NTP_SERVER = "pool.ntp.org";
const long GMT_OFFSET_SEC = 7 * 3600;
const int DAYLIGHT_OFFSET_SEC = 0;

// Device Configuration
const char* DEVICE_ID = "esp32_demo_001";
const char* FIRMWARE_VERSION = "demo1-1.1.0-Soil"; // Cập nhật phiên bản
const char* TOPIC_NS = "lab/room1";

// =============================================================================
// GPIO PIN CONFIGURATION
// =============================================================================
const int LIGHT_PIN       = 10;
const int STATUS_LED_PIN  = 2;
const int DHT_PIN         = 4;
const int MOTOR_ENA_PIN   = 5;
const int MOTOR_IN1_PIN   = 6;
const int MOTOR_IN2_PIN   = 7;
const int LDR_PIN         = 1;
const int PIR_PIN         = 8;
const int SOIL_PIN        = 0; // <-- CHÂN MỚI CHO CẢM BIẾN ĐỘ ẨM ĐẤT

// =============================================================================
// TIMING & OTHER CONSTANTS
// =============================================================================
const unsigned long SENSOR_PUBLISH_INTERVAL = 3000;
const unsigned long HEARTBEAT_INTERVAL = 15000;
const unsigned long WIFI_RECONNECT_INTERVAL = 5000;
const unsigned long MQTT_RECONNECT_INTERVAL = 5000;
const unsigned long COMMAND_DEBOUNCE_DELAY = 500;

// =============================================================================
// GLOBAL VARIABLES & STRUCTURES
// =============================================================================

// Thư viện & Client
WiFiClient espClient;
PubSubClient mqttClient(espClient);
DHT dht(DHT_PIN, DHT22);
Preferences preferences; 

// Biến trạng thái
bool lightState = false;
bool fanState = false;
bool deviceOnline = false;
bool autoModeEnabled = true;
bool lastPirState = false; // Biến lưu trạng thái PIR

// Cấu trúc để lưu trữ lịch trình
struct DeviceSchedule {
    int on_hour = -1; 
    int on_minute = -1;
    int off_hour = -1;
    int off_minute = -1;
};
DeviceSchedule lightSchedule;
DeviceSchedule fanSchedule;

// Biến thời gian
unsigned long lastSensorPublish = 0;
unsigned long lastHeartbeat = 0;
unsigned long lastWifiCheck = 0;
unsigned long lastMqttCheck = 0;
unsigned long lastCommandTime = 0;
unsigned long lastScheduleCheck = 0;

// Biến Topic
String topicSensorState, topicDeviceState, topicDeviceCmd, topicSysOnline, topicScheduleSet, topicSensorMotion;

// Khai báo trước các hàm
void initNTP();
void onMqttMessage(char* topic, byte* payload, unsigned int length);
void connectMQTT();
void publishDeviceState();
void controlMotor(bool turnOn);
void checkAutomation(float temperature);
void loadSchedules();
void checkSchedules();
void initGPIO();
void initTopics();
void initWiFi();
void initMQTT();
void checkWiFi(unsigned long currentTime);
void checkMQTT(unsigned long currentTime);
void publishOnlineStatus(bool online);
void updateStatusLED();
void handleDeviceCommand(String message);
void saveSchedule(const char* device, JsonObject scheduleData);
void checkPIRSensor();

// =============================================================================
// SETUP
// =============================================================================
void setup() {
  Serial.begin(115220);
  delay(1000);
  
  Serial.println("\n=== ESP32 IoT Demo (All Sensors) ===");
  initGPIO();
  dht.begin();
  
  loadSchedules();
  initTopics();
  initWiFi();
  initNTP();
  initMQTT();
  Serial.println("=== Setup Complete ===\n");
}

// =============================================================================
// LOOP
// =============================================================================
void loop() {
  unsigned long currentTime = millis();
  checkWiFi(currentTime);
  checkMQTT(currentTime);

  if (mqttClient.connected()) {
    mqttClient.loop();
    
    // Kiểm tra PIR liên tục
    checkPIRSensor();

    // Kiểm tra lịch trình mỗi giây
    if (currentTime - lastScheduleCheck >= 1000) {
        checkSchedules();
        lastScheduleCheck = currentTime;
    }

    // Gửi dữ liệu cảm biến định kỳ
    if (currentTime - lastSensorPublish >= SENSOR_PUBLISH_INTERVAL) {
      publishSensorData();
      lastSensorPublish = currentTime;
    }
    
    // Gửi heartbeat định kỳ
    if (currentTime - lastHeartbeat >= HEARTBEAT_INTERVAL) {
      publishDeviceState();
      lastHeartbeat = currentTime;
    }
  }
  updateStatusLED();
  delay(100);
}

// =============================================================================
// CÁC HÀM CẢM BIẾN
// =============================================================================
void checkPIRSensor() {
    bool currentPirState = digitalRead(PIR_PIN);

    // Phát hiện "cạnh lên" (rising edge) - tức là khi có chuyển động MỚI
    if (currentPirState == HIGH && lastPirState == LOW) {
        Serial.println("Motion detected!");
        
        // Gửi tin nhắn MQTT
        JsonDocument doc;
        doc["motion"] = "detected";
        doc["ts"] = time(nullptr);
        
        String payload;
        serializeJson(doc, payload);
        mqttClient.publish(topicSensorMotion.c_str(), payload.c_str(), false);
    }
    // Cập nhật trạng thái cuối cùng
    lastPirState = currentPirState;
}

void publishSensorData() {
  if (!mqttClient.connected()) return;
  
  // Đọc cảm biến DHT22
  float humidity = dht.readHumidity();
  float temperature = dht.readTemperature();
  if (isnan(humidity) || isnan(temperature)) {
    Serial.println("Failed to read from DHT sensor!");
    // Vẫn tiếp tục để đọc các cảm biến khác
  }
  
  // Đọc cảm biến ánh sáng LDR
  int ldrValue = analogRead(LDR_PIN); 
  int lightPercent = map(ldrValue, 0, 4095, 0, 100);
  
  // Đọc cảm biến độ ẩm đất
  int soilValue = analogRead(SOIL_PIN);
  // Ánh xạ ngược: Giá trị analog cao (khô) -> 0%. Giá trị analog thấp (ướt) -> 100%.
  // Giả định giá trị khô là ~3000 và ướt là ~1200 (Cần hiệu chỉnh thực tế)
  int soilPercent = map(soilValue, 3000, 1200, 0, 100);
  soilPercent = constrain(soilPercent, 0, 100); // Đảm bảo giá trị luôn trong khoảng 0-100

  // Gọi hàm tự động hóa (nếu có)
  if (!isnan(temperature)) {
    checkAutomation(temperature);
  }

  // Tạo JSON payload
  JsonDocument doc;
  doc["ts"] = time(nullptr);
  if (!isnan(temperature)) doc["temp_c"] = round(temperature * 10) / 10.0;
  if (!isnan(humidity)) doc["hum_pct"] = round(humidity * 10) / 10.0;
  doc["light_pct"] = lightPercent;
  doc["soil_pct"] = soilPercent; // <-- GỬI DỮ LIỆU ĐỘ ẨM ĐẤT MỚI

  String payload;
  serializeJson(doc, payload);
  if (mqttClient.publish(topicSensorState.c_str(), payload.c_str(), false)) {
    Serial.printf("Sensor data published: %s\n", payload.c_str());
  } else {
    Serial.println("Failed to publish sensor data!");
  }
}


// =============================================================================
// CÁC HÀM HẸN GIỜ
// =============================================================================

void loadSchedules() {
    preferences.begin("schedules", true); 
    
    lightSchedule.on_hour = preferences.getInt("l_on_h", -1);
    lightSchedule.on_minute = preferences.getInt("l_on_m", -1);
    lightSchedule.off_hour = preferences.getInt("l_off_h", -1);
    lightSchedule.off_minute = preferences.getInt("l_off_m", -1);

    fanSchedule.on_hour = preferences.getInt("f_on_h", -1);
    fanSchedule.on_minute = preferences.getInt("f_on_m", -1);
    fanSchedule.off_hour = preferences.getInt("f_off_h", -1);
    fanSchedule.off_minute = preferences.getInt("f_off_m", -1);

    Serial.println("Loaded schedules from memory.");
    preferences.end();
}

void saveSchedule(const char* device, JsonObject scheduleData) {
    preferences.begin("schedules", false); 

    String prefix = (strcmp(device, "light") == 0) ? "l_" : "f_";

    preferences.putInt((prefix + "on_h").c_str(), scheduleData["on_hour"]);
    preferences.putInt((prefix + "on_m").c_str(), scheduleData["on_minute"]);
    preferences.putInt((prefix + "off_h").c_str(), scheduleData["off_hour"]);
    preferences.putInt((prefix + "off_m").c_str(), scheduleData["off_minute"]);

    Serial.printf("Saved new schedule for %s\n", device);
    preferences.end();
    
    loadSchedules();
}

void checkSchedules() {
    struct tm timeinfo;
    if (!getLocalTime(&timeinfo)) {
        return;
    }

    int currentHour = timeinfo.tm_hour;
    int currentMinute = timeinfo.tm_min;

    // --- Kiểm tra lịch của đèn ---
    if (lightSchedule.on_hour != -1 && currentHour == lightSchedule.on_hour && currentMinute == lightSchedule.on_minute) {
        if (!lightState) {
            Serial.println("SCHEDULE: Turning light ON");
            lightState = true;
            digitalWrite(LIGHT_PIN, HIGH);
            publishDeviceState();
        }
    }
    if (lightSchedule.off_hour != -1 && currentHour == lightSchedule.off_hour && currentMinute == lightSchedule.off_minute) {
        if (lightState) {
            Serial.println("SCHEDULE: Turning light OFF");
            lightState = false;
            digitalWrite(LIGHT_PIN, LOW);
            publishDeviceState();
        }
    }

    // --- Kiểm tra lịch của quạt ---
    if (fanSchedule.on_hour != -1 && currentHour == fanSchedule.on_hour && currentMinute == fanSchedule.on_minute) {
        if (!fanState) {
            Serial.println("SCHEDULE: Turning fan ON");
            autoModeEnabled = false; 
            fanState = true;
            controlMotor(true);
            publishDeviceState();
        }
    }
    if (fanSchedule.off_hour != -1 && currentHour == fanSchedule.off_hour && currentMinute == fanSchedule.off_minute) {
        if (fanState) {
            Serial.println("SCHEDULE: Turning fan OFF");
            fanState = false;
            controlMotor(false);
            publishDeviceState();
        }
    }
}


// =============================================================================
// TỰ ĐỘNG HÓA & ĐIỀU KHIỂN
// =============================================================================

void checkAutomation(float temperature) {
    if (!autoModeEnabled) return;
    if (temperature > 30.0 && !fanState) {
        Serial.println("AUTOMATION: Temperature high, turning fan ON.");
        fanState = true; controlMotor(true); publishDeviceState();
    } else if (temperature < 28.0 && fanState) {
        Serial.println("AUTOMATION: Temperature normal, turning fan OFF.");
        fanState = false; controlMotor(false); publishDeviceState();
    }
}

void controlMotor(bool turnOn) {
    if (turnOn) {
        digitalWrite(MOTOR_IN1_PIN, HIGH);
        digitalWrite(MOTOR_IN2_PIN, LOW);
        analogWrite(MOTOR_ENA_PIN, 255); 
    } else {
        digitalWrite(MOTOR_IN1_PIN, LOW);
        digitalWrite(MOTOR_IN2_PIN, LOW);
        analogWrite(MOTOR_ENA_PIN, 0);
    }
}

void handleDeviceCommand(String message) {
    unsigned long currentTime = millis();
    if (currentTime - lastCommandTime < COMMAND_DEBOUNCE_DELAY) {
        Serial.println("Command ignored (debounce)");
        return;
    }
    lastCommandTime = currentTime;

    JsonDocument doc;
    if (deserializeJson(doc, message) != DeserializationError::Ok) {
        Serial.println("JSON parse error");
        return;
    }
    
    bool stateChanged = false;

    if (doc.containsKey("light")) {
        if (String(doc["light"]) == "toggle") {
        lightState = !lightState;
        digitalWrite(LIGHT_PIN, lightState);
        Serial.printf("MANUAL: Light turned %s\n", lightState ? "ON" : "OFF");
        stateChanged = true;
        }
    }
    
    if (doc.containsKey("fan")) {
        if (String(doc["fan"]) == "toggle") {
        if (autoModeEnabled) {
            autoModeEnabled = false;
            Serial.println("MANUAL: User control detected. Auto mode DISABLED.");
        }
        fanState = !fanState;
        controlMotor(fanState);
        Serial.printf("MANUAL: Fan turned %s\n", fanState ? "ON" : "OFF");
        stateChanged = true;
        }
    }
    
    if (doc.containsKey("auto_mode")) {
        if (String(doc["auto_mode"]) == "toggle") {
            autoModeEnabled = !autoModeEnabled;
            Serial.printf("SYSTEM: Automation mode is now %s\n", autoModeEnabled ? "ENABLED" : "DISABLED");
            publishDeviceState(); 
        }
    }
    
    if (stateChanged) {
        publishDeviceState();
    }
}

// =============================================================================
// CÁC HÀM MQTT
// =============================================================================

void onMqttMessage(char* topic, byte* payload, unsigned int length) {
  String topicStr = String(topic);
  String message;
  for (int i = 0; i < length; i++) { message += (char)payload[i]; }
  
  Serial.printf("Received [%s]: %s\n", topic, message.c_str());

  if (topicStr == topicDeviceCmd) {
    handleDeviceCommand(message);
  } 
  else if (topicStr == topicScheduleSet) {
    JsonDocument doc;
    if (deserializeJson(doc, message) == DeserializationError::Ok) {
        const char* device = doc["device"];
        if (device) {
             saveSchedule(device, doc.as<JsonObject>());
        }
    }
  }
  // Chúng ta không cần xử lý tin nhắn "motion" vì ESP32 chỉ gửi nó đi
}

void connectMQTT() {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("WiFi not connected, skipping MQTT connection");
    return;
  }
  Serial.printf("Connecting to MQTT broker: %s:%d\n", MQTT_HOST, MQTT_PORT);
  String lwt = "{\"online\":false}";
  if (mqttClient.connect(DEVICE_ID, MQTT_USERNAME, MQTT_PASSWORD, topicSysOnline.c_str(), 1, true, lwt.c_str())) {
    Serial.println("MQTT connected successfully!");
    mqttClient.subscribe(topicDeviceCmd.c_str(), 1);
    mqttClient.subscribe(topicScheduleSet.c_str(), 1);
    
    Serial.printf("Subscribed to: %s and %s\n", topicDeviceCmd.c_str(), topicScheduleSet.c_str());
    
    publishOnlineStatus(true);
    publishDeviceState();
    deviceOnline = true;
  } else {
    Serial.printf("MQTT connection failed! State: %d\n", mqttClient.state());
    deviceOnline = false;
  }
}

void publishDeviceState() {
  if (!mqttClient.connected()) return;
  JsonDocument doc;
  doc["ts"] = time(nullptr);
  doc["light"] = lightState ? "on" : "off";
  doc["fan"] = fanState ? "on" : "off";
  doc["rssi"] = WiFi.RSSI();
  doc["fw"] = FIRMWARE_VERSION;
  doc["auto_mode"] = autoModeEnabled;
  
  String payload;
  serializeJson(doc, payload);
  mqttClient.publish(topicDeviceState.c_str(), payload.c_str(), true);
}

void publishOnlineStatus(bool online) {
  if (!mqttClient.connected()) return;
  JsonDocument doc;
  doc["online"] = online;
  String payload;
  serializeJson(doc, payload);
  mqttClient.publish(topicSysOnline.c_str(), payload.c_str(), true);
}

// =============================================================================
// CÁC HÀM KHỞI TẠO VÀ TIỆN ÍCH
// =============================================================================
void initGPIO() {
  pinMode(LIGHT_PIN, OUTPUT);
  pinMode(STATUS_LED_PIN, OUTPUT);
  pinMode(MOTOR_IN1_PIN, OUTPUT);
  pinMode(MOTOR_IN2_PIN, OUTPUT);
  pinMode(DHT_PIN, INPUT);
  pinMode(LDR_PIN, INPUT);
  pinMode(PIR_PIN, INPUT);
  pinMode(SOIL_PIN, INPUT); // <-- THÊM CHÂN ĐỘ ẨM ĐẤT
  
  digitalWrite(LIGHT_PIN, LOW);
  digitalWrite(STATUS_LED_PIN, LOW);
  digitalWrite(MOTOR_IN1_PIN, LOW);
  digitalWrite(MOTOR_IN2_PIN, LOW);
}

void initTopics() {
  topicSensorState = String(TOPIC_NS) + "/sensor/state";
  topicDeviceState = String(TOPIC_NS) + "/device/state";
  topicDeviceCmd = String(TOPIC_NS) + "/device/cmd";
  topicSysOnline = String(TOPIC_NS) + "/sys/online";
  topicScheduleSet = String(TOPIC_NS) + "/schedule/set";
  topicSensorMotion = String(TOPIC_NS) + "/sensor/motion";
}

void initWiFi() {
  Serial.printf("Connecting to WiFi: %s\n", WIFI_SSID);
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
}

void initNTP() {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("WiFi not connected, skipping NTP sync.");
    return;
  }
  Serial.println("Configuring time from NTP server...");
  configTime(GMT_OFFSET_SEC, DAYLIGHT_OFFSET_SEC, NTP_SERVER);
  
  struct tm timeinfo;
  if (getLocalTime(&timeinfo)) {
    Serial.println("NTP time synchronized.");
  } else {
    Serial.println("Failed to obtain NTP time.");
  }
}

void initMQTT() {
  mqttClient.setServer(MQTT_HOST, MQTT_PORT);
  mqttClient.setCallback(onMqttMessage);
  connectMQTT();
}

void checkWiFi(unsigned long currentTime) {
  if (WiFi.status() != WL_CONNECTED && currentTime - lastWifiCheck > WIFI_RECONNECT_INTERVAL) {
    Serial.println("Reconnecting to WiFi...");
    WiFi.reconnect();
    lastWifiCheck = currentTime;
  }
}

void checkMQTT(unsigned long currentTime) {
  if (WiFi.status() == WL_CONNECTED && !mqttClient.connected() && currentTime - lastMqttCheck > MQTT_RECONNECT_INTERVAL) {
    Serial.println("Reconnecting to MQTT...");
    connectMQTT();
    lastMqttCheck = currentTime;
  }
}

void updateStatusLED() {
  if (mqttClient.connected()) {
    digitalWrite(STATUS_LED_PIN, HIGH);
  } else if (WiFi.status() == WL_CONNECTED) {
    digitalWrite(STATUS_LED_PIN, millis() % 500 < 250);
  } else {
    digitalWrite(STATUS_LED_PIN, millis() % 2000 < 1000);
  }
}

