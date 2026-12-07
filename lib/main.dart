import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ram_finserve_crm/main.dart';

void main() {
  testWidgets('RamFinserveApp builds cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const RamFinserveApp());
    expect(find.byType(RamFinserveApp), findsOneWidget);
  });
}

class RamFinserveApp extends StatelessWidget {
  const RamFinserveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ram Finserve CRM',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF0D47A1),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
        ),
      ),
      home: const LoginGate(),
    );
  }
}

class LoginGate extends StatefulWidget {
  const LoginGate({super.key});

  @override
  State<LoginGate> createState() => _LoginGateState();
}

class _LoginGateState extends State<LoginGate> {
  final _pwdCtrl = TextEditingController();
  bool _unlocked = false;
  String? _err;

  @override
  void dispose() {
    _pwdCtrl.dispose();
    super.dispose();
  }

  void _check() {
    if (_pwdCtrl.text.trim() == 'ram2026') {
      setState(() {
        _unlocked = true;
        _err = null;
      });
    } else {
      setState(() => _err = 'Incorrect password');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_unlocked) return const MainHomeScreen();
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.shield_outlined, size: 64, color: Color(0xFF0D47A1)),
                const SizedBox(height: 12),
                const Text('Ram Finserve CRM', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 20),
                TextField(
                  controller: _pwdCtrl,
                  obscureText: true,
                  decoration: InputDecoration(labelText: 'Access Password', errorText: _err),
                  onSubmitted: (_) => _check(),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(onPressed: _check, child: const Text('Login')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String safeDocKey(String raw) => raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
String normPolKey(String raw) => raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();

Map<String, dynamic> asMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
  return <String, dynamic>{};
}

DateTime? parseAnyDate(dynamic val) {
  if (val == null) return null;
  if (val is Timestamp) return val.toDate();
  final s = val.toString().trim();
  if (s.isEmpty || s == '0000-00-00') return null;
  for (final fmt in ['dd-MM-yyyy', 'yyyy-MM-dd', 'dd-MMM-yyyy', 'dd/MM/yyyy']) {
    try {
      return DateFormat(fmt).parseStrict(s);
    } catch (_) {}
  }
  return null;
}

String fmtDmy(DateTime? d) => d == null ? '' : DateFormat('dd-MM-yyyy').format(d);

bool isDueInMonth(Map<String, dynamic> r, int mon) {
  final t = (r['insurance_type'] ?? '').toString().toLowerCase();
  if (t == 'motor') {
    final rd = parseAnyDate(r['renewal_date']) ?? parseAnyDate(r['fup_date']);
    return rd != null && rd.month == mon;
  }
  if (t == 'health') {
    final insts = r['installment_schedule'];
    if (insts is List) {
      for (final x in insts) {
        final xm = asMap(x);
        if (xm.isNotEmpty && (xm['status'] ?? '').toString().toLowerCase() != 'paid') {
          final dd = parseAnyDate(xm['due_date']);
          if (dd != null && dd.month == mon) return true;
        }
      }
    }
  }
  final mode = (r['payment_mode'] ?? '').toString().toLowerCase();
  if (mode == 'monthly' || mode == 'mly') return true;
  if (mode == 'single' || mode.isEmpty) return false;
  final dt = parseAnyDate(r['start_date']) ?? parseAnyDate(r['renewal_date']);
  if (dt == null) return false;
  final diff = (mon - dt.month) % 12;
  return ((mode == 'yearly' || mode == 'yly') && diff == 0) ||
      (mode.contains('half') && diff % 6 == 0) ||
      (mode.contains('quart') && diff % 3 == 0);
}

Future<void> openZlibB64File(BuildContext context, String filename, String zlibB64) async {
  try {
    final compressed = base64Decode(zlibB64);
    final rawBytes = zlib.decode(compressed);
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$filename');
    await file.writeAsBytes(rawBytes, flush: true);
    await OpenFilex.open(file.path);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open file: $e')));
    }
  }
}

Future<void> launchWhatsApp(String mobile, String message) async {
  final digits = mobile.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 10) return;
  final phone10 = digits.substring(digits.length - 10);
  final uri = Uri.parse('https://wa.me/91$phone10?text=${Uri.encodeComponent(message)}');
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const MonthlyDueTab(),
      const AllPoliciesTab(),
      const AddPolicyTab(),
      const CustomerMasterTab(),
      const ProspectsTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ram Finserve CRM', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'Family 360 Dashboard',
            icon: const Icon(Icons.dashboard_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FamilyDashboardScreen())),
          ),
        ],
      ),
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.calendar_month), label: 'Due'),
          NavigationDestination(icon: Icon(Icons.list_alt), label: 'Policies'),
          NavigationDestination(icon: Icon(Icons.add_circle_outline), label: 'Add'),
          NavigationDestination(icon: Icon(Icons.people_alt), label: 'Clients'),
          NavigationDestination(icon: Icon(Icons.track_changes), label: 'Prospects'),
        ],
      ),
    );
  }
}

class MonthlyDueTab extends StatefulWidget {
  const MonthlyDueTab({super.key});

  @override
  State<MonthlyDueTab> createState() => _MonthlyDueTabState();
}

class _MonthlyDueTabState extends State<MonthlyDueTab> {
  int _selectedMonth = DateTime.now().month;
  String _policyType = 'All';
  String _status = 'All';
  String _search = '';

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      Value: _selectedMonth,
                      decoration: const InputDecoration(labelText: 'Due Month'),
                      items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(_months[i]))),
                      onChanged: (v) => setState(() => _selectedMonth = v ?? _selectedMonth),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      Value: _policyType,
                      decoration: const InputDecoration(labelText: 'Type'),
                      items: ['All', 'Life', 'Health', 'Motor']
                          .map((t) => DropdownMenuItem(value: t, child: Text(t
