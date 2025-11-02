import 'dart:convert';
import 'dart:io'; // Dùng dart:io cho ứng dụng di động
import 'package:flutter/material.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:provider/provider.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => MqttController(),
      child: MaterialApp(
        title: 'IoT Controller',
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.blue,
            brightness: Brightness.light,
          ),
          useMaterial3: true,
          fontFamily: 'Inter',
          cardTheme: CardThemeData(
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            shadowColor: Colors.black.withOpacity(0.1),
          ),
        ),
        home: const IoTControllerPage(),
        debugShowCheckedModeBanner: false,
      ),
    );
  }
}

class IoTControllerPage extends StatefulWidget {
  const IoTControllerPage({super.key});

  @override
  State<IoTControllerPage> createState() => _IoTControllerPageState();
}

class _IoTControllerPageState extends State<IoTControllerPage> {
  @override
  void initState() {
    super.initState();
    // Khởi động kết nối MQTT ngay khi widget được tạo
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<MqttController>().connect();
    });
  }

  // Hàm hiển thị hộp thoại hẹn giờ
  Future<void> _showScheduleDialog(BuildContext context, String device) async {
    final controller = context.read<MqttController>();
    TimeOfDay onTime = TimeOfDay.now();
    TimeOfDay offTime = TimeOfDay.now();

    await showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(
                  'Set Schedule for ${device == 'light' ? 'Light' : 'Fan'}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ListTile(
                    leading: const Icon(Icons.wb_sunny_outlined),
                    title: const Text('Turn ON Time'),
                    trailing: Text(onTime.format(context)),
                    onTap: () async {
                      final selectedTime = await showTimePicker(
                        context: context,
                        initialTime: onTime,
                      );
                      if (selectedTime != null) {
                        setDialogState(() => onTime = selectedTime);
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.nightlight_round),
                    title: const Text('Turn OFF Time'),
                    trailing: Text(offTime.format(context)),
                    onTap: () async {
                      final selectedTime = await showTimePicker(
                        context: context,
                        initialTime: offTime,
                      );
                      if (selectedTime != null) {
                        setDialogState(() => offTime = selectedTime);
                      }
                    },
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  child: const Text('Cancel'),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                ),
                ElevatedButton(
                  child: const Text('Save'),
                  onPressed: () {
                    controller.publishSchedule(device, onTime, offTime);
                    Navigator.of(dialogContext).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text('Schedule for $device saved!'),
                          backgroundColor: Colors.green),
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Lắng nghe các thay đổi từ MqttController
    final controller = context.watch<MqttController>();

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('🏠 IoT Device Controller'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: Colors.black87,
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.blue.shade50, Colors.purple.shade50, Colors.white],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                        child: _StatusCard(
                            title: 'MQTT Broker',
                            status: controller.brokerConnected
                                ? 'Connected'
                                : 'Connecting...',
                            gradient: controller.brokerConnected
                                ? [Colors.green.shade400, Colors.green.shade600]
                                : [
                                    Colors.orange.shade400,
                                    Colors.orange.shade600
                                  ],
                            icon: controller.brokerConnected
                                ? Icons.wifi
                                : Icons.wifi_off)),
                    const SizedBox(width: 12),
                    Expanded(
                        child: _StatusCard(
                            title: 'ESP32 Device',
                            status:
                                controller.deviceOnline ? 'Online' : 'Offline',
                            gradient: controller.deviceOnline
                                ? [Colors.blue.shade400, Colors.blue.shade600]
                                : [Colors.grey.shade400, Colors.grey.shade600],
                            icon: controller.deviceOnline
                                ? Icons.developer_board
                                : Icons.developer_board_off)),
                  ],
                ),
                const SizedBox(height: 24),
                Expanded(
                  child: ListView(
                    children: [
                      // --- THẺ CẢM BIẾN MỚI (ĐẦY ĐỦ CÁC CẢM BIẾN) ---
                      Card(
                        elevation: 4,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        clipBehavior: Clip.antiAlias,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                                colors: [Colors.white, Colors.blue.shade50],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(20.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("🌡️ Sensor Data",
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: Colors.blue.shade800)),
                                const SizedBox(height: 16),
                                _InfoRow('Temperature',
                                    '${controller.temperature} °C'),
                                _InfoRow(
                                    'Humidity', '${controller.humidity} %'),
                                _InfoRow('☀️ Light Level',
                                    '${controller.lightPercent} %'),
                                _InfoRow('💧 Soil Moisture',
                                    '${controller.soilMoisture} %'),
                                _InfoRow('🏃 Motion', controller.lastMotion),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // --- THẺ ĐIỀU KHIỂN ---
                      _ControlCard(
                        title: '💡 Smart Light',
                        icon: Icons.lightbulb_rounded,
                        value: controller.lightState == 'on',
                        onChanged: controller.brokerConnected &&
                                controller.deviceOnline
                            ? (value) => controller.toggleDevice('light')
                            : null,
                        onSchedulePressed: controller.brokerConnected &&
                                controller.deviceOnline
                            ? () => _showScheduleDialog(context, 'light')
                            : null,
                        subtitle:
                            'Status: ${controller.lightState.toUpperCase()}',
                        activeGradient: [
                          Colors.orange.shade400,
                          Colors.orange.shade600
                        ],
                      ),
                      const SizedBox(height: 16),
                      _ControlCard(
                        title: '🌀 Smart Fan',
                        icon: Icons.air_rounded,
                        value: controller.fanState == 'on',
                        onChanged: controller.brokerConnected &&
                                controller.deviceOnline
                            ? (value) => controller.toggleDevice('fan')
                            : null,
                        onSchedulePressed: controller.brokerConnected &&
                                controller.deviceOnline
                            ? () => _showScheduleDialog(context, 'fan')
                            : null,
                        subtitle:
                            'Status: ${controller.fanState.toUpperCase()}',
                        activeGradient: [
                          Colors.cyan.shade400,
                          Colors.cyan.shade600
                        ],
                      ),
                      const SizedBox(height: 16),
                      _ControlCard(
                        title: '🤖 Auto Mode',
                        icon: Icons.thermostat_auto_rounded,
                        value: controller.autoModeEnabled,
                        onChanged: controller.brokerConnected &&
                                controller.deviceOnline
                            ? (value) => controller.toggleDevice('auto_mode')
                            : null,
                        onSchedulePressed: null,
                        subtitle:
                            'Fan Automation: ${controller.autoModeEnabled ? "ENABLED" : "DISABLED"}',
                        activeGradient: [
                          Colors.teal.shade400,
                          Colors.teal.shade600
                        ],
                      ),
                      const SizedBox(height: 24),

                      // --- THẺ THÔNG TIN THIẾT BỊ ---
                      Card(
                        elevation: 4,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        clipBehavior: Clip.antiAlias,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                                colors: [Colors.white, Colors.purple.shade50],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(20.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("⚙️ Device Information",
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: Colors.purple.shade800)),
                                const SizedBox(height: 16),
                                _InfoRow(
                                    '📡 WiFi Signal', '${controller.rssi} dBm'),
                                _InfoRow('💿 Firmware', controller.firmware),
                                _InfoRow(
                                    '⏰ Last Update', controller.lastUpdate),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --- WIDGETS CON ---

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                  fontSize: 14)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(value,
                style: TextStyle(
                    color: Colors.black87,
                    fontWeight: FontWeight.w500,
                    fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final String title, status;
  final List<Color> gradient;
  final IconData icon;

  const _StatusCard(
      {required this.title,
      required this.status,
      required this.gradient,
      required this.icon,
      super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        height: 100,
        decoration: BoxDecoration(
            gradient: LinearGradient(
                colors: gradient,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 12.0),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: Colors.white, size: 28),
                const SizedBox(height: 4),
                Text(title,
                    style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w500)),
                Text(status,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 11)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ControlCard extends StatelessWidget {
  final String title, subtitle;
  final IconData icon;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onSchedulePressed;
  final List<Color> activeGradient;

  const _ControlCard({
    required this.title,
    required this.icon,
    required this.value,
    this.onChanged,
    this.onSchedulePressed,
    required this.subtitle,
    required this.activeGradient,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    bool isEnabled = onChanged != null;
    return Card(
      elevation: value ? 8 : 4,
      shadowColor: value
          ? activeGradient.first.withOpacity(0.3)
          : Colors.black.withOpacity(0.1),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          gradient: value
              ? LinearGradient(colors: activeGradient)
              : LinearGradient(colors: [Colors.white, Colors.grey.shade100]),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: value
                      ? Colors.white.withOpacity(0.2)
                      : Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon,
                    color: value ? Colors.white : Colors.grey.shade700,
                    size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color:
                                value ? Colors.white : Colors.grey.shade800)),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        style: TextStyle(
                            fontSize: 14,
                            color:
                                value ? Colors.white70 : Colors.grey.shade600)),
                  ],
                ),
              ),
              if (onSchedulePressed != null)
                IconButton(
                  icon: Icon(Icons.timer_outlined,
                      color: isEnabled
                          ? (value ? Colors.white70 : Colors.grey.shade600)
                          : Colors.grey.shade300),
                  onPressed: isEnabled ? onSchedulePressed : null,
                  tooltip: 'Set Schedule',
                ),
              Transform.scale(
                scale: 1.1,
                child: Switch(
                  value: value,
                  onChanged: onChanged,
                  activeColor: Colors.white,
                  activeTrackColor: Colors.white.withOpacity(0.3),
                  inactiveThumbColor: Colors.grey.shade400,
                  inactiveTrackColor: Colors.grey.shade200,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// LỚP LOGIC MQTT (MQTT CONTROLLER)
// =============================================================================

class MqttController extends ChangeNotifier {
  // Configuration
  // SỬ DỤNG '10.0.2.2' CHO MÁY ẢO ANDROID
  // SỬ DỤNG IP THẬT (ví dụ: 192.168.1.216) NẾU CHẠY TRÊN ĐIỆN THOẠI THẬT
  static const String mqttHost = '10.0.2.2';
  static const int mqttPort = 1883;
  static const String mqttUsername = 'user1';
  static const String mqttPassword = 'pass1';
  static const String topicNamespace = 'lab/room1';

  late MqttServerClient _client;

  // Topics
  late String _deviceCmdTopic;
  late String _deviceStateTopic;
  late String _sysOnlineTopic;
  late String _sensorStateTopic;
  late String _scheduleSetTopic;
  late String _sensorMotionTopic;

  // Biến trạng thái
  bool _brokerConnected = false;
  bool _deviceOnline = false;
  bool _isConnecting = false;
  String _lightState = 'off';
  String _fanState = 'off';
  String _rssi = '--';
  String _firmware = '--';
  String _lastUpdate = '--';
  bool _autoModeEnabled = true;
  String _temperature = '--';
  String _humidity = '--';
  String _lightPercent = '--';
  String _lastMotion = "No motion yet";
  String _soilMoisture = '--'; // <-- BIẾN MỚI

  // Getters
  bool get brokerConnected => _brokerConnected;
  bool get deviceOnline => _deviceOnline;
  bool get isConnecting => _isConnecting;
  String get lightState => _lightState;
  String get fanState => _fanState;
  String get rssi => _rssi;
  String get firmware => _firmware;
  String get lastUpdate => _lastUpdate;
  bool get autoModeEnabled => _autoModeEnabled;
  String get temperature => _temperature;
  String get humidity => _humidity;
  String get lightPercent => _lightPercent;
  String get lastMotion => _lastMotion;
  String get soilMoisture => _soilMoisture; // <-- GETTER MỚI

  MqttController() {
    // Khởi tạo client
    _client = MqttServerClient.withPort(mqttHost,
        'flutter_app_${DateTime.now().millisecondsSinceEpoch}', mqttPort);
    _client.logging(on: true);
    _client.onConnected = _onConnected;
    _client.onDisconnected = _onDisconnected;
    _client.autoReconnect = true;
    _client.keepAlivePeriod = 30;
    _client.connectTimeoutPeriod = 5000;

    // Khởi tạo topics
    _deviceCmdTopic = '$topicNamespace/device/cmd';
    _deviceStateTopic = '$topicNamespace/device/state';
    _sysOnlineTopic = '$topicNamespace/sys/online';
    _sensorStateTopic = '$topicNamespace/sensor/state';
    _scheduleSetTopic = '$topicNamespace/schedule/set';
    _sensorMotionTopic = '$topicNamespace/sensor/motion';
  }

  void _onConnected() {
    print('Connected to MQTT');
    _brokerConnected = true;
    _isConnecting = false;
    _client.subscribe(_deviceStateTopic, MqttQos.atLeastOnce);
    _client.subscribe(_sysOnlineTopic, MqttQos.atLeastOnce);
    _client.subscribe(_sensorStateTopic, MqttQos.atLeastOnce);
    _client.subscribe(_sensorMotionTopic, MqttQos.atLeastOnce);
    _client.updates!.listen(_onMessage);
    notifyListeners();
  }

  void _onDisconnected() {
    print('Disconnected from MQTT');
    _brokerConnected = false;
    _deviceOnline = false;
    _isConnecting = false;
    notifyListeners();
  }

  void _onConnectionFailed() {
    _brokerConnected = false;
    _deviceOnline = false;
    _isConnecting = false;
    notifyListeners();
  }

  void _onMessage(List<MqttReceivedMessage<MqttMessage>> event) {
    final message = event[0].payload as MqttPublishMessage;
    final payload =
        MqttPublishPayload.bytesToStringAsString(message.payload.message);
    final topic = event[0].topic;

    print('Received on $topic: $payload');
    try {
      final data = jsonDecode(payload);

      if (topic == _deviceStateTopic) {
        _lightState = data['light'] ?? _lightState;
        _fanState = data['fan'] ?? _fanState;
        _rssi = '${data['rssi'] ?? '--'}';
        _firmware = data['fw'] ?? _firmware;
        _autoModeEnabled = data['auto_mode'] ?? _autoModeEnabled;
      } else if (topic == _sysOnlineTopic) {
        _deviceOnline = data['online'] ?? _deviceOnline;
      } else if (topic == _sensorStateTopic) {
        _temperature = data['temp_c']?.toStringAsFixed(1) ?? _temperature;
        _humidity = data['hum_pct']?.toStringAsFixed(1) ?? _humidity;
        _lightPercent = data['light_pct']?.toString() ?? _lightPercent;
        _soilMoisture = data['soil_pct']?.toString() ??
            _soilMoisture; // <-- LẤY DỮ LIỆU MỚI
      } else if (topic == _sensorMotionTopic) {
        if (data['motion'] == 'detected') {
          _lastMotion = "Detected at ${TimeOfDay.now().format(_getContext())}";
        }
      }

      _lastUpdate = TimeOfDay.now().format(_getContext());
      notifyListeners();
    } catch (e) {
      print('Error parsing message: $e');
    }
  }

  Future<void> connect() async {
    if (_isConnecting ||
        _client.connectionStatus!.state == MqttConnectionState.connected)
      return;

    _isConnecting = true;
    notifyListeners();

    try {
      final connMessage = MqttConnectMessage()
          .withClientIdentifier(_client.clientIdentifier)
          .withWillTopic('$topicNamespace/app/online') // Will topic
          .withWillMessage('{"online":false}')
          .withWillRetain()
          .startClean()
          .withWillQos(MqttQos.atLeastOnce);

      if (mqttUsername.isNotEmpty) {
        connMessage.authenticateAs(mqttUsername, mqttPassword);
      }
      _client.connectionMessage = connMessage;

      await _client.connect();
    } catch (e) {
      print('Connection failed: $e');
      _onConnectionFailed();
      _client.disconnect();
    }
  }

  void _publish(String topic, String payload) {
    if (!_brokerConnected) return;
    _client.publishMessage(topic, MqttQos.atLeastOnce,
        MqttClientPayloadBuilder().addString(payload).payload!);
  }

  void toggleDevice(String device) {
    final payload = jsonEncode({device: 'toggle'});
    _publish(_deviceCmdTopic, payload);
  }

  void publishSchedule(String device, TimeOfDay onTime, TimeOfDay offTime) {
    final payload = jsonEncode({
      'device': device,
      'on_hour': onTime.hour,
      'on_minute': onTime.minute,
      'off_hour': offTime.hour,
      'off_minute': offTime.minute,
    });
    _publish(_scheduleSetTopic, payload);
  }

  BuildContext _getContext() {
    // Cảnh báo: Đây là một cách "hack" để lấy context
    return (WidgetsBinding.instance.renderViewElement as Element);
  }

  @override
  void dispose() {
    _client.disconnect();
    super.dispose();
  }
}
