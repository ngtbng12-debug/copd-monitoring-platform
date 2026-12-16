import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// Địa chỉ backend truyền lúc build, không viết cứng:
//   flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080   (Android emulator -> máy host)
//   flutter build apk --dart-define=API_BASE_URL=https://api.example.com
const String apiBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: 'http://10.0.2.2:8080');

void main() => runApp(const COPDCareApp());

class COPDCareApp extends StatelessWidget {
  const COPDCareApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'COPD SafeCare',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Arial',
        scaffoldBackgroundColor: const Color(0xFFF6F9FC),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1D4ED8)),
        textTheme: const TextTheme(
          titleLarge: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
          titleMedium: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
          bodyLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          bodyMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      home: const AppGate(),
    );
  }
}

class AppGate extends StatefulWidget {
  const AppGate({super.key});

  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> {
  bool loading = true;
  String? token;
  Map<String, dynamic>? user;

  @override
  void initState() {
    super.initState();
    loadSession();
  }

  Future<void> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final savedToken = prefs.getString('token');
    final savedUser = prefs.getString('user');

    if (savedToken != null && savedUser != null) {
      token = savedToken;
      user = jsonDecode(savedUser);

      // V14 FIX: làm mới thông tin user từ Backend.
      // App luôn lấy patient_id mới nhất theo tài khoản đang đăng nhập.
      try {
        final res = await http.get(
          Uri.parse('$apiBaseUrl/api/me'),
          headers: {'Authorization': 'Bearer $savedToken'},
        ).timeout(const Duration(seconds: 12));

        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final freshUser = Map<String, dynamic>.from(data['user']);
          await prefs.setString('user', jsonEncode(freshUser));
          user = freshUser;
        } else if (res.statusCode == 401) {
          await prefs.remove('token');
          await prefs.remove('user');
          token = null;
          user = null;
        }
      } catch (_) {}
    }

    setState(() => loading = false);
  }

  Future<void> saveSession(String newToken, Map<String, dynamic> newUser) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', newToken);
    await prefs.setString('user', jsonEncode(newUser));
    setState(() {
      token = newToken;
      user = newUser;
    });
  }

  Future<void> logout() async {
    final logoutToken = token;
    final logoutUser = user;

    // Khi người dùng bấm đăng xuất: ngừng gán thiết bị COPD_01 cho tài khoản này.
    // Nếu chỉ tắt/thoát app mà chưa đăng xuất thì KHÔNG gọi hàm này, thiết bị vẫn lưu dữ liệu cho tài khoản đang đăng nhập.
    if (logoutToken != null && logoutUser != null) {
      try {
        await http.post(
          Uri.parse('$apiBaseUrl/api/devices/release-current'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $logoutToken',
          },
          body: jsonEncode({
            'device_id': 'COPD_01',
            'patient_id': logoutUser['patient_id']?.toString() ?? '',
          }),
        ).timeout(const Duration(seconds: 8));
      } catch (_) {
        // Nếu backend chậm vẫn cho đăng xuất local, lần đăng nhập sau sẽ claim lại thiết bị.
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    await prefs.remove('user');
    setState(() {
      token = null;
      user = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (token == null || user == null) {
      return AuthPage(onAuth: saveSession);
    }

    final currentRole = user!['role']?.toString() ?? '';
    if (!['patient', 'family', 'hospital'].contains(currentRole)) {
      return UnsupportedRolePage(user: user!, onLogout: logout);
    }

    return HomePage(token: token!, user: user!, onLogout: logout);
  }
}

class UnsupportedRolePage extends StatelessWidget {
  final Map<String, dynamic> user;
  final Future<void> Function() onLogout;
  const UnsupportedRolePage({super.key, required this.user, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: MedicalCard(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppLogo(),
                    const SizedBox(height: 18),
                    const Text(
                      'Tài khoản không dùng giao diện App',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      "Vai trò: ${roleName(user['role']?.toString() ?? '---')}",
                      style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'App chỉ có giao diện cho Bệnh nhân, Người nhà và Bệnh viện. Tài khoản quản trị chỉ dùng ở cơ sở dữ liệu/Backend để quản lý tài khoản.',
                      style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, height: 1.35),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: OutlinedButton.icon(
                        onPressed: onLogout,
                        icon: const Icon(Icons.logout_rounded),
                        label: const Text('Đăng xuất', style: TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/* ============================================================
   AUTH PAGE: ĐĂNG NHẬP / ĐĂNG KÝ CHO BỆNH NHÂN, NGƯỜI NHÀ, BỆNH VIỆN
============================================================ */
class AuthPage extends StatefulWidget {
  final Future<void> Function(String token, Map<String, dynamic> user) onAuth;
  const AuthPage({super.key, required this.onAuth});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  bool isLogin = true;
  bool loading = false;
  String error = '';
  String success = '';

  final emailCtrl = TextEditingController();
  final passCtrl = TextEditingController();
  final nameCtrl = TextEditingController();
  final phoneCtrl = TextEditingController();
  final patientIdCtrl = TextEditingController();
  final dobCtrl = TextEditingController();
  final ageCtrl = TextEditingController();
  final hospitalNameCtrl = TextEditingController();
  final addressCtrl = TextEditingController();

  String role = 'patient';
  String? selectedHospitalId;
  List<Map<String, dynamic>> hospitals = [];

  @override
  void initState() {
    super.initState();
    loadHospitals();
  }

  Future<void> loadHospitals() async {
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/api/hospitals')).timeout(const Duration(seconds: 20));
      final list = safeList(res.body);
      setState(() {
        hospitals = list;
        if (selectedHospitalId == null && hospitals.isNotEmpty) {
          selectedHospitalId = hospitals.first['hospital_id']?.toString();
        }
      });
    } catch (_) {
      setState(() {
        hospitals = [];
        selectedHospitalId = null;
      });
    }
  }

  void chooseRole(String r) {
    setState(() {
      role = r;
      error = '';
      success = '';
    });
  }

  Future<void> submit() async {
    setState(() {
      loading = true;
      error = '';
      success = '';
    });

    if (!isLogin) {
      if (needsHospital && hospitals.isEmpty) {
        setState(() {
          loading = false;
          error = 'Chưa có bệnh viện nào đăng ký app. Hãy tạo tài khoản Bệnh viện trước, sau đó bệnh nhân/người nhà mới chọn được bệnh viện.';
        });
        return;
      }
      if (needsHospital && selectedHospitalId == null) {
        setState(() {
          loading = false;
          error = 'Cần chọn bệnh viện đã đăng ký trên hệ thống';
        });
        return;
      }
      if (role == 'patient' && (dobCtrl.text.trim().isEmpty || ageCtrl.text.trim().isEmpty)) {
        setState(() {
          loading = false;
          error = 'Bệnh nhân cần nhập ngày tháng năm sinh và độ tuổi';
        });
        return;
      }
      if (role == 'family' && patientIdCtrl.text.trim().isEmpty) {
        setState(() {
          loading = false;
          error = 'Người nhà cần nhập mã bệnh nhân cần theo dõi';
        });
        return;
      }
    }

    try {
      final url = isLogin ? '$apiBaseUrl/api/auth/login' : '$apiBaseUrl/api/auth/register';
      final body = isLogin
          ? {
              'email': emailCtrl.text.trim(),
              'password': passCtrl.text.trim(),
            }
          : {
              'email': emailCtrl.text.trim(),
              'password': passCtrl.text.trim(),
              'full_name': nameCtrl.text.trim(),
              'phone': phoneCtrl.text.trim(),
              'role': role,
              'hospital_id': selectedHospitalId,
              'patient_id': patientIdCtrl.text.trim(),
              'date_of_birth': dobCtrl.text.trim(),
              'age': ageCtrl.text.trim(),
              'hospital_name': hospitalNameCtrl.text.trim(),
              'address': addressCtrl.text.trim(),
            };

      final res = await http
          .post(Uri.parse(url), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 25));
      final data = safeMap(res.body);

      if (res.statusCode < 200 || res.statusCode >= 300) {
        setState(() {
          loading = false;
          error = data['message']?.toString() ?? data['error']?.toString() ?? 'Thao tác thất bại';
        });
        return;
      }

      if (!isLogin) {
        final createdRole = role;
        passCtrl.clear();
        setState(() {
          loading = false;
          isLogin = true;
          success = 'Tạo tài khoản thành công. Vui lòng đăng nhập để vào hệ thống.';
          error = '';
        });
        if (createdRole == 'hospital') {
          await loadHospitals();
        }
        return;
      }

      await widget.onAuth(data['token'].toString(), Map<String, dynamic>.from(data['user']));
    } catch (_) {
      setState(() {
        loading = false;
        error = 'Không kết nối được Backend. Kiểm tra Render hoặc Internet.';
      });
    }
  }

  bool get needsHospital => !isLogin && ['patient', 'family'].contains(role);

  Future<void> pickDob() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year - 60, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: now,
      helpText: 'Chọn ngày tháng năm sinh',
      cancelText: 'Hủy',
      confirmText: 'Chọn',
    );
    if (picked != null) {
      final age = now.year - picked.year - ((now.month < picked.month || (now.month == picked.month && now.day < picked.day)) ? 1 : 0);
      setState(() {
        dobCtrl.text = dateOnly(picked);
        ageCtrl.text = age.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  children: [
                    const AppLogo(),
                    const SizedBox(height: 18),
                    Text(
                      isLogin ? 'Đăng nhập COPD Care' : 'Tạo tài khoản COPD Care',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Sau khi tạo tài khoản, người dùng phải đăng nhập lại mới vào được hệ thống.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 16, fontWeight: FontWeight.w700, height: 1.4),
                    ),
                    const SizedBox(height: 20),
                    MedicalCard(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton(
                                  onPressed: () => setState(() { isLogin = true; error = ''; success = ''; }),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: isLogin ? const Color(0xFF1D4ED8) : const Color(0xFFE2E8F0),
                                    foregroundColor: isLogin ? Colors.white : const Color(0xFF334155),
                                  ),
                                  child: const Text('Đăng nhập', style: TextStyle(fontWeight: FontWeight.w900)),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FilledButton(
                                  onPressed: () => setState(() { isLogin = false; error = ''; success = ''; }),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: !isLogin ? const Color(0xFF1D4ED8) : const Color(0xFFE2E8F0),
                                    foregroundColor: !isLogin ? Colors.white : const Color(0xFF334155),
                                  ),
                                  child: const Text('Tạo tài khoản', style: TextStyle(fontWeight: FontWeight.w900)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (!isLogin) ...[
                            const Text(
                              'Chọn loại tài khoản cần tạo',
                              style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF334155)),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                RoleChip('patient', 'Bệnh nhân', Icons.person_rounded, role, chooseRole),
                                RoleChip('family', 'Người nhà', Icons.family_restroom_rounded, role, chooseRole),
                                RoleChip('hospital', 'Bệnh viện', Icons.local_hospital_rounded, role, chooseRole),
                              ],
                            ),
                            const SizedBox(height: 16),
                          ],
                          TextField(controller: emailCtrl, decoration: inputStyle('Email', Icons.email_outlined)),
                          const SizedBox(height: 12),
                          TextField(controller: passCtrl, obscureText: true, decoration: inputStyle('Mật khẩu', Icons.lock_outline_rounded)),
                          if (!isLogin) ...[
                            const SizedBox(height: 12),
                            TextField(controller: nameCtrl, decoration: inputStyle('Họ tên / Tên đơn vị', Icons.badge_outlined)),
                            const SizedBox(height: 12),
                            TextField(controller: phoneCtrl, decoration: inputStyle('Số điện thoại', Icons.phone_outlined)),
                            if (needsHospital) ...[
                              const SizedBox(height: 12),
                              if (hospitals.isEmpty)
                                const MessageBox(
                                  text: 'Chưa có bệnh viện nào đăng ký app. Hãy tạo tài khoản Bệnh viện trước, sau đó bệnh nhân/người nhà/bác sĩ mới chọn được.',
                                  color: Color(0xFF92400E),
                                  background: Color(0xFFFEF3C7),
                                )
                              else
                                DropdownButtonFormField<String>(
                                  value: selectedHospitalId,
                                  decoration: inputStyle('Chọn bệnh viện đã đăng ký app', Icons.local_hospital_outlined),
                                  items: hospitals.map((h) {
                                    return DropdownMenuItem<String>(
                                      value: h['hospital_id']?.toString(),
                                      child: Text(h['hospital_name']?.toString() ?? h['hospital_id'].toString()),
                                    );
                                  }).toList(),
                                  onChanged: (v) => setState(() => selectedHospitalId = v),
                                ),
                            ],
                            if (role == 'patient') ...[
                              const SizedBox(height: 12),
                              TextField(
                                controller: dobCtrl,
                                readOnly: true,
                                onTap: pickDob,
                                decoration: inputStyle('Ngày tháng năm sinh', Icons.cake_outlined),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: ageCtrl,
                                keyboardType: TextInputType.number,
                                decoration: inputStyle('Độ tuổi', Icons.numbers_rounded),
                              ),
                              const SizedBox(height: 8),
                              const MessageBox(
                                text: 'Mã bệnh nhân sẽ được hệ thống tự cấp tăng dần, ví dụ 01, 02, 03. Không nhập thủ công để tránh lộn xộn ID.',
                                color: Color(0xFF075985),
                                background: Color(0xFFE0F2FE),
                              ),
                            ],
                            if (role == 'family') ...[
                              const SizedBox(height: 12),
                              TextField(controller: patientIdCtrl, decoration: inputStyle('Mã bệnh nhân cần theo dõi', Icons.monitor_heart_outlined)),
                            ],
                            if (role == 'hospital') ...[
                              const SizedBox(height: 12),
                              TextField(controller: hospitalNameCtrl, decoration: inputStyle('Tên bệnh viện/phòng khám', Icons.local_hospital_outlined)),
                              const SizedBox(height: 12),
                              TextField(controller: addressCtrl, decoration: inputStyle('Địa chỉ', Icons.location_on_outlined)),
                            ],
                          ],
                          const SizedBox(height: 14),
                          if (success.isNotEmpty) ...[
                            MessageBox(text: success, color: const Color(0xFF166534), background: const Color(0xFFDCFCE7)),
                            const SizedBox(height: 10),
                          ],
                          if (error.isNotEmpty) ...[
                            MessageBox(text: error, color: const Color(0xFF991B1B), background: const Color(0xFFFEE2E2)),
                            const SizedBox(height: 10),
                          ],
                          SizedBox(
                            width: double.infinity,
                            height: 56,
                            child: FilledButton(
                              onPressed: loading ? null : submit,
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                              child: loading
                                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
                                  : Text(isLogin ? 'Đăng nhập' : 'Tạo tài khoản', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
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
        ),
      ),
    );
  }
}

class RoleChip extends StatelessWidget {
  final String value;
  final String text;
  final IconData icon;
  final String current;
  final void Function(String) onTap;
  const RoleChip(this.value, this.text, this.icon, this.current, this.onTap, {super.key});

  @override
  Widget build(BuildContext context) {
    final active = value == current;
    return ChoiceChip(
      selected: active,
      selectedColor: const Color(0xFF1D4ED8),
      avatar: Icon(icon, size: 18, color: active ? Colors.white : const Color(0xFF1D4ED8)),
      label: Text(text, style: TextStyle(color: active ? Colors.white : const Color(0xFF0F172A), fontWeight: FontWeight.w900)),
      onSelected: (_) => onTap(value),
    );
  }
}

/* ============================================================
   HOME
============================================================ */
class HomePage extends StatefulWidget {
  final String token;
  final Map<String, dynamic> user;
  final Future<void> Function() onLogout;
  const HomePage({super.key, required this.token, required this.user, required this.onLogout});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;
  bool loading = true;
  String error = '';
  bool backendOnline = false;
  bool mqttConnected = false;
  DateTime? lastRefresh;

  List<Map<String, dynamic>> patients = [];
  Map<String, dynamic>? selectedPatient;
  Map<String, dynamic>? latest;
  List<Map<String, dynamic>> history = [];
  List<Map<String, dynamic>> alerts = [];
  List<Map<String, dynamic>> appointments = [];
  List<Map<String, dynamic>> activities = [];
  Timer? timer;
  String? claimedPatientId;
  DateTime? lastClaimAt;

  bool get staff => role == 'hospital';
  String get role => widget.user['role']?.toString() ?? 'patient';
  String get selectedPatientId => selectedPatient?['patient_id']?.toString() ?? widget.user['patient_id']?.toString() ?? '01';
  Map<String, String> get headers => {'Content-Type': 'application/json', 'Authorization': 'Bearer ${widget.token}'};

  @override
  void initState() {
    super.initState();
    if (role == 'admin') {
      loading = false;
      return;
    }
    loadAll();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => loadAll(showLoading: false));
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> claimDeviceForPatient(String patientId) async {
    // V27: tài khoản nào đang đăng nhập thì tự nhận thiết bị COPD_01 cho bệnh nhân đang xem.
    // Không cần bệnh viện gắn thiết bị thủ công nữa.
    final pid = patientId.trim();
    if (pid.isEmpty) return;

    // Không gọi API liên tục mỗi 2 giây để tránh ghi log quá nhiều.
    final now = DateTime.now();
    if (claimedPatientId == pid && lastClaimAt != null && now.difference(lastClaimAt!).inSeconds < 25) {
      return;
    }

    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/api/devices/claim-current'),
        headers: headers,
        body: jsonEncode({
          'device_id': 'COPD_01',
          'patient_id': pid,
        }),
      ).timeout(const Duration(seconds: 12));

      if (res.statusCode >= 200 && res.statusCode < 300) {
        claimedPatientId = pid;
        lastClaimAt = now;
      }
    } catch (_) {
      // Không chặn giao diện nếu backend đang chậm; lần refresh sau sẽ thử lại.
    }
  }

  Future<http.Response?> _safeGet(String url, {Map<String, String>? h, int seconds = 20}) async {
    try {
      return await http.get(Uri.parse(url), headers: h).timeout(Duration(seconds: seconds));
    } catch (_) {
      return null;
    }
  }

  bool _ok(http.Response? r) => r != null && r.statusCode >= 200 && r.statusCode < 300;

  Future<void> loadAll({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        loading = true;
        error = '';
      });
    }

    final healthRes = await _safeGet('$apiBaseUrl/health', seconds: 20);
    final health = _ok(healthRes) ? safeMap(healthRes!.body) : <String, dynamic>{};

    final patientRes = await _safeGet('$apiBaseUrl/api/my/patients', h: headers, seconds: 20);
    if (patientRes?.statusCode == 401) {
      await widget.onLogout();
      return;
    }

    final patientRows = _ok(patientRes) ? safeList(patientRes!.body) : patients;

    Map<String, dynamic>? chosen = selectedPatient;
    if (chosen == null || !patientRows.any((p) => p['patient_id'].toString() == chosen?['patient_id'].toString())) {
      chosen = patientRows.isNotEmpty
          ? patientRows.first
          : {
              'patient_id': widget.user['patient_id'] ?? '01',
              'full_name': widget.user['full_name'] ?? 'Bệnh nhân',
            };
    }

    final patientId = chosen['patient_id'].toString();
    await claimDeviceForPatient(patientId);

    final results = await Future.wait<http.Response?>([
      _safeGet('$apiBaseUrl/api/my/latest?patient_id=$patientId', h: headers, seconds: 20),
      _safeGet('$apiBaseUrl/api/my/history?patient_id=$patientId&limit=80', h: headers, seconds: 20),
      _safeGet('$apiBaseUrl/api/my/alerts?patient_id=$patientId&limit=50', h: headers, seconds: 20),
      _safeGet('$apiBaseUrl/api/my/appointments?patient_id=$patientId', h: headers, seconds: 20),
      _safeGet('$apiBaseUrl/api/my/activity?limit=40', h: headers, seconds: 20),
    ]);

    if (results.any((r) => r?.statusCode == 401)) {
      await widget.onLogout();
      return;
    }

    final latestRes = results[0];
    final historyRes = results[1];
    final alertsRes = results[2];
    final appointmentsRes = results[3];
    final activityRes = results[4];

    final nextLatest = _ok(latestRes)
        ? (latestRes!.body.trim() == 'null' ? null : safeMap(latestRes.body))
        : latest;

    final nextHistory = _ok(historyRes)
        ? safeList(historyRes!.body).where(isUsefulMeasurementRow).toList()
        : history;

    final nextAlerts = _ok(alertsRes) ? safeList(alertsRes!.body) : alerts;
    final nextAppointments = _ok(appointmentsRes) ? safeList(appointmentsRes!.body) : appointments;
    final nextActivities = _ok(activityRes) ? safeList(activityRes!.body) : activities;

    final latestOk = _ok(latestRes);
    final historyOk = _ok(historyRes);
    final importantDataOk = latestOk || historyOk || nextLatest != null || nextHistory.isNotEmpty;

    setState(() {
      backendOnline = health['status'] == 'OK' || backendOnline;
      mqttConnected = health['mqtt_connected'] == true || mqttConnected;
      patients = patientRows;
      selectedPatient = chosen;
      latest = nextLatest;
      history = nextHistory;
      alerts = nextAlerts;
      appointments = nextAppointments;
      activities = nextActivities;
      lastRefresh = DateTime.now();
      loading = false;
      error = importantDataOk ? '' : 'Không tải được dữ liệu mới. Kiểm tra Backend/Internet.';
    });
  }

  int monitorTabIndex() => staff ? 1 : 0;
  int historyTabIndex() => staff ? 3 : 2;

  void choosePatient(Map<String, dynamic> p, {bool openHistory = false}) {
    setState(() {
      selectedPatient = p;
      tab = openHistory ? historyTabIndex() : monitorTabIndex();
    });
    loadAll(showLoading: true);
  }

  void openMeasurementHistory() {
    setState(() => tab = historyTabIndex());
  }

  @override
  Widget build(BuildContext context) {
    if (role == 'admin') {
      return AdminDataOnlyScreen(user: widget.user, onLogout: widget.onLogout);
    }
    final tabs = <_TabItem>[];
    if (staff) tabs.add(_TabItem('Bệnh nhân', Icons.groups_rounded, PatientsScreen(
      patients: patients,
      selectedId: selectedPatientId,
      onSelect: (p) => choosePatient(p),
      onViewHistory: (p) => choosePatient(p, openHistory: true),
      onAssignDevice: (p) => assignDeviceToPatient(p),
    )));
    tabs.add(_TabItem('Theo dõi', Icons.monitor_heart_rounded, MonitorScreen(
      user: widget.user,
      patient: selectedPatient,
      latest: latest,
      history: history,
      alerts: alerts,
      loading: loading,
      error: error,
      backendOnline: backendOnline,
      mqttConnected: mqttConnected,
      lastRefresh: lastRefresh,
      onRefresh: () => loadAll(showLoading: true),
      onSos: sendSOS,
      onViewHistory: openMeasurementHistory,
    )));
    tabs.add(_TabItem('Xu hướng', Icons.show_chart_rounded, TrendsScreen(history: history, latest: latest)));
    tabs.add(_TabItem('Lịch sử đo', Icons.manage_history_rounded, MeasurementHistoryScreen(
      token: widget.token,
      headers: headers,
      user: widget.user,
      patient: selectedPatient,
      initialHistory: history,
    )));
    if (['patient', 'family', 'hospital'].contains(role)) {
      tabs.add(_TabItem('Lịch khám', Icons.event_available_rounded, AppointmentsScreen(
        token: widget.token,
        headers: headers,
        user: widget.user,
        patient: selectedPatient,
        appointments: appointments,
        staff: staff,
        reload: () => loadAll(showLoading: true),
      )));
    }
    tabs.add(_TabItem('Tài khoản', Icons.account_circle_rounded, AccountScreen(user: widget.user, patient: selectedPatient, activities: activities, onLogout: widget.onLogout)));

    if (tab >= tabs.length) tab = 0;
    final showGlobalSosLamp = globalEmergencyActive(latest);

    return Scaffold(
      body: Stack(
        children: [
          tabs[tab].screen,
          if (showGlobalSosLamp)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              right: 72,
              child: EmergencyAlarmIcon(active: true, onPressed: sendSOS),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 78,
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: tabs.map((t) => NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.icon), label: t.label)).toList(),
      ),
    );
  }

  Future<void> assignDeviceToPatient(Map<String, dynamic> patient) async {
    final patientId = patient['patient_id']?.toString() ?? '';
    final patientName = patient['full_name']?.toString() ?? 'bệnh nhân';

    if (patientId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không tìm thấy mã bệnh nhân để gắn thiết bị')),
        );
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Gắn thiết bị COPD_01'),
        content: Text(
          'Bạn muốn gắn thiết bị ESP32-S3 COPD_01 cho $patientName - mã $patientId?\n\n'
          'Từ thời điểm gắn, dữ liệu cảm biến mới sẽ lưu vào đúng bệnh nhân này.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.sensors_rounded),
            label: const Text('Gắn thiết bị'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/api/devices/assign'),
        headers: headers,
        body: jsonEncode({
          'device_id': 'COPD_01',
          'patient_id': patientId,
        }),
      ).timeout(const Duration(seconds: 25));

      final data = safeMap(res.body);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.statusCode == 200
                  ? data['message']?.toString() ?? 'Đã gắn COPD_01 cho bệnh nhân $patientId'
                  : data['message']?.toString() ?? data['error']?.toString() ?? 'Gắn thiết bị thất bại',
            ),
          ),
        );
      }

      if (res.statusCode == 200) {
        await loadAll(showLoading: true);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không kết nối được Backend khi gắn thiết bị')),
        );
      }
    }
  }

  Future<void> sendSOS() async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/api/my/sos'),
        headers: headers,
        body: jsonEncode({'patient_id': selectedPatientId, 'message': 'SOS khẩn cấp từ ứng dụng COPD Care'}),
      );
      if (mounted) {
        final ok = res.statusCode == 200;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Đã gửi SOS và lưu vào dữ liệu' : 'Gửi SOS thất bại')));
      }
      loadAll(showLoading: false);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không gửi được SOS')));
    }
  }
}

