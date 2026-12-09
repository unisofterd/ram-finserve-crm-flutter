import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Show widget errors as text instead of a grey/black screen
    ErrorWidget.builder = (details) => Container(
          color: Colors.white,
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Text(
              'UI error:\n${details.exception}\n\n${details.stack}',
              textDirection: TextDirection.ltr,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ),
        );

    try {
      await Firebase.initializeApp().timeout(const Duration(seconds: 15));
      runApp(const RamFinserveApp());
    } catch (e, st) {
      runApp(StartupErrorApp(message: '$e\n\n$st'));
    }
  }, (error, stack) {
    debugPrint('Uncaught error: $error\n$stack');
  });
}

class StartupErrorApp extends StatelessWidget {
  final String message;
  const StartupErrorApp({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('Startup error')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(message),
        ),
      ),
    );
  }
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
  final TextEditingController _pwdCtrl = TextEditingController();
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
                const Text(
                  'Ram Finserve CRM',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _pwdCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Access Password',
                    errorText: _err,
                  ),
                  onSubmitted: (_) => _check(),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: _check,
                    child: const Text('Login'),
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

String safeDocKey(String raw) =>
    raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

String normPolKey(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();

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
        if (xm.isNotEmpty &&
            (xm['status'] ?? '').toString().toLowerCase() != 'paid') {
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

Future<void> openZlibB64File(
  BuildContext context,
  String filename,
  String zlibB64,
) async {
  try {
    final compressed = base64Decode(zlibB64);
    final rawBytes = zlib.decode(compressed);
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$filename');
    await file.writeAsBytes(rawBytes, flush: true);
    await OpenFilex.open(file.path);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open file: $e')),
      );
    }
  }
}

