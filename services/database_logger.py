# Import các thư viện cần thiết
import paho.mqtt.client as mqtt
import psycopg2
import json
import os
import time
from flask import Flask, jsonify, request
from flask_cors import CORS
import threading

# --- CẤU HÌNH ---
MQTT_HOST = os.getenv('MQTT_HOST', 'localhost')
MQTT_PORT = int(os.getenv('MQTT_PORT', 1883))
MQTT_USERNAME = os.getenv('MQTT_USERNAME', 'user1')
MQTT_PASSWORD = os.getenv('MQTT_PASSWORD', 'pass1')
TOPIC_NAMESPACE = os.getenv('TOPIC_NAMESPACE', 'lab/room1')

DB_HOST = os.getenv('DB_HOST', 'localhost')
DB_PORT = int(os.getenv('DB_PORT', 5432))
DB_NAME = os.getenv('DB_NAME', 'iot_final_project') # Đảm bảo tên DB đúng
DB_USER = os.getenv('DB_USER', 'postgres')
# === THAY MẬT KHẨU POSTGRESQL CỦA BẠN VÀO ĐÂY ===
DB_PASSWORD = os.getenv('DB_PASSWORD', 'SuperSecretPwd123!') 

# --- KHỞI TẠO ỨNG DỤNG WEB API ---
app = Flask(__name__)
CORS(app) # Cho phép truy cập từ tên miền khác (localhost:8088)

# Biến toàn cục cho kết nối DB
db_conn = None
last_known_states = {"light": None, "fan": None}

# --- KẾT NỐI DATABASE ---
def get_db_connection():
    """Hàm kết nối tới PostgreSQL với cơ chế thử lại."""
    global db_conn
    while db_conn is None or db_conn.closed != 0:
        try:
            print("Connecting to PostgreSQL database...")
            db_conn = psycopg2.connect(
                host=DB_HOST,
                port=DB_PORT,
                dbname=DB_NAME,
                user=DB_USER,
                password=DB_PASSWORD
            )
            db_conn.autocommit = True # Tự động commit sau mỗi lệnh
            print("PostgreSQL connection successful!")
        except psycopg2.OperationalError as e:
            print(f"Connection failed: {e}. Retrying in 5 seconds...")
            time.sleep(5)
    return db_conn

# --- CÁC HÀM XỬ LÝ MQTT ---
def on_connect(client, userdata, flags, rc):
    """Callback được gọi khi kết nối MQTT thành công."""
    if rc == 0:
        print("Connected to MQTT Broker!")
        # Lắng nghe các topic
        client.subscribe(f"{TOPIC_NAMESPACE}/sensor/state")
        client.subscribe(f"{TOPIC_NAMESPACE}/device/state")
        client.subscribe(f"{TOPIC_NAMESPACE}/sensor/motion") # <-- LẮNG NGHE TOPIC MỚI
        print(f"Subscribed to topics under '{TOPIC_NAMESPACE}'")
    else:
        print(f"Failed to connect, return code {rc}\n")

def on_message(client, userdata, msg):
    """Callback được gọi khi có tin nhắn mới từ MQTT."""
    topic = msg.topic
    payload = msg.payload.decode('utf-8')
    print(f"Received message on topic '{topic}': {payload}")

    try:
        data = json.loads(payload)
        
        # Kiểm tra topic để quyết định lưu vào bảng nào
        if topic.endswith('/sensor/state'):
            save_sensor_data(data)
        elif topic.endswith('/device/state'):
            save_device_event(data)
        elif topic.endswith('/sensor/motion'): # <-- XỬ LÝ TIN NHẮN MỚI
            save_motion_event(data)
            
    except json.JSONDecodeError:
        print("Error: Could not decode JSON payload.")
    except Exception as e:
        print(f"An error occurred in on_message: {e}")

# --- CÁC HÀM GHI DỮ LIỆU VÀO DATABASE ---

def save_sensor_data(data):
    """Lưu dữ liệu nhiệt độ, độ ẩm, ánh sáng và độ ẩm đất."""
    try:
        temp = data.get('temp_c')
        humidity = data.get('hum_pct')
        light = data.get('light_pct')
        soil = data.get('soil_pct') # <-- LẤY DỮ LIỆU MỚI

        # Đảm bảo tất cả dữ liệu đều có mặt trước khi lưu
        if temp is not None and humidity is not None and light is not None and soil is not None:
            with db_conn.cursor() as cur:
                # CẬP NHẬT LỆNH SQL
                cur.execute(
                    "INSERT INTO sensor_data (temperature, humidity, light_percent, soil_moisture_pct) VALUES (%s, %s, %s, %s)",
                    (temp, humidity, light, soil)
                )
            print(f"Saved sensor data: Temp={temp}, Hum={humidity}, Light={light}%, Soil={soil}%")
        else:
            print("Skipped saving sensor data, missing values.")
    except Exception as e:
        print(f"Error saving sensor data: {e}")
        db_conn.rollback()