class _TabItem {
  final String label;
  final IconData icon;
  final Widget screen;
  _TabItem(this.label, this.icon, this.screen);
}


class AdminDataOnlyScreen extends StatelessWidget {
  final Map<String, dynamic> user;
  final Future<void> Function() onLogout;
  const AdminDataOnlyScreen({super.key, required this.user, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: MedicalCard(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          IconBox(icon: Icons.admin_panel_settings_rounded, color: Color(0xFF1D4ED8)),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Tài khoản quản trị dữ liệu',
                              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Admin không có giao diện theo dõi trong ứng dụng. Tài khoản admin chỉ dùng để quản lý dữ liệu trong Supabase, gồm thêm, sửa, xóa tài khoản và kiểm tra các bảng dữ liệu.',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, height: 1.45, color: Color(0xFF334155)),
                      ),
                      const SizedBox(height: 14),
                      Text('Email: ${user['email'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: FilledButton.icon(
                          onPressed: onLogout,
                          icon: const Icon(Icons.logout_rounded),
                          label: const Text('Đăng xuất', style: TextStyle(fontWeight: FontWeight.w900)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/* ============================================================
   PATIENT LIST FOR HOSPITAL
============================================================ */
class PatientsScreen extends StatelessWidget {
  final List<Map<String, dynamic>> patients;
  final String selectedId;
  final void Function(Map<String, dynamic>) onSelect;
  final void Function(Map<String, dynamic>) onViewHistory;
  final void Function(Map<String, dynamic>) onAssignDevice;

  const PatientsScreen({
    super.key,
    required this.patients,
    required this.selectedId,
    required this.onSelect,
    required this.onViewHistory,
    required this.onAssignDevice,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              const PageTitle(title: 'Danh sách bệnh nhân', subtitle: 'Bệnh viện chọn bệnh nhân để xem chỉ số, cảnh báo, lịch khám và xu hướng.'),
              const SizedBox(height: 16),
              if (patients.isEmpty) const EmptyState(icon: Icons.groups_rounded, title: 'Chưa có bệnh nhân', message: 'Khi bệnh nhân đăng ký và chọn bệnh viện, danh sách sẽ hiện ở đây.'),
              ...patients.map((p) {
                final active = p['patient_id'].toString() == selectedId;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: MedicalCard(
                    padding: const EdgeInsets.all(16),
                    child: InkWell(
                      onTap: () => onSelect(p),
                      child: Row(
                        children: [
                          IconBox(icon: Icons.person_rounded, color: active ? const Color(0xFF1D4ED8) : const Color(0xFF64748B)),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p['full_name']?.toString() ?? 'Bệnh nhân', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                                const SizedBox(height: 4),
                                Text('Mã: ${p['patient_id']} • ${p['diagnosis'] ?? 'COPD'}', style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              FilledButton(
                                onPressed: () => onSelect(p),
                                child: Text(active ? 'Đang xem' : 'Theo dõi'),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () => onViewHistory(p),
                                icon: const Icon(Icons.manage_history_rounded, size: 18),
                                label: const Text('Lịch sử đo'),
                              ),
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                onPressed: () => onAssignDevice(p),
                                icon: const Icon(Icons.sensors_rounded, size: 18),
                                label: const Text('Gắn COPD_01'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF15803D),
                                  foregroundColor: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}

/* ============================================================
   MONITOR - V48 GIAO DIEN GON + HUONG DAN DOC KET QUA
============================================================ */
class MonitorScreen extends StatelessWidget {
  final Map<String, dynamic> user;
  final Map<String, dynamic>? patient;
  final Map<String, dynamic>? latest;
  final List<Map<String, dynamic>> history;
  final List<Map<String, dynamic>> alerts;
  final bool loading;
  final String error;
  final bool backendOnline;
  final bool mqttConnected;
  final DateTime? lastRefresh;
  final VoidCallback onRefresh;
  final VoidCallback onSos;
  final VoidCallback onViewHistory;

  const MonitorScreen({
    super.key,
    required this.user,
    required this.patient,
    required this.latest,
    required this.history,
    required this.alerts,
    required this.loading,
    required this.error,
    required this.backendOnline,
    required this.mqttConnected,
    required this.lastRefresh,
    required this.onRefresh,
    required this.onSos,
    required this.onViewHistory,
  });

  @override
  Widget build(BuildContext context) {
    final rowFresh = isRecentMeasurement(latest);
    final rrRaw = numValue(latest, ['rr']);
    final rrCount = intValue(latest, ['rr_count_60s', 'rr_count', 'breath_count_60s']);
    final rrTextRaw = strValue(latest, ['rr_text', 'rr_display'], '').trim();
    final spo2Raw = numValue(latest, ['spo2']);
    final hrRaw = numValue(latest, ['hr']);
    final tempRaw = numValue(latest, ['temperature', 'temp']);
    final maxIr = numValue(latest, ['max_ir_raw', 'max_ir', 'ir_raw', 'ir']);

    final rrAvailable = rowFresh &&
        flagOrDefault(latest, ['ui_show_rr', 'rr_valid'], isValidRR(rrRaw) || rrCount > 0 || rrTextRaw.isNotEmpty) &&
        (isValidRR(rrRaw) || rrCount > 0 || (rrTextRaw.isNotEmpty && rrTextRaw != '---'));

    final maxReady = rowFresh && flagOrDefault(
      latest,
      ['max_ready', 'finger_detected', 'spo2_hr_ready', 'max30102_ready'],
      isValidSpO2(spo2Raw) && isValidHR(hrRaw),
    );

    // V48: SpO2/HR hiển thị khi số đo hợp lệ. Không khóa cứng chỉ vì MAX đang ghi trạng thái chờ.
    final spo2Available = rowFresh &&
        flagOrDefault(latest, ['ui_show_spo2', 'spo2_valid'], isValidSpO2(spo2Raw)) &&
        isValidSpO2(spo2Raw);
    final hrAvailable = rowFresh &&
        flagOrDefault(latest, ['ui_show_hr', 'hr_valid'], isValidHR(hrRaw)) &&
        isValidHR(hrRaw);
    final tempAvailable = rowFresh &&
        flagOrDefault(latest, ['ui_show_temp', 'temp_valid', 'body_temp_ready'], isValidTemp(tempRaw)) &&
        isValidTemp(tempRaw);

    final hasFullVitals = rrAvailable && spo2Available && hrAvailable && tempAvailable;
    final hasAnyVital = rrAvailable || spo2Available || hrAvailable || tempAvailable;

    final rrValueText = rrAvailable
        ? (rrTextRaw.isNotEmpty && rrTextRaw != '---'
            ? rrTextRaw.replaceAll('phut', 'phút')
            : (rrCount > 0 ? '$rrCount/1 phút' : displayNum(rrRaw)))
        : '---';
    final spo2Text = spo2Available ? displayNum(spo2Raw) : '---';
    final hrText = hrAvailable ? displayNum(hrRaw) : '---';
    final tempText = tempAvailable ? displayNum(tempRaw) : '---';

    final alertLevel = hasFullVitals ? intValue(latest, ['alert_level', 'alert']) : 0;
    final rawPredictLevel = intValue(latest, ['predict_level', 'early_warning_level', 'early_level', 'prediction_level']);
    final predictReady = rowFresh && intValue(latest, ['predict_ready', 'early_warning_ready', 'prediction_ready']) == 1;
    final predictLevel = predictReady ? rawPredictLevel : 0;
    final waitingMessage = dataPauseReason(latest);
    final alertMessage = hasFullVitals
        ? compactUiText(strValue(latest, ['alert_message', 'message'], currentAlertResultText(true, alertLevel)), fallback: currentAlertResultText(true, alertLevel), max: 96)
        : waitingMessage;

    final name = patient?['full_name']?.toString() ?? user['full_name']?.toString() ?? 'Bệnh nhân';
    final pid = patient?['patient_id']?.toString() ?? user['patient_id']?.toString() ?? '01';
    final lastTime = latest == null ? '---' : formatTime(strValue(latest, ['timestamp', 'created_at'], ''));
    final showGlobalAlert = rowFresh && ((hasFullVitals && alertLevel >= 3) || (predictReady && predictLevel >= 3));

    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: () async => onRefresh(),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Row(
                  children: [
                    Expanded(child: PageTitle(title: 'Theo dõi COPD', subtitle: '$name • Mã $pid')),
                    IconButton.filled(
                      onPressed: onRefresh,
                      icon: const Icon(Icons.refresh_rounded),
                      style: IconButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), foregroundColor: Colors.white),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  StatusChip(text: backendOnline ? 'Backend OK' : 'Backend lỗi', icon: Icons.cloud_done_rounded, color: backendOnline ? const Color(0xFF15803D) : const Color(0xFFDC2626)),
                  StatusChip(text: mqttConnected ? 'MQTT OK' : 'MQTT lỗi', icon: Icons.wifi_tethering_rounded, color: mqttConnected ? const Color(0xFF15803D) : const Color(0xFFDC2626)),
                  StatusChip(text: rowFresh ? 'Dữ liệu mới' : 'Dữ liệu cũ', icon: Icons.schedule_rounded, color: rowFresh ? const Color(0xFF15803D) : const Color(0xFFD97706)),
                ]),
                const SizedBox(height: 14),
                if (loading) const Center(child: Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator())),
                if (error.isNotEmpty) MessageBox(text: error, color: const Color(0xFF991B1B), background: const Color(0xFFFEE2E2)),
                DashboardStatusCard(
                  hasFullVitals: hasFullVitals,
                  hasAnyVital: hasAnyVital,
                  alertLevel: alertLevel,
                  alertMessage: alertMessage,
                  lastTime: lastTime,
                  maxReady: maxReady,
                  maxIr: maxIr,
                ),
                const SizedBox(height: 14),
                GridView.count(
                  crossAxisCount: MediaQuery.of(context).size.width > 760 ? 4 : 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.12,
                  children: [
                    CompactVitalCard(title: 'RR', subtitle: 'Nhịp thở', value: rrValueText, unit: rrValueText.contains('/1') ? '' : 'lần/phút', icon: Icons.air_rounded, color: const Color(0xFF1D4ED8), explain: rrAvailable ? rrNote(rrRaw > 0 ? rrRaw : rrCount.toDouble()) : 'Chờ Flex'),
                    CompactVitalCard(title: 'SpO₂', subtitle: 'Oxy máu', value: spo2Text, unit: '%', icon: Icons.bloodtype_rounded, color: const Color(0xFF15803D), explain: spo2Available ? spo2Note(spo2Raw) : 'Chờ MAX'),
                    CompactVitalCard(title: 'HR', subtitle: 'Nhịp tim', value: hrText, unit: 'bpm', icon: Icons.favorite_rounded, color: const Color(0xFFDC2626), explain: hrAvailable ? hrNote(hrRaw) : 'Chờ MAX'),
                    CompactVitalCard(title: 'Temp', subtitle: 'Nhiệt độ', value: tempText, unit: '°C', icon: Icons.thermostat_rounded, color: const Color(0xFFD97706), explain: tempAvailable ? tempNote(tempRaw) : 'Chờ cảm biến'),
                  ],
                ),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: AlertResultCard(title: 'Hiện tại', result: currentAlertResultText(hasFullVitals, alertLevel), level: alertLevel, ready: hasFullVitals, icon: Icons.health_and_safety_rounded)),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: AlertResultCard(title: 'Dự báo 5 phút', result: earlyAlertResultText(predictReady, predictLevel), level: predictLevel, ready: predictReady, icon: Icons.tips_and_updates_rounded)),
                ]),
                const SizedBox(height: 14),
                QuickGuideButton(
                  onOpen: () => showReadingGuideSheet(
                    context,
                    rrText: rrValueText,
                    rrAvailable: rrAvailable,
                    rrValue: rrRaw > 0 ? rrRaw : rrCount.toDouble(),
                    spo2Text: spo2Text,
                    spo2Available: spo2Available,
                    spo2Value: spo2Raw,
                    hrText: hrText,
                    hrAvailable: hrAvailable,
                    hrValue: hrRaw,
                    tempText: tempText,
                    tempAvailable: tempAvailable,
                    tempValue: tempRaw,
                    hasFullVitals: hasFullVitals,
                    alertLevel: alertLevel,
                    predictReady: predictReady,
                    predictLevel: predictLevel,
                    maxReady: maxReady,
                    maxIr: maxIr,
                  ),
                ),
                const SizedBox(height: 14),
                if (history.length >= 2) BreathingWaveCard(history: history, compact: true),
                const SizedBox(height: 14),
                BigSOSButton(onPressed: onSos),
                if (showGlobalAlert) const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DashboardStatusCard extends StatelessWidget {
  final bool hasFullVitals;
  final bool hasAnyVital;
  final int alertLevel;
  final String alertMessage;
  final String lastTime;
  final bool maxReady;
  final double maxIr;

  const DashboardStatusCard({
    super.key,
    required this.hasFullVitals,
    required this.hasAnyVital,
    required this.alertLevel,
    required this.alertMessage,
    required this.lastTime,
    required this.maxReady,
    required this.maxIr,
  });

  @override
  Widget build(BuildContext context) {
    final color = hasFullVitals ? alertLevelColor(alertLevel) : const Color(0xFF64748B);
    final title = hasFullVitals ? currentAlertResultText(true, alertLevel) : (hasAnyVital ? 'Đang chờ đủ chỉ số' : 'Chưa đủ dữ liệu');
    final maxText = maxReady ? 'MAX đã có chỉ số' : (maxIr > 0 ? 'MAX đã kết nối, chờ tín hiệu tay' : 'MAX chưa có dữ liệu');

    return MedicalCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconBox(icon: hasFullVitals ? Icons.verified_rounded : Icons.sensors_rounded, color: color),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color)),
            const SizedBox(height: 4),
            Text('Cập nhật: $lastTime', style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w800)),
          ])),
        ]),
        const SizedBox(height: 12),
        Text(alertMessage, style: const TextStyle(color: Color(0xFF334155), fontWeight: FontWeight.w800, height: 1.35)),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE2E8F0))),
          child: Text(maxText, style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w800)),
        ),
      ]),
    );
  }
}

class CompactVitalCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String value;
  final String unit;
  final IconData icon;
  final Color color;
  final String explain;

  const CompactVitalCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.unit,
    required this.icon,
    required this.color,
    required this.explain,
  });

  @override
  Widget build(BuildContext context) => MedicalCard(
    padding: const EdgeInsets.all(14),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: color, size: 24),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 15))),
      ]),
      const Spacer(),
      Text(subtitle, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w800, fontSize: 12)),
      const SizedBox(height: 4),
      FittedBox(child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(value, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
        if (unit.isNotEmpty) ...[
          const SizedBox(width: 4),
          Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(unit, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w900, fontSize: 12))),
        ],
      ])),
      const SizedBox(height: 4),
      Text(explain, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w800, fontSize: 12)),
    ]),
  );
}

class QuickGuideButton extends StatelessWidget {
  final VoidCallback onOpen;
  const QuickGuideButton({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) => MedicalCard(
    padding: const EdgeInsets.all(14),
    child: Row(children: [
      const IconBox(icon: Icons.menu_book_rounded, color: Color(0xFF1D4ED8)),
      const SizedBox(width: 12),
      const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Hướng dẫn đọc kết quả', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        SizedBox(height: 3),
        Text('Giải thích ngắn gọn RR, SpO₂, HR, nhiệt độ và cảnh báo.', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700)),
      ])),
      FilledButton.icon(onPressed: onOpen, icon: const Icon(Icons.info_outline_rounded, size: 18), label: const Text('Xem')), 
    ]),
  );
}