Future<void> launchWhatsApp(String mobile, String message) async {
  final digits = mobile.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 10) return;
  final phone10 = digits.substring(digits.length - 10);
  final uri = Uri.parse(
    'https://wa.me/91$phone10?text=${Uri.encodeComponent(message)}',
  );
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
    final pages = <Widget>[
      const MonthlyDueTab(),
      const AllPoliciesTab(),
      const AddPolicyTab(),
      const CustomerMasterTab(),
      const ProspectsTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Ram Finserve CRM',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Family 360 Dashboard',
            icon: const Icon(Icons.dashboard_rounded),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const FamilyDashboardScreen()),
            ),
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

  static const List<String> _months = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> _types = <String>['All', 'Life', 'Health', 'Motor'];

  static const List<String> _statuses = <String>[
    'All',
    'Force',
    'Revival',
    'Matured',
    'Expired',
    'Surrendered',
    'Other',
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
                      value: _selectedMonth,
                      decoration: const InputDecoration(labelText: 'Due Month'),
                      items: List.generate(
                        12,
                        (i) => DropdownMenuItem<int>(
                          value: i + 1,
                          child: Text(_months[i]),
                        ),
                      ),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedMonth = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _policyType,
                      decoration: const InputDecoration(labelText: 'Type'),
                      items: _types
                          .map(
                            (t) => DropdownMenuItem<String>(
                              value: t,
                              child: Text(t),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _policyType = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _status,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: _statuses
                          .map(
                            (s) => DropdownMenuItem<String>(
                              value: s,
                              child: Text(s),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _status = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Filter Family Head / Customer / Vehicle...',
                ),
                onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
              ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance.collection('policies').snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snap.data!.docs.where((d) {
                final r = asMap(d.data());
                if (!isDueInMonth(r, _selectedMonth)) return false;
                if (_policyType != 'All' &&
                    (r['insurance_type'] ?? '').toString().toLowerCase() !=
                        _policyType.toLowerCase()) {
                  return false;
                }
                if (_status != 'All' &&
                    (r['status'] ?? 'Force').toString().toLowerCase() !=
                        _status.toLowerCase()) {
                  return false;
                }
                if (_search.isNotEmpty) {
                  final hay =
                      '${r['family_head']} ${r['customer_name']} ${r['policy_number']} ${r['vehicle_number']}'
                          .toLowerCase();
                  if (!hay.contains(_search)) return false;
                }
                return true;
              }).toList();

              final totalPrem = docs.fold<double>(
                0.0,
                (acc, d) =>
                    acc +
                    (double.tryParse((asMap(d.data())['premium'] ?? 0).toString()) ??
                        0.0),
              );

              return Column(
                children: [
                  Container(
                    width: double.infinity,
                    color: Colors.blue.shade50,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(
                      '${_months[_selectedMonth - 1]} Due: ${docs.length} Policies  |  Total: ₹${totalPrem.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0D47A1),
                      ),
                    ),
                  ),
                  Expanded(
                    child: docs.isEmpty
                        ? const Center(
                            child: Text('No due policies match these filters.'),
                          )
                        : ListView.builder(
                            itemCount: docs.length,
                            itemBuilder: (_, i) => PolicyCard(
                              docId: docs[i].id,
                              data: asMap(docs[i].data()),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class AllPoliciesTab extends StatefulWidget {
  const AllPoliciesTab({super.key});

  @override
  State<AllPoliciesTab> createState() => _AllPoliciesTabState();
}

class _AllPoliciesTabState extends State<AllPoliciesTab> {
  String _type = 'All';
  String _query = '';

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: 115,
                child: DropdownButtonFormField<String>(
                  value: _type,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: ['All', 'Life', 'Health', 'Motor']
                      .map(
                        (t) => DropdownMenuItem<String>(
                          value: t,
                          child: Text(t),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _type = v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Name, Policy No, Vehicle No...',
                  ),
                  onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance.collection('policies').snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snap.data!.docs.where((d) {
                final r = asMap(d.data());
                if (_type != 'All' &&
                    (r['insurance_type'] ?? '').toString().toLowerCase() !=
                        _type.toLowerCase()) {
                  return false;
                }
                if (_query.isNotEmpty) {
                  final hay =
                      '${r['customer_name']} ${r['family_head']} ${r['policy_number']} ${r['vehicle_number']} ${r['company']}'
                          .toLowerCase();
                  if (!hay.contains(_query)) return false;
                }
                return true;
              }).toList();

              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (_, i) => PolicyCard(
                  docId: docs[i].id,
                  data: asMap(docs[i].data()),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class PolicyCard extends StatelessWidget {
  final String docId;
  final Map<String, dynamic> data;

  const PolicyCard({super.key, required this.docId, required this.data});

  @override
  Widget build(BuildContext context) {
    final type = (data['insurance_type'] ?? 'Life').toString();
    final cust = (data['customer_name'] ?? '').toString();
    final polNo = (data['policy_number'] ?? '').toString();
    final veh = (data['vehicle_number'] ?? '').toString();
    final prem = (data['premium'] ?? 0).toString();
    final due = (data['renewal_date'] ?? data['fup_date'] ?? '').toString();
    final status = (data['status'] ?? 'Force').toString();
    final mob = (data['mobile'] ?? '').toString();

    final icon = type.toLowerCase() == 'motor'
        ? Icons.directions_car
        : (type.toLowerCase() == 'health'
            ? Icons.health_and_safety
            : Icons.shield);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: ListTile(
        leading: CircleAvatar(child: Icon(icon)),
        title: Text(cust, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          '${veh.isNotEmpty ? "$veh - " : ""}Pol: $polNo\n₹$prem - Due: $due - [$status]',
        ),
        isThreeLine: true,
        trailing: IconButton(
          icon: const Icon(Icons.chat, color: Colors.green),
          tooltip: 'Send WhatsApp Reminder',
          onPressed: () => launchWhatsApp(
            mob,
            'Vanakkam $cust, friendly reminder from Ram Finserve. Your $type policy ($polNo) for ₹$prem is due on $due. - Ramamurthy',
          ),
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PolicyDetailScreen(docId: docId, data: data),
          ),
        ),
      ),
    );
  }
}

class PolicyDetailScreen extends StatefulWidget {
  final String docId;
  final Map<String, dynamic> data;

  const PolicyDetailScreen({super.key, required this.docId, required this.data});

  @override
  State<PolicyDetailScreen> createState() => _PolicyDetailScreenState();
}

class _PolicyDetailScreenState extends State<PolicyDetailScreen> {
  late final TextEditingController _fhCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _mobCtrl;
  late final TextEditingController _polCtrl;
  late final TextEditingController _compCtrl;
  late final TextEditingController _premCtrl;
  late final TextEditingController _dueCtrl;
  late final TextEditingController _vehCtrl;
  late final TextEditingController _remCtrl;
  late String _status;

  static const List<String> _validStatuses = <String>[
    'Force',
    'Revival',
    'Matured',
    'Expired',
    'Surrendered',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    final d = widget.data;
    _fhCtrl = TextEditingController(text: (d['family_head'] ?? '').toString());
    _nameCtrl = TextEditingController(text: (d['customer_name'] ?? '').toString());
    _mobCtrl = TextEditingController(text: (d['mobile'] ?? '').toString());
    _polCtrl = TextEditingController(text: (d['policy_number'] ?? '').toString());
    _compCtrl = TextEditingController(text: (d['company'] ?? '').toString());
    _premCtrl = TextEditingController(text: (d['premium'] ?? 0).toString());
    _dueCtrl = TextEditingController(
      text: (d['renewal_date'] ?? d['fup_date'] ?? '').toString(),
    );
    _vehCtrl = TextEditingController(text: (d['vehicle_number'] ?? '').toString());
    _remCtrl = TextEditingController(text: (d['remarks'] ?? '').toString());
    final rawSt = (d['status'] ?? 'Force').toString();
    _status = _validStatuses.contains(rawSt) ? rawSt : 'Force';
  }

  @override
  void dispose() {
    _fhCtrl.dispose();
    _nameCtrl.dispose();
    _mobCtrl.dispose();
    _polCtrl.dispose();
    _compCtrl.dispose();
    _premCtrl.dispose();
    _dueCtrl.dispose();
    _vehCtrl.dispose();
    _remCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveEdits() async {
    final due = _dueCtrl.text.trim();
    final cname = _nameCtrl.text.trim();
    final fh = _fhCtrl.text.trim().isEmpty ? cname : _fhCtrl.text.trim();
    await FirebaseFirestore.instance
        .collection('policies')
        .doc(widget.docId)
        .set({
      'family_head': fh,
      'customer_name': cname,
      'mobile': _mobCtrl.text.trim(),
      'policy_number': _polCtrl.text.trim(),
      'company': _compCtrl.text.trim(),
      'premium': double.tryParse(_premCtrl.text.trim()) ?? 0.0,
      'renewal_date': due,
      'fup_date': due,
      'vehicle_number': _vehCtrl.text.trim().toUpperCase(),
      'status': _status,
      'remarks': _remCtrl.text.trim(),
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    if (cname.isNotEmpty) {
      await FirebaseFirestore.instance
          .collection('customer_master')
          .doc(safeDocKey(cname.toLowerCase()))
          .set({
        'family_head': fh,
        'customer_name': cname,
        'mobile': _mobCtrl.text.trim(),
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Policy updated & synced!')),
      );
      Navigator.pop(context);
    }
  }

  Future<void> _deletePolicy() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Policy?'),
        content: Text('Delete policy ${_polCtrl.text} permanently?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await FirebaseFirestore.instance
          .collection('policies')
          .doc(widget.docId)
          .delete();
      await FirebaseFirestore.instance
          .collection('policy_pdfs')
          .doc(safeDocKey(_polCtrl.text))
          .delete();
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _openStoredPdf() async {
    final doc = await FirebaseFirestore.instance
        .collection('policy_pdfs')
        .doc(safeDocKey(_polCtrl.text))
        .get();
    if (!doc.exists) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No stored PDF for this policy.')),
        );
      }
      return;
    }
    final d = asMap(doc.data());
    if (mounted) {
      await openZlibB64File(
        context,
        (d['filename'] ?? '${_polCtrl.text}.pdf').toString(),
        (d['pdf_zlib_b64'] ?? '').toString(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_polCtrl.text),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            tooltip: 'Open Stored PDF',
            onPressed: _openStoredPdf,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            tooltip: 'Delete',
            onPressed: _deletePolicy,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          TextField(
            controller: _fhCtrl,
            decoration: const InputDecoration(labelText: 'Family Head'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: 'Customer Name'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _mobCtrl,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Mobile No'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _polCtrl,
            decoration: const InputDecoration(labelText: 'Policy Number'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _compCtrl,
            decoration: const InputDecoration(labelText: 'Company'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _premCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Premium (₹)'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _dueCtrl,
            decoration: const InputDecoration(
              labelText: 'Renewal / FUP Date (DD-MM-YYYY)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _vehCtrl,
            decoration: const InputDecoration(labelText: 'Vehicle No (if Motor)'),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: _validStatuses
                .map(
                  (s) => DropdownMenuItem<String>(
                    value: s,
                    child: Text(s),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _status = v);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _remCtrl,
            decoration: const InputDecoration(labelText: 'Remarks'),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _saveEdits,
            icon: const Icon(Icons.save),
            label: const Text('Save Changes'),
          ),
          const SizedBox(height: 16),
          const Text(
            'All Stored Fields',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const Divider(),
          ...widget.data.entries
              .where(
                (e) =>
                    e.key != 'updated_at' &&
                    e.value != null &&
                    e.value.toString().isNotEmpty,
              )
              .map(
                (e) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    '${e.key}: ${e.value}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class AddPolicyTab extends StatefulWidget {
  const AddPolicyTab({super.key});

  @override
  State<AddPolicyTab> createState() => _AddPolicyTabState();
}

class _AddPolicyTabState extends State<AddPolicyTab> {
  final TextEditingController _fhCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _mobCtrl = TextEditingController();
  final TextEditingController _polCtrl = TextEditingController();
  final TextEditingController _compCtrl = TextEditingController();
  final TextEditingController _vehCtrl = TextEditingController();
  final TextEditingController _premCtrl = TextEditingController();
  final TextEditingController _refCtrl = TextEditingController();
  String _type = 'Life';
  String _mode = 'Yearly';
  DateTime _start = DateTime.now();
  DateTime _renewal = DateTime.now().add(const Duration(days: 365));
  bool _overwrite = false;

  static const List<String> _modes = <String>[
    'Yearly',
    'Half-Yearly',
    'Quarterly',
    'Monthly',
    'Single',
  ];

  @override
  void dispose() {
    _fhCtrl.dispose();
    _nameCtrl.dispose();
    _mobCtrl.dispose();
    _polCtrl.dispose();
    _compCtrl.dispose();
    _vehCtrl.dispose();
    _premCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cname = _nameCtrl.text.trim();
    final mob = _mobCtrl.text.trim();
    final pol = _polCtrl.text.trim();
    if (cname.isEmpty || mob.isEmpty || pol.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Fill Name, Mobile, and Policy Number'),
          ),
        );
      }
      return;
    }

    final existingSnap =
        await FirebaseFirestore.instance.collection('policies').get();
    final dup = existingSnap.docs.where(
      (d) =>
          normPolKey((asMap(d.data())['policy_number'] ?? '').toString()) ==
          normPolKey(pol),
    );
    if (dup.isNotEmpty && !_overwrite) {
      final exName = asMap(dup.first.data())['customer_name'] ?? '';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'ALREADY ENTERED under $exName! Enable Overwrite to update.',
            ),
          ),
        );
      }
      return;
    }

    final fh = _fhCtrl.text.trim().isEmpty ? cname : _fhCtrl.text.trim();
    final startStr = fmtDmy(_start);
    final renStr = fmtDmy(_renewal);

    await FirebaseFirestore.instance
        .collection('policies')
        .doc(safeDocKey(pol))
        .set({
      'family_head': fh,
      'customer_name': cname,
      'mobile': mob,
      'policy_number': pol,
      'company': _compCtrl.text.trim(),
      'insurance_type': _type,
      'vehicle_number': _vehCtrl.text.trim().toUpperCase(),
      'premium': double.tryParse(_premCtrl.text.trim()) ?? 0.0,
      'payment_mode': _mode,
      'start_date': startStr,
      'renewal_date': renStr,
      'fup_date': renStr,
      'client_since': startStr,
      'ref_by': _refCtrl.text.trim(),
      'status': 'Force',
      'agent_code': 'Self',
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await FirebaseFirestore.instance
        .collection('customer_master')
        .doc(safeDocKey(cname.toLowerCase()))
        .set({
      'family_head': fh,
      'customer_name': cname,
      'mobile': mob,
      'ref_by': _refCtrl.text.trim(),
      'client_since': startStr,
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    _fhCtrl.clear();
    _nameCtrl.clear();
    _mobCtrl.clear();
    _polCtrl.clear();
    _compCtrl.clear();
    _vehCtrl.clear();
    _premCtrl.clear();
    _refCtrl.clear();
    if (mounted) {
      setState(() => _overwrite = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Policy Saved & Synced to Customer Master!'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        DropdownButtonFormField<String>(
          value: _type,
          decoration: const InputDecoration(labelText: 'Policy Type'),
          items: ['Life', 'Health', 'Motor']
              .map(
                (t) => DropdownMenuItem<String>(
                  value: t,
                  child: Text(t),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _type = v);
          },
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _fhCtrl,
          decoration: const InputDecoration(labelText: 'Family Head (optional)'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _nameCtrl,
          decoration: const InputDecoration(labelText: 'Customer Name *'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _mobCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Mobile No *'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _polCtrl,
          decoration: const InputDecoration(labelText: 'Policy Number *'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _compCtrl,
          decoration: const InputDecoration(
            labelText: 'Company (LIC / Star Health / UIIC)',
          ),
        ),
        if (_type == 'Motor') ...[
          const SizedBox(height: 10),
          TextField(
            controller: _vehCtrl,
            decoration: const InputDecoration(labelText: 'Vehicle Register No *'),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _premCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Premium (₹)'),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          value: _mode,
          decoration: const InputDecoration(labelText: 'Payment Mode'),
          items: _modes
              .map(
                (m) => DropdownMenuItem<String>(
                  value: m,
                  child: Text(m),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _mode = v);
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _start,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2050),
                  );
                  if (d != null && mounted) setState(() => _start = d);
                },
                child: Text('Start: ${fmtDmy(_start)}'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _renewal,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2050),
                  );
                  if (d != null && mounted) setState(() => _renewal = d);
                },
                child: Text('Due: ${fmtDmy(_renewal)}'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _refCtrl,
          decoration: const InputDecoration(labelText: 'Referred By'),
        ),
        CheckboxListTile(
          value: _overwrite,
          contentPadding: EdgeInsets.zero,
          title: const Text('Overwrite if Policy Number already exists'),
          onChanged: (v) => setState(() => _overwrite = v ?? false),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.save),
          label: const Text('Save Policy'),
        ),
      ],
    );
  }
}

class CustomerMasterTab extends StatefulWidget {
  const CustomerMasterTab({super.key});

  @override
  State<CustomerMasterTab> createState() => _CustomerMasterTabState();
}

class _CustomerMasterTabState extends State<CustomerMasterTab> {
  String _search = '';

  Future<void> _uploadDocForClient(String clientName, String familyHead) async {
    final res = await FilePicker.platform.pickFiles(withData: true);
    if (res == null || res.files.single.bytes == null) return;
    final f = res.files.single;
    final compressed = ZLibCodec(level: 9).encode(f.bytes!);
    final b64 = base64Encode(compressed);
    if (b64.length > 940000) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File too large (>940 KB compressed).')),
        );
      }
      return;
    }
    await FirebaseFirestore.instance.collection('client_documents').add({
      'client_key': clientName.toLowerCase(),
      'customer_name': clientName,
      'family_head': familyHead.isEmpty ? clientName : familyHead,
      'category': 'Policy Copy',
      'filename': f.name,
      'mime_type': 'application/octet-stream',
      'size_kb': (f.bytes!.length / 1024).toStringAsFixed(1),
      'notes': 'Uploaded from Mobile',
      'file_zlib_b64': b64,
      'uploaded_at': FieldValue.serverTimestamp(),
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Uploaded ${f.name}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search Customer / Family Head / Mobile...',
            ),
            onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream:
                FirebaseFirestore.instance.collection('customer_master').snapshots(),
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snap.data!.docs.where((d) {
                final r = asMap(d.data());
                if (_search.isEmpty) return true;
                return '${r['customer_name']} ${r['family_head']} ${r['mobile']} ${r['email']}'
                    .toLowerCase()
                    .contains(_search);
              }).toList();

              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (_, i) {
                  final r = asMap(docs[i].data());
                  final cname = (r['customer_name'] ?? '').toString();
                  final fh = (r['family_head'] ?? cname).toString();
                  return Card(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person)),
                      title: Text(
                        cname,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        'Family Head: $fh\nMob: ${r['mobile'] ?? ''} - Email: ${r['email'] ?? ''}',
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        icon: const Icon(Icons.upload_file),
                        tooltip: 'Upload Client Document',
                        onPressed: () => _uploadDocForClient(cname, fh),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class ProspectsTab extends StatelessWidget {
  const ProspectsTab({super.key});

  Future<void> _addProspectDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final mobCtrl = TextEditingController();
    final enqCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Add Prospect'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Name *'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: mobCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Mobile *'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: enqCtrl,
              decoration: const InputDecoration(labelText: 'Enquiry About *'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: refCtrl,
              decoration: const InputDecoration(labelText: 'Referred By'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isNotEmpty &&
                  mobCtrl.text.trim().isNotEmpty) {
                await FirebaseFirestore.instance.collection('prospects').add({
                  'name': nameCtrl.text.trim(),
                  'mobile': mobCtrl.text.trim(),
                  'enquiry_about': enqCtrl.text.trim(),
                  'ref_by': refCtrl.text.trim(),
                  'email': '',
                  'address': '',
                  'remarks': '',
                  'updated_at': FieldValue.serverTimestamp(),
                });
                if (context.mounted) Navigator.pop(context);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    mobCtrl.dispose();
    enqCtrl.dispose();
    refCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addProspectDialog(context),
        icon: const Icon(Icons.person_add),
        label: const Text('Add Prospect'),
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('prospects').snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snap.data!.docs;
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final r = asMap(docs[i].data());
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: ListTile(
                  title: Text(
                    (r['name'] ?? '').toString(),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '${r['enquiry_about'] ?? ''} - Mob: ${r['mobile'] ?? ''}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.chat, color: Colors.green),
                    onPressed: () => launchWhatsApp(
                      (r['mobile'] ?? '').toString(),
                      'Vanakkam ${r['name']}, following up on your ${r['enquiry_about']} enquiry with Ram Finserve. - Ramamurthy',
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class FamilyDashboardScreen extends StatefulWidget {
  const FamilyDashboardScreen({super.key});

  @override
  State<FamilyDashboardScreen> createState() => _FamilyDashboardScreenState();
}

class _FamilyDashboardScreenState extends State<FamilyDashboardScreen> {
  String? _selectedHead;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Family Head 360 Dashboard')),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('policies').snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final allDocs = snap.data!.docs
              .map((d) => <String, dynamic>{'id': d.id, ...asMap(d.data())})
              .toList();
          final heads = allDocs
              .map(
                (r) => (r['family_head'] ?? r['customer_name'] ?? '')
                    .toString()
                    .trim(),
              )
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
          if (heads.isEmpty) {
            return const Center(child: Text('No policies found.'));
          }
          _selectedHead ??= heads.first;
          final fam = allDocs
              .where(
                (r) =>
                    (r['family_head'] ?? '')
                            .toString()
                            .trim()
                            .toLowerCase() ==
                        _selectedHead!.toLowerCase() ||
                    (r['customer_name'] ?? '')
                            .toString()
                            .trim()
                            .toLowerCase() ==
                        _selectedHead!.toLowerCase(),
              )
              .toList();
          final totalPrem = fam.fold<double>(
            0.0,
            (s, r) =>
                s + (double.tryParse((r['premium'] ?? 0).toString()) ?? 0.0),
          );

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: DropdownButtonFormField<String>(
                  value: _selectedHead,
                  decoration: const InputDecoration(
                    labelText: 'Select Family Head',
                  ),
                  items: heads
                      .map(
                        (h) => DropdownMenuItem<String>(
                          value: h,
                          child: Text(h),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedHead = v);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Policies: ${fam.length}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      'Total Premium: ₹${totalPrem.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Color(0xFF0D47A1),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView.builder(
                  itemCount: fam.length,
                  itemBuilder: (_, i) => PolicyCard(
                    docId: fam[i]['id'].toString(),
                    data: fam[i],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