def save_device_event(data):
    """Chỉ lưu sự kiện bật/tắt khi trạng thái thay đổi."""
    global last_known_states
    try:
        state_changed = False
        with db_conn.cursor() as cur:
            # Kiểm tra trạng thái đèn
            light_state = data.get('light')
            if light_state is not None and light_state != last_known_states.get('light'):
                cur.execute(
                    "INSERT INTO device_events (device, event) VALUES (%s, %s)",
                    ('light', light_state)
                )
                last_known_states['light'] = light_state
                state_changed = True
                print(f"Saved event: Light changed to {light_state}")

            # Kiểm tra trạng thái quạt
            fan_state = data.get('fan')
            if fan_state is not None and fan_state != last_known_states.get('fan'):
                cur.execute(
                    "INSERT INTO device_events (device, event) VALUES (%s, %s)",
                    ('fan', fan_state)
                )
                last_known_states['fan'] = fan_state
                state_changed = True
                print(f"Saved event: Fan changed to {fan_state}")
        
    except Exception as e:
        print(f"Error saving device event: {e}")
        db_conn.rollback()

def save_motion_event(data):
    """Lưu sự kiện phát hiện chuyển động vào bảng device_events."""
    try:
        if data.get('motion') == 'detected':
            with db_conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO device_events (device, event) VALUES (%s, %s)",
                    ('pir', 'motion_detected')
                )
            print(f"Saved event: Motion detected")
    except Exception as e:
        print(f"Error saving motion event: {e}")
        db_conn.rollback()

# --- CÁC HÀM API ĐỂ LẤY DỮ LIỆU ---
@app.route('/api/sensors/history', methods=['GET'])
def get_sensor_data():
    """Cung cấp dữ liệu cảm biến trong 24 giờ qua."""
    try:
        with db_conn.cursor() as cur:
            # CẬP NHẬT LỆNH SQL
            cur.execute(
                "SELECT timestamp, temperature, humidity, light_percent, soil_moisture_pct FROM sensor_data "
                "WHERE timestamp >= NOW() - INTERVAL '24 hours' "
                "ORDER BY timestamp ASC"
            )
            rows = cur.fetchall()
            
            # Chuyển đổi dữ liệu sang JSON
            data = [
                {
                    "time": row[0].isoformat(),
                    "temp": float(row[1]) if row[1] is not None else None,
                    "humidity": float(row[2]) if row[2] is not None else None,
                    "light": float(row[3]) if row[3] is not None else None,
                    "soil": float(row[4]) if row[4] is not None else None # <-- TRẢ VỀ DỮ LIỆU MỚI
                } for row in rows
            ]
            return jsonify(data)
    except Exception as e:
        print(f"Error fetching sensor data: {e}")
        return jsonify({"error": str(e)}), 500

@app.route('/api/events/history', methods=['GET'])
def get_event_data():
    """Cung cấp lịch sử sự kiện bật/tắt trong 24 giờ qua."""
    try:
        with db_conn.cursor() as cur:
            cur.execute(
                "SELECT timestamp, device, event FROM device_events "
                "WHERE timestamp >= NOW() - INTERVAL '24 hours' "
                "ORDER BY timestamp ASC"
            )
            rows = cur.fetchall()
            data = [{"time": row[0].isoformat(), "device": row[1], "event": row[2]} for row in rows]
            return jsonify(data)
    except Exception as e:
        print(f"Error fetching event data: {e}")
        return jsonify({"error": str(e)}), 500

# --- HÀM KHỞI CHẠY MQTT TRONG LUỒNG RIÊNG ---
def start_mqtt_listener():
    """Khởi tạo kết nối DB và chạy vòng lặp MQTT."""
    get_db_connection() # Khởi tạo kết nối DB
    
    client = mqtt.Client(client_id="database_logger_service")
    client.username_pw_set(MQTT_USERNAME, MQTT_PASSWORD)
    client.on_connect = on_connect
    client.on_message = on_message

    print("Connecting to MQTT Broker...")
    while True:
        try:
            client.connect(MQTT_HOST, MQTT_PORT, 60)
            client.loop_forever() # Chạy vòng lặp MQTT
        except ConnectionRefusedError:
            print("MQTT connection refused. Retrying in 5 seconds...")
            time.sleep(5)
        except Exception as e:
            print(f"MQTT error: {e}. Retrying in 5 seconds...")
            time.sleep(5)

# --- KHỞI CHẠY CHÍNH ---
if __name__ == "__main__":
    # 1. Khởi động MQTT listener trong một luồng (thread) riêng
    mqtt_thread = threading.Thread(target=start_mqtt_listener)
    mqtt_thread.daemon = True # Tự động tắt thread khi chương trình chính tắt
    mqtt_thread.start()
    
    # 2. Khởi động API server (Flask) ở luồng chính
    print("Starting Flask API server on http://localhost:5000")
    app.run(host='0.0.0.0', port=5000, debug=False)