void showReadingGuideSheet(
  BuildContext context, {
  required String rrText,
  required bool rrAvailable,
  required double rrValue,
  required String spo2Text,
  required bool spo2Available,
  required double spo2Value,
  required String hrText,
  required bool hrAvailable,
  required double hrValue,
  required String tempText,
  required bool tempAvailable,
  required double tempValue,
  required bool hasFullVitals,
  required int alertLevel,
  required bool predictReady,
  required int predictLevel,
  required bool maxReady,
  required double maxIr,
}) {
  showDialog(
    context: context,
    barrierDismissible: true,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: MedicalCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
                decoration: const BoxDecoration(
                  color: Color(0xFF1D4ED8),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.menu_book_rounded, color: Colors.white),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Hướng dẫn đọc kết quả',
                        style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      tooltip: 'Đóng',
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: ReadingGuideContent(
                    rrText: rrText,
                    rrAvailable: rrAvailable,
                    rrValue: rrValue,
                    spo2Text: spo2Text,
                    spo2Available: spo2Available,
                    spo2Value: spo2Value,
                    hrText: hrText,
                    hrAvailable: hrAvailable,
                    hrValue: hrValue,
                    tempText: tempText,
                    tempAvailable: tempAvailable,
                    tempValue: tempValue,
                    hasFullVitals: hasFullVitals,
                    alertLevel: alertLevel,
                    predictReady: predictReady,
                    predictLevel: predictLevel,
                    maxReady: maxReady,
                    maxIr: maxIr,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ReadingGuideContent extends StatelessWidget {
  final String rrText;
  final bool rrAvailable;
  final double rrValue;
  final String spo2Text;
  final bool spo2Available;
  final double spo2Value;
  final String hrText;
  final bool hrAvailable;
  final double hrValue;
  final String tempText;
  final bool tempAvailable;
  final double tempValue;
  final bool hasFullVitals;
  final int alertLevel;
  final bool predictReady;
  final int predictLevel;
  final bool maxReady;
  final double maxIr;

  const ReadingGuideContent({
    super.key,
    required this.rrText,
    required this.rrAvailable,
    required this.rrValue,
    required this.spo2Text,
    required this.spo2Available,
    required this.spo2Value,
    required this.hrText,
    required this.hrAvailable,
    required this.hrValue,
    required this.tempText,
    required this.tempAvailable,
    required this.tempValue,
    required this.hasFullVitals,
    required this.alertLevel,
    required this.predictReady,
    required this.predictLevel,
    required this.maxReady,
    required this.maxIr,
  });

  String get summaryText {
    if (hasFullVitals) return 'Đủ 4 chỉ số. Kết quả hiện tại: ${currentAlertResultText(true, alertLevel)}.';
    if (rrAvailable || spo2Available || hrAvailable || tempAvailable) return 'Đang có một phần dữ liệu. App chờ đủ RR, SpO₂, HR và nhiệt độ để kết luận cảnh báo.';
    if (maxIr > 0 && !maxReady) return 'MAX đã kết nối nhưng chưa có chỉ số SpO₂/HR hợp lệ. Cần đặt tay đúng và giữ yên.';
    return 'Chưa có dữ liệu đo hợp lệ từ thiết bị.';
  }

  String get patientQuickGuide {
    if (hasFullVitals) {
      final result = currentAlertResultText(true, alertLevel);
      return 'Đọc 4 ô chỉ số trước, sau đó xem kết quả cảnh báo. Hiện tại: $result.';
    }
    return 'Ô nào hiện --- là cảm biến đó chưa có dữ liệu. Hãy đặt tay/đeo cảm biến đúng rồi chờ vài giây.';
  }

  String get actionGuide {
    if (!hasFullVitals) return 'Chưa đủ dữ liệu: kiểm tra cảm biến đang hiện ---. Không kết luận cảnh báo lúc này.';
    if (alertLevel >= 3) return 'Mức đỏ: cần báo người nhà hoặc nhân viên y tế, theo dõi sát triệu chứng.';
    if (alertLevel >= 2) return 'Mức vàng: nghỉ ngơi, đo lại và theo dõi xem chỉ số có ổn định không.';
    return 'Mức xanh: chỉ số đang ổn định, tiếp tục theo dõi bình thường.';
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    GuideInfoCard(
      icon: Icons.person_search_rounded,
      color: const Color(0xFF1D4ED8),
      title: 'Cách đọc nhanh cho bệnh nhân',
      text: patientQuickGuide,
    ),
    GuideInfoCard(
      icon: Icons.air_rounded,
      color: const Color(0xFF1D4ED8),
      title: "RR - Nhịp thở: $rrText${rrText.contains('/') || rrText == '---' ? '' : ' lần/phút'}",
      text: rrAvailable
          ? '${rrNote(rrValue)}. RR là số lần thở trong 1 phút.'
          : 'Chưa có RR. Đeo Flex ở bụng, ngồi yên và thở tự nhiên.',
    ),
    GuideInfoCard(
      icon: Icons.bloodtype_rounded,
      color: const Color(0xFF15803D),
      title: "SpO₂ - Oxy máu: $spo2Text${spo2Text == '---' ? '' : '%'}",
      text: spo2Available
          ? '${spo2Note(spo2Value)}. SpO₂ cho biết lượng oxy trong máu.'
          : 'Chưa có SpO₂. Đặt ngón tay phủ cảm biến và giữ yên.',
    ),
    GuideInfoCard(
      icon: Icons.favorite_rounded,
      color: const Color(0xFFDC2626),
      title: "HR - Nhịp tim: $hrText${hrText == '---' ? '' : ' bpm'}",
      text: hrAvailable
          ? '${hrNote(hrValue)}. HR là số nhịp tim trong 1 phút.'
          : 'Chưa có HR. Giữ tay ổn định trên cảm biến MAX30102.',
    ),
    GuideInfoCard(
      icon: Icons.thermostat_rounded,
      color: const Color(0xFFD97706),
      title: "Temp - Nhiệt độ: $tempText${tempText == '---' ? '' : ' °C'}",
      text: tempAvailable
          ? '${tempNote(tempValue)}. Nhiệt độ hỗ trợ theo dõi tình trạng cơ thể.'
          : 'Chưa có nhiệt độ. Cần để cảm biến tiếp xúc ổn định.',
    ),
    GuideInfoCard(
      icon: Icons.health_and_safety_rounded,
      color: alertLevelColor(hasFullVitals ? alertLevel : 0),
      title: 'Kết quả hiện tại',
      text: actionGuide,
    ),
    GuideInfoCard(
      icon: Icons.tips_and_updates_rounded,
      color: const Color(0xFF0891B2),
      title: 'Dự báo 5 phút',
      text: predictReady
          ? '${earlyAlertResultText(true, predictLevel)}. Đây là xu hướng gần, đọc kèm kết quả hiện tại.'
          : 'Chưa đủ dữ liệu liên tục để dự báo.',
    ),
    const MessageBox(
      text: 'Lưu ý: Ứng dụng chỉ hỗ trợ theo dõi tại nhà, không thay thế bác sĩ.',
      color: Color(0xFF075985),
      background: Color(0xFFE0F2FE),
    ),
  ]);
}

class GuideInfoCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String text;
  const GuideInfoCard({super.key, required this.icon, required this.color, required this.title, required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: MedicalCard(
      padding: const EdgeInsets.all(16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconBox(icon: icon, color: color),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
          const SizedBox(height: 5),
          Text(text, style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w700, height: 1.35)),
        ])),
      ]),
    ),
  );
}

/* ============================================================
   TRENDS: SÓNG NHỊP THỞ + 4 BIỂU ĐỒ V2 + PHÂN TÍCH DỄ HIỂU
============================================================ */
class TrendsScreen extends StatelessWidget {
  final List<Map<String, dynamic>> history;
  final Map<String, dynamic>? latest;
  const TrendsScreen({super.key, required this.history, required this.latest});

  @override
  Widget build(BuildContext context) {
    final rr = extract(history, ['rr']);
    final spo2 = extract(history, ['spo2']);
    final hr = extract(history, ['hr']);
    final temp = extract(history, ['temperature', 'temp']);

    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              const PageTitle(title: 'Xu hướng sức khỏe', subtitle: 'Biểu đồ có phân tích bằng chữ để người cao tuổi dễ hiểu.'),
              const SizedBox(height: 16),
              BreathingWaveCard(history: history, compact: false),
              const SizedBox(height: 16),
              TrendChartCard(title: 'Nhịp thở RR', unit: 'lần/phút', values: rr, icon: Icons.air_rounded, analysis: analyzeRR(rr)),
              TrendChartCard(title: 'SpO₂', unit: '%', values: spo2, icon: Icons.bloodtype_rounded, analysis: analyzeSpo2(spo2)),
              TrendChartCard(title: 'Nhịp tim HR', unit: 'bpm', values: hr, icon: Icons.favorite_rounded, analysis: analyzeHR(hr)),
              TrendChartCard(title: 'Nhiệt độ', unit: '°C', values: temp, icon: Icons.thermostat_rounded, analysis: analyzeTemp(temp)),
            ],
          ),
        ),
      ),
    );
  }
}

class BreathingWaveCard extends StatelessWidget {
  final List<Map<String, dynamic>> history;
  final bool compact;
  const BreathingWaveCard({super.key, required this.history, required this.compact});

  @override
  Widget build(BuildContext context) {
    final rrValues = extract(history, ['rr']).reversed.toList();
    final analysis = rrValues.length < 2
        ? 'Chưa đủ dữ liệu nhịp thở.'
        : breathingWaveExplain(rrValues);

    return MedicalCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBox(icon: Icons.waves_rounded, color: Color(0xFF1D4ED8)),
          const SizedBox(width: 12),
          const Expanded(child: Text('Xu hướng nhịp thở', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(color: const Color(0xFFE0F2FE), borderRadius: BorderRadius.circular(999)),
            child: const Text('gần nhất', style: TextStyle(color: Color(0xFF075985), fontSize: 12, fontWeight: FontWeight.w900)),
          ),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: compact ? 105 : 180,
          child: CustomPaint(
            painter: BreathWavePainter(values: rrValues),
            child: Container(),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFBFDBFE))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_rounded, color: Color(0xFF1D4ED8), size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(analysis, style: const TextStyle(color: Color(0xFF1E3A8A), fontWeight: FontWeight.w800, height: 1.35))),
          ]),
        ),
      ]),
    );
  }
}

class BreathWavePainter extends CustomPainter {
  final List<double> values;
  BreathWavePainter({required this.values});

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = const Color(0xFFE2E8F0)..strokeWidth = 1;
    final normal = Paint()..color = const Color(0xFFBBF7D0)..strokeWidth = 2;
    final line = Paint()
      ..shader = const LinearGradient(colors: [Color(0xFF1D4ED8), Color(0xFF06B6D4)]).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = const Color(0xFF1D4ED8).withOpacity(0.10)..style = PaintingStyle.fill;

    for (int i = 1; i <= 3; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final normalTop = _mapY(20, size);
    final normalBottom = _mapY(12, size);
    canvas.drawRect(Rect.fromLTRB(0, normalTop, size.width, normalBottom), Paint()..color = const Color(0xFFDCFCE7).withOpacity(0.8));
    canvas.drawLine(Offset(0, normalTop), Offset(size.width, normalTop), normal);
    canvas.drawLine(Offset(0, normalBottom), Offset(size.width, normalBottom), normal);

    if (values.length < 2) {
      final path = Path();
      for (double x = 0; x <= size.width; x += 6) {
        final y = size.height / 2 + math.sin(x / 18) * 14;
        if (x == 0) path.moveTo(x, y); else path.lineTo(x, y);
      }
      canvas.drawPath(path, line..color = const Color(0xFF94A3B8));
      return;
    }

    final last = values.length > 28 ? values.sublist(values.length - 28) : values;
    final points = <Offset>[];
    for (int i = 0; i < last.length; i++) {
      final x = i * size.width / (last.length - 1);
      final y = _mapY(last[i], size);
      points.add(Offset(x, y));
    }

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      final p0 = points[i - 1];
      final p1 = points[i];
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(points.last.dx, points.last.dy);

    final fillPath = Path.from(path)..lineTo(size.width, size.height)..lineTo(0, size.height)..close();
    canvas.drawPath(fillPath, fill);
    canvas.drawPath(path, line);

    final dotPaint = Paint()..color = const Color(0xFF1D4ED8);
    for (final p in points) {
      canvas.drawCircle(p, 3.5, dotPaint);
    }
  }

  double _mapY(double rr, Size size) {
    final clamped = rr.clamp(0, 40).toDouble();
    return size.height - (clamped / 40) * (size.height - 12) - 6;
  }

  @override
  bool shouldRepaint(covariant BreathWavePainter oldDelegate) => oldDelegate.values != values;
}

class TrendChartCard extends StatelessWidget {
  final String title;
  final String unit;
  final List<double> values;
  final IconData icon;
  final String analysis;
  const TrendChartCard({super.key, required this.title, required this.unit, required this.values, required this.icon, required this.analysis});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: MedicalCard(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconBox(icon: icon, color: const Color(0xFF1D4ED8)),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
            Text(values.isEmpty ? '---' : '${average(values).toStringAsFixed(1)} $unit', style: const TextStyle(color: Color(0xFF1D4ED8), fontWeight: FontWeight.w900)),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            height: 150,
            child: values.length < 2
                ? const Center(child: Text('Chưa đủ dữ liệu để vẽ biểu đồ', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700)))
                : CustomPaint(painter: SparklinePainter(values: values.reversed.toList()), child: Container()),
          ),
          const SizedBox(height: 12),
          MessageBox(text: analysis, color: const Color(0xFF075985), background: const Color(0xFFE0F2FE)),
        ]),
      ),
    );
  }
}

class SparklinePainter extends CustomPainter {
  final List<double> values;
  SparklinePainter({required this.values});
  @override
  void paint(Canvas canvas, Size size) {
    final axis = Paint()..color = const Color(0xFFE2E8F0)..strokeWidth = 1;
    for (int i = 1; i <= 3; i++) canvas.drawLine(Offset(0, size.height * i / 4), Offset(size.width, size.height * i / 4), axis);
    if (values.length < 2) return;
    double minV = values.reduce(math.min);
    double maxV = values.reduce(math.max);
    final range = maxV - minV == 0 ? 1 : maxV - minV;
    final pts = <Offset>[];
    for (int i = 0; i < values.length; i++) {
      final x = i * size.width / (values.length - 1);
      final y = size.height - ((values[i] - minV) / range) * (size.height - 16) - 8;
      pts.add(Offset(x, y));
    }
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) path.lineTo(p.dx, p.dy);
    final fillPath = Path.from(path)..lineTo(size.width, size.height)..lineTo(0, size.height)..close();
    canvas.drawPath(fillPath, Paint()..color = const Color(0xFF1D4ED8).withOpacity(0.10));
    canvas.drawPath(path, Paint()..color = const Color(0xFF1D4ED8)..strokeWidth = 4..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);
  }
  @override
  bool shouldRepaint(covariant SparklinePainter oldDelegate) => oldDelegate.values != values;
}


/* ============================================================
   MEASUREMENT HISTORY: XEM LỊCH SỬ ĐO MỚI NHẤT / THEO NGÀY
============================================================ */
class MeasurementHistoryScreen extends StatefulWidget {
  final String token;
  final Map<String, String> headers;
  final Map<String, dynamic> user;
  final Map<String, dynamic>? patient;
  final List<Map<String, dynamic>> initialHistory;

  const MeasurementHistoryScreen({
    super.key,
    required this.token,
    required this.headers,
    required this.user,
    required this.patient,
    required this.initialHistory,
  });

  @override
  State<MeasurementHistoryScreen> createState() => _MeasurementHistoryScreenState();
}

class _MeasurementHistoryScreenState extends State<MeasurementHistoryScreen> {
  bool loading = false;
  String error = '';
  DateTime? selectedDate;
  List<Map<String, dynamic>> rows = [];

  String get patientId => widget.patient?['patient_id']?.toString() ?? widget.user['patient_id']?.toString() ?? '01';
  String get patientName => widget.patient?['full_name']?.toString() ?? widget.user['full_name']?.toString() ?? 'Bệnh nhân';

  @override
  void initState() {
    super.initState();
    rows = widget.initialHistory.where(isUsefulMeasurementRow).toList();
  }

  @override
  void didUpdateWidget(covariant MeasurementHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldId = oldWidget.patient?['patient_id']?.toString() ?? oldWidget.user['patient_id']?.toString() ?? '01';
    if (oldId != patientId) {
      selectedDate = null;
      rows = widget.initialHistory.where(isUsefulMeasurementRow).toList();
      error = '';
    }
  }

  Future<void> loadHistory({DateTime? date, bool latest = false}) async {
    setState(() {
      loading = true;
      error = '';
      if (latest) selectedDate = null;
      if (date != null) selectedDate = date;
    });

    final dateQuery = selectedDate == null ? '' : '&date=${dateOnly(selectedDate!)}';

    try {
      final res = await http
          .get(
            Uri.parse('$apiBaseUrl/api/my/history?patient_id=${Uri.encodeComponent(patientId)}&limit=300$dateQuery&track=1'),
            headers: widget.headers,
          )
          .timeout(const Duration(seconds: 25));

      if (res.statusCode != 200) {
        final data = safeMap(res.body);
        setState(() {
          loading = false;
          error = data['message']?.toString() ?? data['error']?.toString() ?? 'Không tải được lịch sử đo';
        });
        return;
      }

      setState(() {
        rows = safeList(res.body).where(isUsefulMeasurementRow).toList();
        loading = false;
      });
    } catch (_) {
      setState(() {
        loading = false;
        error = 'Không kết nối được Backend khi tải lịch sử đo.';
      });
    }
  }

  Future<void> pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDate ?? now,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 1),
      helpText: 'Chọn ngày cần xem lịch sử đo',
      cancelText: 'Hủy',
      confirmText: 'Xem ngày này',
    );
    if (picked != null) await loadHistory(date: picked);
  }

  @override
  Widget build(BuildContext context) {
    final summary = measurementSummary(rows, selectedDate);
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: () => loadHistory(date: selectedDate, latest: selectedDate == null),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                PageTitle(
                  title: 'Lịch sử đo',
                  subtitle: '$patientName • $patientId',
                ),
                const SizedBox(height: 16),
                MedicalCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: const [
                      IconBox(icon: Icons.manage_history_rounded, color: Color(0xFF1D4ED8)),
                      SizedBox(width: 12),
                      Expanded(child: Text('Xem lịch sử đo của bệnh nhân', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
                    ]),
                    const SizedBox(height: 10),
                    Text(
                      selectedDate == null
                          ? 'Đang hiển thị các lần đo mới nhất của bệnh nhân này.'
                          : 'Đang hiển thị lịch sử đo ngày ${formatDateOnly(selectedDate!)} của đúng bệnh nhân này.',
                      style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w700, height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: loading ? null : () => loadHistory(latest: true),
                          icon: const Icon(Icons.new_releases_rounded),
                          label: const Text('Mới nhất', style: TextStyle(fontWeight: FontWeight.w900)),
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1D4ED8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: loading ? null : pickDate,
                          icon: const Icon(Icons.calendar_month_rounded),
                          label: const Text('Chọn ngày', style: TextStyle(fontWeight: FontWeight.w900)),
                          style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                        ),
                      ),
                    ]),
                  ]),
                ),
                const SizedBox(height: 16),
                MessageBox(text: summary, color: const Color(0xFF075985), background: const Color(0xFFE0F2FE)),
                if (loading) const Center(child: Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator())),
                if (error.isNotEmpty) MessageBox(text: error, color: const Color(0xFF991B1B), background: const Color(0xFFFEE2E2)),
                if (!loading && rows.isEmpty)
                  const EmptyState(icon: Icons.history_rounded, title: 'Chưa có dữ liệu đo', message: 'Ngày này chưa có dữ liệu hoặc thiết bị chưa gửi dữ liệu cho bệnh nhân đang chọn.'),
                ...rows.map((row) => MeasurementHistoryTile(row: row)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MeasurementHistoryShortcut extends StatelessWidget {
  final String patientId;
  final VoidCallback onPressed;
  const MeasurementHistoryShortcut({super.key, required this.patientId, required this.onPressed});

  @override
  Widget build(BuildContext context) => MedicalCard(
    padding: const EdgeInsets.all(18),
    child: Row(children: [
      const IconBox(icon: Icons.history_rounded, color: Color(0xFF1D4ED8)),
      const SizedBox(width: 14),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Lịch sử đo của bệnh nhân', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        Text('Xem mới nhất hoặc chọn ngày cần xem lại cho mã $patientId', style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, height: 1.35)),
      ])),
      FilledButton.icon(onPressed: onPressed, icon: const Icon(Icons.manage_history_rounded), label: const Text('Xem')),
    ]),
  );
}

class MeasurementHistoryTile extends StatelessWidget {
  final Map<String, dynamic> row;
  const MeasurementHistoryTile({super.key, required this.row});

  @override
  Widget build(BuildContext context) {
    final rr = numValue(row, ['rr']);
    final spo2 = numValue(row, ['spo2']);
    final hr = numValue(row, ['hr']);
    final temp = numValue(row, ['temperature', 'temp']);
    final level = intValue(row, ['alert_level', 'alert']);
    final color = level >= 3 ? const Color(0xFFDC2626) : level > 0 ? const Color(0xFFD97706) : const Color(0xFF15803D);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MedicalCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconBox(icon: Icons.monitor_heart_rounded, color: color),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(formatTime(strValue(row, ['timestamp', 'created_at'], '')), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
              const SizedBox(height: 4),
              Text(strValue(row, ['alert_message', 'message'], level > 0 ? 'Có cảnh báo' : 'Bình thường'), style: TextStyle(color: color, fontWeight: FontWeight.w800)),
            ])),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            MiniMeasure('RR', displayNum(rr), 'lần/phút'),
            MiniMeasure('SpO₂', displayNum(spo2), '%'),
            MiniMeasure('HR', displayNum(hr), 'bpm'),
            MiniMeasure('Nhiệt độ', displayNum(temp), '°C'),
          ]),
        ]),
      ),
    );
  }
}

class MiniMeasure extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  const MiniMeasure(this.label, this.value, this.unit, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 112,
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
    decoration: BoxDecoration(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFE2E8F0)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w900, fontSize: 12)),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w900, fontSize: 18)),
      Text(unit, style: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w700, fontSize: 11)),
    ]),
  );
}

/* ============================================================
   APPOINTMENTS
============================================================ */
class AppointmentsScreen extends StatefulWidget {
  final String token;
  final Map<String, String> headers;
  final Map<String, dynamic> user;
  final Map<String, dynamic>? patient;
  final List<Map<String, dynamic>> appointments;
  final bool staff;
  final VoidCallback reload;
  const AppointmentsScreen({super.key, required this.token, required this.headers, required this.user, required this.patient, required this.appointments, required this.staff, required this.reload});

  @override
  State<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends State<AppointmentsScreen> {
  String day = DateTime.now().add(const Duration(days: 1)).toIso8601String().substring(0, 10);
  String slot = '08:00';
  final reasonCtrl = TextEditingController(text: 'Tái khám COPD định kỳ');
  List<Map<String, dynamic>> staffAppointments = [];
  bool loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.staff) loadStaffAppointments();
  }

  Future<void> loadStaffAppointments() async {
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/api/hospital/appointments'), headers: widget.headers);
      setState(() => staffAppointments = safeList(res.body));
    } catch (_) {}
  }

  Future<void> createAppointment() async {
    setState(() => loading = true);
    try {
      final body = {
        'hospital_id': widget.patient?['hospital_id']?.toString() ?? widget.user['hospital_id']?.toString() ?? '',
        'patient_id': widget.patient?['patient_id']?.toString() ?? widget.user['patient_id']?.toString() ?? '01',
        'patient_name': widget.patient?['full_name']?.toString() ?? widget.user['full_name']?.toString() ?? 'Bệnh nhân',
        'appointment_date': day,
        'appointment_time': slot,
        'reason': reasonCtrl.text.trim(),
      };
      final res = await http.post(Uri.parse('$apiBaseUrl/api/my/appointments'), headers: widget.headers, body: jsonEncode(body));
      final data = safeMap(res.body);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(data['message']?.toString() ?? (res.statusCode == 200 ? 'Đã đặt lịch' : 'Đặt lịch lỗi'))));
      widget.reload();
      if (widget.staff) loadStaffAppointments();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không đặt được lịch')));
    }
    setState(() => loading = false);
  }

  Future<void> updateStatus(String id, String status) async {
    await http.patch(Uri.parse('$apiBaseUrl/api/hospital/appointments/$id/status'), headers: widget.headers, body: jsonEncode({'status': status}));
    loadStaffAppointments();
    widget.reload();
  }

  @override
  Widget build(BuildContext context) {
    final slots = ['08:00', '09:30', '10:30', '14:00', '15:30', '16:30'];
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              const PageTitle(title: 'Lịch tái khám', subtitle: 'Bệnh nhân/người nhà đặt lịch; bệnh viện nhận lịch hẹn để xác nhận và theo dõi.'),
              const SizedBox(height: 16),
              if (!widget.staff) ...[
                MedicalCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Đặt lịch mới', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 12),
                    TextField(controller: TextEditingController(text: day), readOnly: true, decoration: inputStyle('Ngày khám', Icons.calendar_month_outlined), onTap: () async {
                      final picked = await showDatePicker(context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 60)), initialDate: DateTime.tryParse(day) ?? DateTime.now());
                      if (picked != null) setState(() => day = picked.toIso8601String().substring(0, 10));
                    }),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: slots.map((s) => ChoiceChip(label: Text(s), selected: slot == s, onSelected: (_) => setState(() => slot = s))).toList()),
                    const SizedBox(height: 12),
                    TextField(controller: reasonCtrl, decoration: inputStyle('Lý do khám', Icons.edit_note_outlined)),
                    const SizedBox(height: 12),
                    SizedBox(width: double.infinity, height: 52, child: FilledButton.icon(onPressed: loading ? null : createAppointment, icon: const Icon(Icons.event_available_rounded), label: const Text('Đặt lịch và thông báo bệnh viện', style: TextStyle(fontWeight: FontWeight.w900)))),
                  ]),
                ),
                const SizedBox(height: 16),
              ],
              if (widget.staff) ...[
                const Text('Danh sách lịch bệnh viện', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 10),
                ...staffAppointments.map((a) => AppointmentCard(row: a, staff: true, onStatus: updateStatus)),
              ] else ...[
                const Text('Lịch của bệnh nhân', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 10),
                ...widget.appointments.map((a) => AppointmentCard(row: a, staff: false, onStatus: updateStatus)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class AppointmentCard extends StatelessWidget {
  final Map<String, dynamic> row;
  final bool staff;
  final Future<void> Function(String id, String status) onStatus;
  const AppointmentCard({super.key, required this.row, required this.staff, required this.onStatus});
  @override
  Widget build(BuildContext context) {
    final id = row['appointment_id']?.toString() ?? '';
    final status = row['status']?.toString() ?? 'pending';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MedicalCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${row['appointment_date']} • ${row['appointment_time']} • STT ${row['queue_number']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Text('${row['patient_name'] ?? row['patient_id']} - ${row['reason'] ?? ''}', style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          StatusChip(text: statusText(status), icon: Icons.info_rounded, color: statusColor(status)),
          if (staff) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(onPressed: () => onStatus(id, 'confirmed'), child: const Text('Xác nhận')),
              OutlinedButton(onPressed: () => onStatus(id, 'done'), child: const Text('Đã khám')),
              OutlinedButton(onPressed: () => onStatus(id, 'cancelled'), child: const Text('Hủy')),
            ]),
          ],
        ]),
      ),
    );
  }
}

/* ============================================================
   ACCOUNT / ACTIVITY
============================================================ */
class AccountScreen extends StatelessWidget {
  final Map<String, dynamic> user;
  final Map<String, dynamic>? patient;
  final List<Map<String, dynamic>> activities;
  final Future<void> Function() onLogout;
  const AccountScreen({super.key, required this.user, required this.patient, required this.activities, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MedicalBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              const PageTitle(title: 'Tài khoản & nhật ký', subtitle: 'Đăng nhập, đăng ký, đặt lịch, SOS và cập nhật trạng thái được lưu vào dữ liệu.'),
              const SizedBox(height: 16),
              MedicalCard(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  InfoRow('Người dùng', user['full_name']?.toString() ?? '---'),
                  InfoRow('Email', user['email']?.toString() ?? '---'),
                  InfoRow('Vai trò', roleName(user['role']?.toString() ?? '---')),
                  InfoRow('Bệnh viện', user['hospital_id']?.toString() ?? '---'),
                  InfoRow('Bệnh nhân đang xem', patient?['patient_id']?.toString() ?? user['patient_id']?.toString() ?? '---'),
                ]),
              ),
              const SizedBox(height: 16),
              const Text('Nhật ký hoạt động gần đây', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 10),
              if (activities.isEmpty) const EmptyState(icon: Icons.receipt_long_rounded, title: 'Chưa có nhật ký', message: 'Khi đăng nhập, đăng ký, đặt lịch hoặc SOS, hệ thống sẽ lưu tại đây.'),
              ...activities.map((a) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: MedicalCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a['action']?.toString() ?? 'Hoạt động', style: const TextStyle(fontWeight: FontWeight.w900)),
                    const SizedBox(height: 4),
                    Text(formatTime(a['created_at']?.toString() ?? ''), style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700)),
                  ]),
                ),
              )),
              const SizedBox(height: 18),
              SizedBox(height: 56, child: OutlinedButton.icon(onPressed: onLogout, icon: const Icon(Icons.logout_rounded), label: const Text('Đăng xuất', style: TextStyle(fontWeight: FontWeight.w900)), style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFDC2626), side: const BorderSide(color: Color(0xFFDC2626))))),
            ],
          ),
        ),
      ),
    );
  }
}

/* ============================================================
   COMMON WIDGETS
============================================================ */
class AppLogo extends StatelessWidget {
  const AppLogo({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 92, height: 92,
    decoration: BoxDecoration(color: const Color(0xFF1D4ED8), borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: const Color(0xFF1D4ED8).withOpacity(0.25), blurRadius: 24, offset: const Offset(0, 16))]),
    child: const Icon(Icons.health_and_safety_rounded, color: Colors.white, size: 52),
  );
}

class MedicalBackground extends StatelessWidget {
  final Widget child;
  const MedicalBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFFEFF6FF), Color(0xFFF8FAFC), Color(0xFFE0F2FE)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
    child: child,
  );
}

class MedicalCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const MedicalCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), border: Border.all(color: const Color(0xFFE2E8F0)), boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.055), blurRadius: 20, offset: const Offset(0, 12))]),
    child: child,
  );
}


bool globalEmergencyActive(Map<String, dynamic>? latest) {
  if (latest == null) return false;
  final current = intValue(latest, ['current_alert', 'alert_level', 'alert']);
  final predictReady = intValue(latest, ['predict_ready', 'early_warning_ready', 'prediction_ready']) == 1;
  final predict = intValue(latest, ['predict_level', 'early_warning_level', 'early_level', 'prediction_level']);
  final msg = strValue(latest, ['current_message', 'alert_message', 'message', 'predict_message', 'predict_conclusion'], '').toLowerCase();
  return current >= 3 || (predictReady && predict >= 3) || msg.contains('sos') || msg.contains('khẩn') || msg.contains('khan') || msg.contains('nguy cấp') || msg.contains('nguy cap');
}

String currentAlertResultText(bool ready, int level) {
  if (!ready) return 'Chưa đủ chỉ số';
  return alertResultText(level);
}

String earlyAlertResultText(bool ready, int level) {
  if (!ready) return 'Chưa sẵn sàng';
  return alertResultText(level);
}

String alertResultText(int level) {
  if (level >= 3) return 'SOS / Khẩn cấp';
  if (level == 2) return 'Nguy cơ cao';
  if (level == 1) return 'Cần theo dõi';
  return 'Bình thường';
}

Color alertLevelColor(int level) {
  if (level >= 3) return const Color(0xFFDC2626);
  if (level == 2) return const Color(0xFFEA580C);
  if (level == 1) return const Color(0xFFD97706);
  return const Color(0xFF15803D);
}

Color alertLevelBackground(int level) {
  if (level >= 3) return const Color(0xFFFEE2E2);
  if (level == 2) return const Color(0xFFFFEDD5);
  if (level == 1) return const Color(0xFFFEF3C7);
  return const Color(0xFFDCFCE7);
}

class PageTitle extends StatelessWidget {
  final String title;
  final String subtitle;
  const PageTitle({super.key, required this.title, required this.subtitle});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(fontSize: 30, height: 1.1, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
    const SizedBox(height: 6),
    Text(subtitle, style: const TextStyle(color: Color(0xFF64748B), fontSize: 16, fontWeight: FontWeight.w700, height: 1.35)),
  ]);
}

InputDecoration inputStyle(String label, IconData icon) => InputDecoration(
  labelText: label,
  prefixIcon: Icon(icon),
  filled: true,
  fillColor: const Color(0xFFF8FAFC),
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: Color(0xFF1D4ED8), width: 1.8)),
);

class MessageBox extends StatelessWidget {
  final String text;
  final Color color;
  final Color background;
  const MessageBox({super.key, required this.text, required this.color, required this.background});
  @override
  Widget build(BuildContext context) => Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(16)), child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w800, height: 1.35)));
}

class StatusChip extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color color;
  const StatusChip({super.key, required this.text, required this.icon, required this.color});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(999), border: Border.all(color: color.withOpacity(0.18))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 16, color: color), const SizedBox(width: 6), Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w900))]),
  );
}

class IconBox extends StatelessWidget {
  final IconData icon;
  final Color color;
  const IconBox({super.key, required this.icon, required this.color});
  @override
  Widget build(BuildContext context) => Container(width: 48, height: 48, decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(16)), child: Icon(icon, color: color));
}

class HealthScore extends StatelessWidget {
  final int score;
  final Color color;
  const HealthScore({super.key, required this.score, required this.color});
  @override
  Widget build(BuildContext context) => SizedBox(width: 92, height: 92, child: CustomPaint(painter: RingPainter(score: score, color: color), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text('$score', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: color)), const Text('score', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w800, fontSize: 11))]))));
}

class RingPainter extends CustomPainter {
  final int score;
  final Color color;
  RingPainter({required this.score, required this.color});
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 7;
    canvas.drawCircle(center, radius, Paint()..color = const Color(0xFFE2E8F0)..style = PaintingStyle.stroke..strokeWidth = 9..strokeCap = StrokeCap.round);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), -math.pi / 2, 2 * math.pi * (score.clamp(0, 100) / 100), false, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 9..strokeCap = StrokeCap.round);
  }
  @override
  bool shouldRepaint(covariant RingPainter oldDelegate) => oldDelegate.score != score || oldDelegate.color != color;
}

class VitalCard extends StatelessWidget {
  final String title, value, unit, note;
  final IconData icon;
  final Color color;
  const VitalCard({super.key, required this.title, required this.value, required this.unit, required this.icon, required this.color, required this.note});
  @override
  Widget build(BuildContext context) => MedicalCard(
    padding: const EdgeInsets.all(15),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      IconBox(icon: icon, color: color),
      const Spacer(),
      Text(title, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      FittedBox(child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(value, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))), const SizedBox(width: 5), Padding(padding: const EdgeInsets.only(bottom: 5), child: Text(unit, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w900)))])),
      const SizedBox(height: 4),
      Text(note, style: const TextStyle(color: Color(0xFF94A3B8), fontWeight: FontWeight.w800, fontSize: 12)),
    ]),
  );
}


class EmergencyAlarmIcon extends StatefulWidget {
  final bool active;
  final VoidCallback onPressed;
  const EmergencyAlarmIcon({super.key, required this.active, required this.onPressed});

  @override
  State<EmergencyAlarmIcon> createState() => _EmergencyAlarmIconState();
}

class _EmergencyAlarmIconState extends State<EmergencyAlarmIcon> {
  Timer? timer;
  bool show = true;

  @override
  void initState() {
    super.initState();
    _startBlinkIfNeeded();
  }

  @override
  void didUpdateWidget(covariant EmergencyAlarmIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      timer?.cancel();
      show = true;
      _startBlinkIfNeeded();
    }
  }

  void _startBlinkIfNeeded() {
    if (!widget.active) return;
    timer = Timer.periodic(const Duration(milliseconds: 480), (_) {
      if (!mounted) return;
      setState(() => show = !show);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();

    return GestureDetector(
      onTap: widget.onPressed,
      child: AnimatedScale(
        scale: show ? 1.0 : 0.88,
        duration: const Duration(milliseconds: 180),
        child: AnimatedOpacity(
          opacity: show ? 1.0 : 0.35,
          duration: const Duration(milliseconds: 180),
          child: Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFDC2626),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFDC2626).withOpacity(0.55),
                  blurRadius: 22,
                  spreadRadius: 4,
                ),
              ],
              border: Border.all(color: const Color(0xFFFCA5A5), width: 1.4),
            ),
            child: const Text(
              '🚨',
              style: TextStyle(fontSize: 23, height: 1),
            ),
          ),
        ),
      ),
    );
  }
}

class AlertResultCard extends StatelessWidget {
  final String title;
  final String result;
  final int level;
  final bool ready;
  final IconData icon;
  const AlertResultCard({super.key, required this.title, required this.result, required this.level, required this.ready, required this.icon});

  @override
  Widget build(BuildContext context) {
    final color = ready ? alertLevelColor(level) : const Color(0xFF64748B);
    final bg = ready ? alertLevelBackground(level) : const Color(0xFFF8FAFC);
    return MedicalCard(
      padding: const EdgeInsets.all(18),
      child: Row(children: [
        IconBox(icon: icon, color: color),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Color(0xFF64748B), fontSize: 13, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withOpacity(0.28))),
            child: Text('Kết quả: $result', style: TextStyle(fontSize: 20, color: color, fontWeight: FontWeight.w900)),
          ),
        ])),
      ]),
    );
  }
}

class EarlyWarningConclusionCard extends StatelessWidget {
  final Map<String, dynamic>? latest;
  final bool deviceActive;
  const EarlyWarningConclusionCard({super.key, required this.latest, required this.deviceActive});

  @override
  Widget build(BuildContext context) {
    final rawPredictLevel = intValue(latest, ['predict_level', 'early_warning_level', 'early_level', 'prediction_level']);
    final predictReady = intValue(latest, ['predict_ready', 'early_warning_ready', 'prediction_ready']) == 1;
    final stableLeftSec = intValue(latest, ['stable_left_sec', 'predict_stable_left_sec']);
    final phase = strValue(latest, ['predict_phase', 'early_warning_phase'], '');
    final phaseUpper = phase.toUpperCase();
    final initialStabilized = intValue(latest, ['predict_initial_stabilized', 'early_initial_stabilized']) == 1 ||
        phaseUpper.contains('DA_ON_DINH') ||
        phaseUpper.contains('SAN_SANG') ||
        phaseUpper.contains('KHONG_DU_BAO');

    final rawConclusion = strValue(latest, ['predict_conclusion', 'early_warning_conclusion'], '');
    final rawMessage = strValue(latest, ['predict_message', 'early_warning_message'], '');
    final predictCount = intValue(latest, ['predict_count']);
    final nextUpdateLeftSec = intValue(latest, ['predict_next_update_left_sec']);
    final updateIntervalSec = intValue(latest, ['predict_update_interval_seconds']);
    final validSamples90 = intValue(latest, ['predict_valid_samples_90s']);
    final totalSamples90 = intValue(latest, ['predict_total_samples_90s']);
    final missingRR90 = intValue(latest, ['predict_missing_rr_90s']);
    final missingSpO290 = intValue(latest, ['predict_missing_spo2_90s']);
    final missingHR90 = intValue(latest, ['predict_missing_hr_90s']);
    final missingTemp90 = intValue(latest, ['predict_missing_temp_90s']);
    final missingLimit90Raw = intValue(latest, ['predict_missing_limit_90s']);
    final missingLimit90 = missingLimit90Raw > 0 ? missingLimit90Raw : 15;
    final hasMissingCounter = totalSamples90 > 0 || validSamples90 > 0 ||
        missingRR90 > 0 || missingSpO290 > 0 || missingHR90 > 0 || missingTemp90 > 0;
    final missingTooMuch = phaseUpper.contains('MAT_DU_LIEU_QUA') ||
        missingRR90 > missingLimit90 ||
        missingSpO290 > missingLimit90 ||
        missingHR90 > missingLimit90 ||
        missingTemp90 > missingLimit90;

    late final String badge;
    late final String title;
    late final String subtitle;
    late final String statusText;
    late final Color color;
    late final Color bg;
    late final IconData icon;

    if (!deviceActive) {
      badge = 'Tạm dừng';
      title = 'Chưa có dữ liệu mới';
      subtitle = 'Đeo cảm biến để bắt đầu dự báo.';
      statusText = 'Chờ cảm biến';
      color = const Color(0xFF64748B);
      bg = const Color(0xFFF8FAFC);
      icon = Icons.sensors_off_rounded;
    } else if (missingTooMuch && !predictReady) {
      badge = 'Không dự báo';
      title = 'Dữ liệu chưa ổn định';
      subtitle = 'Mất dữ liệu vượt giới hạn $missingLimit90 lần.';
      statusText = 'Không dự báo';
      color = const Color(0xFFEA580C);
      bg = const Color(0xFFFFF7ED);
      icon = Icons.signal_wifi_bad_rounded;
    } else if (predictReady) {
      badge = 'Mức $rawPredictLevel';
      title = compactUiText(rawConclusion, fallback: earlyWarningConclusion(rawPredictLevel), max: 56);
      subtitle = 'Dự đoán mức cảnh báo trong 3 phút tới.';
      statusText = friendlyPredictLevel(rawPredictLevel);
      color = earlyWarningColor(rawPredictLevel);
      bg = earlyWarningBackground(rawPredictLevel);
      icon = rawPredictLevel >= 3 ? Icons.sos_rounded : Icons.speed_rounded;
    } else if (!initialStabilized && phaseUpper.contains('ON_DINH')) {
      badge = stableLeftSec > 0 ? 'Còn ${stableLeftSec}s' : 'Ổn định';
      title = 'Đang ổn định cảm biến';
      subtitle = 'Cần 3 phút đầu sau khi đeo.';
      statusText = 'Đang ổn định';
      color = const Color(0xFF1D4ED8);
      bg = const Color(0xFFEFF6FF);
      icon = Icons.hourglass_top_rounded;
    } else if (!initialStabilized) {
      badge = 'Chờ dữ liệu';
      title = 'Chưa bắt đầu dự báo';
      subtitle = 'Cần đủ RR, SpO₂, nhịp tim và nhiệt độ.';
      statusText = 'Chờ đủ 4 chỉ số';
      color = const Color(0xFF64748B);
      bg = const Color(0xFFF8FAFC);
      icon = Icons.sensors_rounded;
    } else {
      badge = 'Đang chờ';
      title = 'Đang chờ chu kỳ mới';
      subtitle = 'Dự báo sẽ cập nhật khi đủ dữ liệu hợp lệ.';
      statusText = 'Chờ cập nhật';
      color = const Color(0xFF0F766E);
      bg = const Color(0xFFF0FDFA);
      icon = Icons.monitor_heart_rounded;
    }

    final interval = updateIntervalSec > 0 ? updateIntervalSec : 60;
    final detail = compactUiText(rawMessage, fallback: '', max: 72);

    Widget infoRow(IconData rowIcon, String text, {Color? accent}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: (accent ?? const Color(0xFF64748B)).withOpacity(0.10), shape: BoxShape.circle),
              child: Icon(rowIcon, size: 18, color: accent ?? const Color(0xFF64748B)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text, style: TextStyle(color: accent ?? const Color(0xFF475569), fontWeight: FontWeight.w800, height: 1.25)),
            ),
          ]),
        );

    return MedicalCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          IconBox(icon: icon, color: color),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Cảnh báo sớm trước 3 phút', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
            const SizedBox(height: 5),
            Text(title, style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w800, height: 1.25)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(999)),
            child: Text(badge, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 12)),
          ),
        ]),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18), border: Border.all(color: color.withOpacity(0.14))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            infoRow(Icons.flag_rounded, 'Trạng thái: $statusText', accent: color),
            if (subtitle.isNotEmpty) infoRow(Icons.info_outline_rounded, subtitle),
            if (detail.isNotEmpty && !predictReady) infoRow(Icons.notes_rounded, detail, accent: color),
            if (hasMissingCounter)
              infoRow(Icons.show_chart_rounded, 'Mất dữ liệu: RR $missingRR90 | SpO₂ $missingSpO290 | HR $missingHR90 | T $missingTemp90'),
            if (validSamples90 > 0 || totalSamples90 > 0)
              infoRow(Icons.verified_rounded, 'Mẫu hợp lệ: $validSamples90${totalSamples90 > 0 ? '/$totalSamples90' : ''}'),
            infoRow(Icons.schedule_rounded, 'Cập nhật mỗi ${interval}s${nextUpdateLeftSec > 0 ? ' • Còn ${nextUpdateLeftSec}s' : ''}${predictCount > 0 ? ' • Lần $predictCount' : ''}'),
          ]),
        ),
      ]),
    );
  }
}


class DeviceNotWornNoticeCard extends StatelessWidget {
  final String reason;
  final bool hasAnyVital;
  const DeviceNotWornNoticeCard({super.key, required this.reason, required this.hasAnyVital});

  @override
  Widget build(BuildContext context) => MedicalCard(
        padding: const EdgeInsets.all(18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          IconBox(icon: hasAnyVital ? Icons.sensors_rounded : Icons.sensors_off_rounded, color: const Color(0xFFEA580C)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                hasAnyVital ? 'Chờ đủ 4 chỉ số' : 'Chưa có dữ liệu mới',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
              ),
              const SizedBox(height: 5),
              Text(reason, style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w800, height: 1.25)),
            ]),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(color: const Color(0xFFFFEDD5), borderRadius: BorderRadius.circular(999)),
            child: Text(hasAnyVital ? 'Chưa đủ dữ liệu' : 'Tạm dừng', style: const TextStyle(color: Color(0xFFEA580C), fontSize: 12, fontWeight: FontWeight.w900)),
          ),
        ]),
      );
}


class MeasurementPausedCard extends StatelessWidget {
  const MeasurementPausedCard({super.key});

  @override
  Widget build(BuildContext context) => MedicalCard(
        padding: const EdgeInsets.all(18),
        child: Row(children: const [
          IconBox(icon: Icons.pause_circle_filled_rounded, color: Color(0xFF64748B)),
          SizedBox(width: 14),
          Expanded(
            child: Text(
              'Phân tích tạm dừng. Cần đủ 4 chỉ số để đánh giá và dự báo.',
              style: TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w800, height: 1.3),
            ),
          ),
        ]),
      );
}


class LatestAlertsCard extends StatelessWidget {
  final List<Map<String, dynamic>> alerts;
  const LatestAlertsCard({super.key, required this.alerts});
  @override
  Widget build(BuildContext context) {
    final latest = alerts.isNotEmpty ? alerts.first : null;
    return MedicalCard(
      padding: const EdgeInsets.all(18),
      child: Row(children: [
        IconBox(icon: latest == null ? Icons.verified_rounded : Icons.warning_rounded, color: latest == null ? const Color(0xFF15803D) : const Color(0xFFDC2626)),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(latest == null ? 'Chưa có cảnh báo mới' : 'Cảnh báo gần nhất', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(latest == null ? 'Hệ thống chưa ghi nhận cảnh báo nguy hiểm.' : latest['message']?.toString() ?? 'Cảnh báo', style: const TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w700)),
        ])),
      ]),
    );
  }
}

class Sim7680Card extends StatelessWidget {
  const Sim7680Card({super.key});
  @override
  Widget build(BuildContext context) => MedicalCard(
    padding: const EdgeInsets.all(18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
      Row(children: [IconBox(icon: Icons.settings_input_antenna_rounded, color: Color(0xFF1D4ED8)), SizedBox(width: 14), Expanded(child: Text('SIM7680C 4G SMS/CALL', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900))), StatusChip(text: 'Chờ tích hợp', icon: Icons.info_rounded, color: Color(0xFF64748B))]),
      SizedBox(height: 12),
      InfoRow('Trạng thái module', 'Chờ tích hợp phần cứng'),
      InfoRow('SMS/CALL thật', 'Sẽ bật sau khi UART SIM ổn định'),
      InfoRow('Nguồn khuyến nghị', '5V - 2A riêng'),
    ]),
  );
}

class BigSOSButton extends StatelessWidget {
  final VoidCallback onPressed;
  const BigSOSButton({super.key, required this.onPressed});
  @override
  Widget build(BuildContext context) => MedicalCard(
    padding: const EdgeInsets.all(18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('SOS khẩn cấp', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
      const SizedBox(height: 8),
      const Text('Bấm để lưu cảnh báo SOS thật vào Supabase/Backend cho bệnh nhân đang theo dõi.', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, height: 1.35)),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, height: 58, child: FilledButton.icon(onPressed: onPressed, icon: const Icon(Icons.sos_rounded), label: const Text('GỬI SOS', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)), style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))))),
    ]),
  );
}

class InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const InfoRow(this.label, this.value, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(children: [Expanded(child: Text(label, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w800))), const SizedBox(width: 8), Flexible(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w900)))]),
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  const EmptyState({super.key, required this.icon, required this.title, required this.message});
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, size: 66, color: const Color(0xFF94A3B8)), const SizedBox(height: 14), Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)), const SizedBox(height: 8), Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, height: 1.4))])));
}

/* ============================================================
   HELPERS
============================================================ */
Map<String, dynamic> safeMap(String body) {
  try {
    final data = jsonDecode(body);
    if (data is Map) return Map<String, dynamic>.from(data);
  } catch (_) {}
  return {};
}

List<Map<String, dynamic>> safeList(String body) {
  try {
    final data = jsonDecode(body);
    if (data is List) return data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  } catch (_) {}
  return [];
}

dynamic fieldValue(Map<String, dynamic>? row, List<String> keys) {
  if (row == null) return null;

  // Ưu tiên raw_payload vì backend cũ có thể lấy lại số đo cũ
  // để điền vào rr/hr/spo2. Nếu người dùng bỏ tay khỏi MAX30102
  // thì raw_payload mới từ ESP32 sẽ có hr/spo2 = 0, app phải hiển thị ---
  // thay vì giữ số cũ từ các bản ghi trước.
  final rawPayload = row['raw_payload'];
  if (rawPayload is Map) {
    final raw = Map<String, dynamic>.from(rawPayload);
    for (final k in keys) {
      if (raw.containsKey(k) && raw[k] != null) return raw[k];
    }
  }

  for (final k in keys) {
    if (row.containsKey(k) && row[k] != null) return row[k];
  }
  return null;
}

double numValue(Map<String, dynamic>? row, List<String> keys) {
  final v = fieldValue(row, keys);
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0;
}

int intValue(Map<String, dynamic>? row, List<String> keys) {
  final v = fieldValue(row, keys);
  if (v == null) return 0;
  if (v is int) return v;
  if (v is double) return v.toInt();
  return int.tryParse(v.toString()) ?? 0;
}

String strValue(Map<String, dynamic>? row, List<String> keys, String fallback) {
  final v = fieldValue(row, keys);
  if (v == null) return fallback;
  final s = v.toString();
  return s.isEmpty ? fallback : s;
}


bool boolLike(dynamic value) {
  if (value == null) return false;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final s = value.toString().trim().toLowerCase();
  return s == '1' || s == 'true' || s == 'yes' || s == 'ok' || s == 'ready' || s == 'da_co_tay' || s == 'đã có tay';
}

bool hasFieldAny(Map<String, dynamic>? row, List<String> keys) {
  if (row == null) return false;
  final rawPayload = row['raw_payload'];
  if (rawPayload is Map) {
    final raw = Map<String, dynamic>.from(rawPayload);
    for (final k in keys) {
      if (raw.containsKey(k) && raw[k] != null) return true;
    }
  }
  for (final k in keys) {
    if (row.containsKey(k) && row[k] != null) return true;
  }
  return false;
}

bool flagOrDefault(Map<String, dynamic>? row, List<String> keys, bool defaultValue) {
  if (!hasFieldAny(row, keys)) return defaultValue;
  return boolLike(fieldValue(row, keys));
}

bool hasPredictStatus(Map<String, dynamic>? row) {
  if (row == null) return false;
  return hasFieldAny(row, [
    'predict_phase',
    'predict_message',
    'predict_conclusion',
    'predict_ready',
    'predict_count',
    'predict_missing_rr_90s',
    'predict_missing_spo2_90s',
    'predict_missing_hr_90s',
    'predict_missing_temp_90s',
  ]);
}

bool hasReadyField(Map<String, dynamic>? row) {
  if (row == null) return false;
  const keys = ['ready', 'data_ready', 'all_valid', 'is_valid', 'sensor_ready', 'device_active', 'worn'];
  return keys.any(row.containsKey);
}

bool isRecentMeasurement(Map<String, dynamic>? row, {int maxAgeSeconds = 120}) {
  if (row == null) return false;
  final rawTime = fieldValue(row, ['timestamp', 'created_at', 'createdAt', 'updated_at', 'measured_at', 'time']);
  if (rawTime == null) return true;
  final dt = DateTime.tryParse(rawTime.toString());
  if (dt == null) return true;
  final diff = DateTime.now().difference(dt.toLocal()).inSeconds;
  if (diff < -120) return true;
  return diff <= maxAgeSeconds;
}
bool isValidRR(double v) => v >= 3 && v <= 60;
bool isValidSpO2(double v) => v >= 50 && v <= 100;
bool isValidHR(double v) => v >= 30 && v <= 240;
bool isValidTemp(double v) => v >= 30 && v <= 45;

List<String> missingVitals(Map<String, dynamic>? row) {
  if (row == null || row.isEmpty || !isRecentMeasurement(row)) {
    return ['RR', 'SpO₂/HR', 'nhiệt độ'];
  }
  final rrRaw = numValue(row, ['rr']);
  final spo2Raw = numValue(row, ['spo2']);
  final hrRaw = numValue(row, ['hr']);
  final tempRaw = numValue(row, ['temperature', 'temp']);
  final maxReady = flagOrDefault(
    row,
    ['max_ready', 'finger_detected', 'spo2_hr_ready', 'max30102_ready'],
    intValue(row, ['ready']) == 1 && isValidSpO2(spo2Raw) && isValidHR(hrRaw),
  );
  final rrOk = flagOrDefault(row, ['ui_show_rr', 'rr_valid'], isValidRR(rrRaw)) && isValidRR(rrRaw);
  final spo2Ok = maxReady && flagOrDefault(row, ['ui_show_spo2', 'spo2_valid'], isValidSpO2(spo2Raw)) && isValidSpO2(spo2Raw);
  final hrOk = maxReady && flagOrDefault(row, ['ui_show_hr', 'hr_valid'], isValidHR(hrRaw)) && isValidHR(hrRaw);
  final tempOk = flagOrDefault(row, ['ui_show_temp', 'temp_valid', 'body_temp_ready'], isValidTemp(tempRaw) && (rrOk || maxReady)) && isValidTemp(tempRaw);

  final missing = <String>[];
  if (!rrOk) missing.add('RR');
  if (!spo2Ok || !hrOk) missing.add('SpO₂/HR');
  if (!tempOk) missing.add('nhiệt độ');
  return missing;
}



bool isUsefulMeasurementRow(Map<String, dynamic> row) {
  if (row.isEmpty) return false;

  final rr = numValue(row, ['rr']);
  final spo2 = numValue(row, ['spo2']);
  final hr = numValue(row, ['hr']);
  final temp = numValue(row, ['temperature', 'temp']);

  final hasRR = isValidRR(rr);
  final hasSpO2 = isValidSpO2(spo2);
  final hasHR = isValidHR(hr);
  final hasTemp = isValidTemp(temp);
  final alertLevel = intValue(row, ['alert_level', 'alert']);
  final predictLevel = intValue(row, ['predict_level', 'early_warning_level', 'early_level']);
  final hasMessage = strValue(row, ['alert_message', 'message', 'predict_message', 'predict_conclusion'], '').trim().isNotEmpty;

  // Lịch sử đo cần lưu/hiển thị các dòng có ít nhất một chỉ số hợp lệ hoặc có hoạt động cảnh báo.
  // Không bắt buộc đủ 4 chỉ số, vì khi bệnh nhân đang đeo có thể RR hoặc MAX chập chờn ngắn hạn.
  return hasRR || hasSpO2 || hasHR || hasTemp || alertLevel > 0 || predictLevel > 0 || hasMessage;
}

bool isCompleteMeasurementRow(Map<String, dynamic> row) {
  final rr = numValue(row, ['rr']);
  final spo2 = numValue(row, ['spo2']);
  final hr = numValue(row, ['hr']);
  final temp = numValue(row, ['temperature', 'temp']);

  final hasReady = hasReadyField(row);
  final ready = boolLike(fieldValue(row, ['ready', 'data_ready', 'all_valid', 'is_valid', 'sensor_ready', 'device_active', 'worn']));
  if (hasReady && !ready) return false;

  final text = [
    strValue(row, ['status', 'device_status', 'sensor_status'], ''),
    strValue(row, ['max_status'], ''),
    strValue(row, ['alert_message', 'message'], ''),
    strValue(row, ['predict_phase', 'early_warning_phase'], ''),
  ].join(' ').toLowerCase();

  final notReadyText = text.contains('cho dat tay') ||
      text.contains('chờ đặt tay') ||
      text.contains('chua du') ||
      text.contains('chưa đủ') ||
      text.contains('khong hien thi') ||
      text.contains('không hiển thị') ||
      text.contains('thieu') ||
      text.contains('thiếu') ||
      text.contains('cho_du_4_chi_so');

  if (notReadyText) return false;
  if (rr <= 0 || spo2 <= 0 || hr <= 0 || temp <= 0) return false;
  if (spo2 < 50 || spo2 > 100) return false;
  if (hr < 30 || hr > 240) return false;
  if (rr < 3 || rr > 60) return false;
  if (temp < 30 || temp > 45) return false;
  return true;
}

bool isDeviceActiveMeasurement(Map<String, dynamic>? row) {
  if (row == null || row.isEmpty) return false;
  if (!isCompleteMeasurementRow(row)) return false;
  if (!isRecentMeasurement(row)) return false;
  return true;
}

String dataPauseReason(Map<String, dynamic>? row) {
  if (row == null || row.isEmpty) {
    return 'Chưa có dữ liệu mới từ thiết bị.';
  }
  if (!isRecentMeasurement(row)) {
    return 'Dữ liệu đã cũ, cần đo lại.';
  }
  final missing = missingVitals(row);
  if (missing.isNotEmpty) {
    return 'Thiếu ${missing.join(', ')} nên chưa thể kết luận.';
  }
  return 'Đã đủ 4 chỉ số, hệ thống đang đánh giá.';
}

String compactUiText(String value, {required String fallback, int max = 72}) {
  var text = value.trim();
  if (text.isEmpty) text = fallback.trim();
  text = text.replaceAll(RegExp(r'\s+'), ' ');
  if (text.contains('|')) text = text.split('|').first.trim();
  if (text.length <= max) return text;
  return '${text.substring(0, max).trim()}...';
}

String friendlyPredictLevel(int level) {
  switch (level) {
    case 0:
      return 'Ổn định';
    case 1:
      return 'Nguy cơ nhẹ';
    case 2:
      return 'Nguy cơ cao';
    default:
      return 'SOS';
  }
}


String displayNum(double v) {
  if (v <= 0) return '---';
  if (v % 1 == 0) return v.toInt().toString();
  return v.toStringAsFixed(1);
}

List<double> extract(List<Map<String, dynamic>> rows, List<String> keys) => rows.map((e) => numValue(e, keys)).where((v) => v > 0).toList();

double average(List<double> values) => values.isEmpty ? 0 : values.reduce((a, b) => a + b) / values.length;

String formatTime(String value) {
  final dt = DateTime.tryParse(value);
  if (dt == null) return '---';
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)} ${two(local.day)}/${two(local.month)}/${local.year}';
}

String dateOnly(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}

String formatDateOnly(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.day)}/${two(dt.month)}/${dt.year}';
}

String measurementSummary(List<Map<String, dynamic>> rows, DateTime? date) {
  if (rows.isEmpty) {
    return date == null
        ? 'Chưa có dữ liệu đo mới nhất cho bệnh nhân này.'
        : 'Ngày ${formatDateOnly(date)} chưa có dữ liệu đo cho bệnh nhân này.';
  }
  final rr = extract(rows, ['rr']);
  final spo2 = extract(rows, ['spo2']);
  final hr = extract(rows, ['hr']);
  final temp = extract(rows, ['temperature', 'temp']);
  final danger = rows.where((r) => intValue(r, ['alert_level', 'alert']) > 0).length;
  final prefix = date == null ? 'Dữ liệu mới nhất' : 'Ngày ${formatDateOnly(date)}';
  return '$prefix có ${rows.length} lần đo. Trung bình: RR ${average(rr).toStringAsFixed(1)} lần/phút, SpO₂ ${average(spo2).toStringAsFixed(1)}%, HR ${average(hr).toStringAsFixed(1)} bpm, nhiệt độ ${average(temp).toStringAsFixed(1)}°C. ${danger > 0 ? 'Có $danger lần cảnh báo, cần kiểm tra kỹ.' : 'Chưa ghi nhận cảnh báo trong danh sách này.'}';
}

int healthScore(Map<String, dynamic>? row) {
  if (row == null) return 0;
  int score = 100;
  final alert = intValue(row, ['alert_level', 'alert']);
  final rr = numValue(row, ['rr']);
  final spo2 = numValue(row, ['spo2']);
  final hr = numValue(row, ['hr']);
  final temp = numValue(row, ['temperature', 'temp']);
  score -= alert * 20;
  if (spo2 > 0 && spo2 < 92) score -= 18;
  if (spo2 > 0 && spo2 < 88) score -= 25;
  if (rr > 0 && (rr < 12 || rr > 24)) score -= 10;
  if (rr > 30) score -= 18;
  if (hr > 0 && (hr < 50 || hr > 120)) score -= 12;
  if (temp > 0 && (temp < 35 || temp > 38.5)) score -= 10;
  return score.clamp(0, 100);
}

Color scoreColor(int score) {
  if (score >= 80) return const Color(0xFF15803D);
  if (score >= 60) return const Color(0xFFD97706);
  if (score >= 40) return const Color(0xFFEA580C);
  return const Color(0xFFDC2626);
}

String riskText(int score, int alertLevel) {
  if (alertLevel >= 3) return 'SOS / Khẩn cấp';
  if (score >= 80) return 'Ổn định';
  if (score >= 60) return 'Cần theo dõi';
  if (score >= 40) return 'Nguy cơ cao';
  return 'Rất nguy hiểm';
}

String rrNote(double v) {
  if (v <= 0) return 'Chưa có dữ liệu';
  if (v >= 12 && v <= 20) return 'Ổn định';
  if (v > 20) return 'Thở nhanh';
  return 'Thở chậm';
}

String spo2Note(double v) {
  if (v <= 0) return 'Chờ MAX30102';
  if (v >= 95) return 'Tốt';
  if (v >= 92) return 'Theo dõi';
  return 'Thấp';
}

String hrNote(double v) {
  if (v <= 0) return 'Chưa có dữ liệu';
  if (v >= 60 && v <= 100) return 'Ổn định';
  if (v > 100) return 'Hơi cao';
  return 'Hơi thấp';
}

String tempNote(double v) {
  if (v <= 0) return 'Chưa có dữ liệu';
  if (v >= 36 && v <= 37.5) return 'Ổn định';
  if (v > 37.5) return 'Theo dõi';
  return 'Thấp';
}


String friendlyPredictPhase(String phase, {required bool predictReady, required bool missingTooMuch}) {
  final p = phase.toUpperCase();
  if (missingTooMuch || p.contains('MAT_DU_LIEU_QUA')) return 'Không dự báo vì mất dữ liệu quá giới hạn';
  if (predictReady || p.contains('SAN_SANG')) return 'Sẵn sàng, cập nhật dự báo mỗi 60 giây';
  if (p.contains('ON_DINH')) return 'Đang ổn định 3 phút đầu';
  if (p.contains('CHO_DU_4') || p.contains('CHUA_DU')) return 'Chờ đủ 4 chỉ số';
  if (p.isEmpty) return 'Chờ dữ liệu từ thiết bị';
  return phase.replaceAll('_', ' ');
}

String earlyWarningConclusion(int level) {
  if (level >= 3) {
    return 'Mức 3: Dự đoán nguy cơ rất cao / SOS trong 3 phút tới. Cần xử lý kịp thời, báo người chăm sóc hoặc liên hệ y tế.';
  }
  if (level == 2) {
    return 'Mức 2: Dự đoán nguy cơ cao trong 3 phút tới. Cần báo người chăm sóc, nghỉ ngơi và theo dõi sát.';
  }
  if (level == 1) {
    return 'Mức 1: Dự đoán có nguy cơ nhẹ trong 3 phút tới. Cần theo dõi thêm và kiểm tra lại cảm biến.';
  }
  return 'Mức 0: Dự đoán 3 phút tới ổn định, chưa phát hiện nguy cơ bất thường.';
}

Color earlyWarningColor(int level) {
  if (level >= 3) return const Color(0xFFDC2626);
  if (level == 2) return const Color(0xFFEA580C);
  if (level == 1) return const Color(0xFFD97706);
  return const Color(0xFF15803D);
}

Color earlyWarningBackground(int level) {
  if (level >= 3) return const Color(0xFFFEE2E2);
  if (level == 2) return const Color(0xFFFFEDD5);
  if (level == 1) return const Color(0xFFFEF3C7);
  return const Color(0xFFDCFCE7);
}

String breathingWaveExplain(List<double> values) {
  final last = values.last;
  if (last > 30) return 'Nhịp thở rất nhanh, cần nghỉ ngơi và báo người chăm sóc.';
  if (last > 20) return 'Nhịp thở tăng nhẹ, cần nghỉ ngơi và theo dõi thêm.';
  if (last >= 12 && last <= 20) return 'Nhịp thở ổn định.';
  if (last > 0) return 'Nhịp thở thấp, cần kiểm tra lại cảm biến và theo dõi.';
  return 'Chưa đủ dữ liệu nhịp thở.';
}

String analyzeRR(List<double> values) {
  if (values.isEmpty) return 'Chưa đủ dữ liệu nhịp thở để phân tích.';
  final avg = average(values);
  final maxV = values.reduce(math.max);
  if (maxV > 30) return 'Có thời điểm nhịp thở vượt 30 lần/phút. Đây là dấu hiệu cần chú ý ở bệnh nhân COPD.';
  if (avg > 20) return 'Nhịp thở trung bình hơi nhanh. Người bệnh nên nghỉ ngơi và theo dõi SpO₂.';
  if (avg >= 12) return 'Nhịp thở trung bình nằm trong vùng thường gặp. Tiếp tục theo dõi định kỳ.';
  return 'Nhịp thở trung bình thấp. Cần kiểm tra lại cảm biến và tình trạng người bệnh.';
}

String analyzeSpo2(List<double> values) {
  if (values.isEmpty) return 'Chưa có dữ liệu SpO₂. Cần đặt tay đúng lên MAX30102.';
  final minV = values.reduce(math.min);
  final avg = average(values);
  if (minV < 88) return 'SpO₂ từng xuống dưới 88%. Đây là mức nguy hiểm, cần cảnh báo người chăm sóc/bác sĩ.';
  if (minV < 92) return 'SpO₂ từng thấp hơn 92%. Cần theo dõi sát vì bệnh nhân COPD dễ thiếu oxy.';
  if (avg >= 95) return 'SpO₂ trung bình tốt. Tiếp tục đo định kỳ.';
  return 'SpO₂ ở mức cần theo dõi, nên kiểm tra lại khi người bệnh nghỉ ngơi.';
}

String analyzeHR(List<double> values) {
  if (values.isEmpty) return 'Chưa có dữ liệu nhịp tim.';
  final avg = average(values);
  if (avg > 110) return 'Nhịp tim trung bình cao. Có thể do khó thở, vận động hoặc lo lắng; cần theo dõi thêm.';
  if (avg >= 60 && avg <= 100) return 'Nhịp tim trung bình đang ổn định.';
  return 'Nhịp tim trung bình thấp/cao ngoài vùng thường gặp. Cần kiểm tra lại cảm biến và tình trạng người bệnh.';
}

String analyzeTemp(List<double> values) {
  if (values.isEmpty) return 'Chưa có dữ liệu nhiệt độ.';
  final avg = average(values);
  if (avg > 37.8) return 'Nhiệt độ trung bình hơi cao. Cần chú ý nguy cơ sốt/nhiễm trùng hô hấp.';
  if (avg >= 36 && avg <= 37.5) return 'Nhiệt độ trung bình ổn định.';
  return 'Nhiệt độ ngoài vùng thường gặp. Cần kiểm tra vị trí đặt cảm biến NTC.';
}

String roleName(String r) {
  if (r == 'patient') return 'Bệnh nhân';
  if (r == 'family') return 'Người nhà';
  if (r == 'hospital') return 'Bệnh viện';
  if (r == 'admin') return 'Quản trị dữ liệu';
  return r;
}

String statusText(String s) {
  if (s == 'pending') return 'Chờ xác nhận';
  if (s == 'confirmed') return 'Đã xác nhận';
  if (s == 'done') return 'Đã khám';
  if (s == 'cancelled') return 'Đã hủy';
  return s;
}


Color statusColor(String s) {
  if (s == 'confirmed') return const Color(0xFF1D4ED8);
  if (s == 'done') return const Color(0xFF15803D);
  if (s == 'cancelled') return const Color(0xFFDC2626);
  return const Color(0xFFD97706);
}
