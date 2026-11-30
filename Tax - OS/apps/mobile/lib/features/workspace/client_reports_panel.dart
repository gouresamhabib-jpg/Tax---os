import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class ClientReportsPanel extends StatefulWidget {
  const ClientReportsPanel({
    required this.locale,
    required this.firmId,
    required this.clientsFuture,
    required this.membersFuture,
    super.key,
  });

  final String locale;
  final String firmId;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;

  @override
  State<ClientReportsPanel> createState() => _ClientReportsPanelState();
}

class _ClientReportsPanelState extends State<ClientReportsPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  String? _clientId;
  DateTimeRange _range = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateTime.now(),
  );
  Future<_ClientReportData>? _reportFuture;

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    _initializeReport();
  }

  Future<void> _initializeReport() async {
    final clients = await widget.clientsFuture;
    if (!mounted || clients.isEmpty) return;
    final id = clients.first['id'] as String;
    setState(() {
      _clientId = id;
      _reportFuture = _loadReport(id, _range);
    });
  }

  Future<void> _buildReport(String clientId) async {
    setState(() {
      _clientId = clientId;
      _reportFuture = _loadReport(clientId, _range);
    });
  }

  Future<_ClientReportData> _loadReport(String clientId, DateTimeRange range) async {
    final start = DateTime(range.start.year, range.start.month, range.start.day);
    final endExclusive = DateTime(range.end.year, range.end.month, range.end.day).add(const Duration(days: 1));
    final tasks = await _db
        .from('work_items')
        .select('id, title, status, priority, assignee_membership_id, reviewer_membership_id, due_at, tax_filing_period_id, created_at, completed_at')
        .eq('firm_id', widget.firmId)
        .eq('client_id', clientId)
        .gte('created_at', start.toUtc().toIso8601String())
        .lt('created_at', endExclusive.toUtc().toIso8601String())
        .isFilter('archived_at', null)
        .order('created_at', ascending: false);
    final periods = await _db
        .from('tax_filing_periods')
        .select('id, client_tax_obligation_id, period_start, period_end, due_date, status, assignee_membership_id, reviewer_membership_id, filed_at, paid_at')
        .eq('firm_id', widget.firmId)
        .eq('client_id', clientId)
        .lte('period_start', endExclusive.subtract(const Duration(days: 1)).toIso8601String().substring(0, 10))
        .gte('period_end', start.toIso8601String().substring(0, 10))
        .order('period_start', ascending: false);
    final links = await _db
        .from('client_tax_obligations')
        .select('id, obligation_id')
        .eq('firm_id', widget.firmId)
        .eq('client_id', clientId);
    final catalogue = await _db
        .from('tax_obligation_catalog')
        .select('id, name_ar, name_en')
        .eq('is_active', true);
    final members = await widget.membersFuture;
    final memberNames = {
      for (final m in members)
        m['membership_id'] as String: (m['display_name'] ?? m['email'] ?? '') as String,
    };
    final obligationIds = {
      for (final link in links) link['id'] as String: link['obligation_id'] as String,
    };
    final obligationNames = {
      for (final item in catalogue)
        item['id'] as String: (ar ? item['name_ar'] : item['name_en']) as String,
    };
    return _ClientReportData(
      tasks: List<Map<String, dynamic>>.from(tasks),
      periods: List<Map<String, dynamic>>.from(periods),
      obligationIds: obligationIds,
      obligationNames: obligationNames,
      memberNames: memberNames,
      range: range,
    );
  }

  Future<void> _chooseRange() async {
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _range,
      helpText: tr('اختر فترة التقرير', 'Select report period'),
    );
    if (selected == null) return;
    setState(() {
      _range = selected;
      if (_clientId != null) _reportFuture = _loadReport(_clientId!, _range);
    });
  }

  String _memberName(_ClientReportData data, dynamic id) =>
      id == null ? tr('غير محدد', 'Unassigned') : data.memberNames[id] ?? tr('عضو بالمكتب', 'Office member');

  String _csvCell(Object? value) {
    final text = (value ?? '').toString().replaceAll('"', '""').replaceAll('\r', ' ').replaceAll('\n', ' ');
    return '"$text"';
  }

  Future<void> _copyCsv(_ClientReportData data, String clientName) async {
    final rows = <List<Object?>>[
      [tr('تقرير العميل', 'Client report'), clientName],
      [tr('من', 'From'), _date(data.range.start)],
      [tr('إلى', 'To'), _date(data.range.end)],
      [],
      [tr('المهام', 'Tasks')],
      [tr('المهمة', 'Task'), tr('الحالة', 'Status'), tr('الأولوية', 'Priority'), tr('المسؤول', 'Assignee'), tr('المراجع', 'Reviewer'), tr('تاريخ الاستحقاق', 'Due date'), tr('تاريخ الإنشاء', 'Created')],
      ...data.tasks.map((task) => [
        task['title'], _taskStatus(task['status'] as String), task['priority'],
        _memberName(data, task['assignee_membership_id']),
        _memberName(data, task['reviewer_membership_id']),
        _dateValue(task['due_at']), _dateValue(task['created_at']),
      ]),
      [],
      [tr('فترات الإقرار', 'Filing periods')],
      [tr('الالتزام', 'Obligation'), tr('بداية الفترة', 'Period start'), tr('نهاية الفترة', 'Period end'), tr('الاستحقاق', 'Due date'), tr('الحالة', 'Status'), tr('المسؤول', 'Assignee'), tr('المراجع', 'Reviewer'), tr('تاريخ التقديم', 'Filed at'), tr('تاريخ السداد', 'Paid at')],
      ...data.periods.map((period) => [
        data.obligationNames[data.obligationIds[period['client_tax_obligation_id']]] ?? '',
        period['period_start'], period['period_end'], period['due_date'],
        _filingStatus(period['status'] as String),
        _memberName(data, period['assignee_membership_id']),
        _memberName(data, period['reviewer_membership_id']),
        _dateValue(period['filed_at']), _dateValue(period['paid_at']),
      ]),
    ];
    final csv = rows.map((row) => row.map(_csvCell).join(',')).join('\r\n');
    await Clipboard.setData(ClipboardData(text: '\uFEFF$csv'));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('تم نسخ التقرير بصيغة CSV. الصقه في Excel لحفظه.', 'CSV report copied. Paste it into Excel to save it.'))),
      );
    }
  }

  String _date(DateTime date) => '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  String _dateValue(dynamic value) => value == null ? '—' : value.toString().replaceFirst('T', ' ').split('.').first;
  String _taskStatus(String value) => switch (value) {
    'todo' => tr('لم تبدأ', 'To do'),
    'in_progress' => tr('جاري التنفيذ', 'In progress'),
    'ready_for_review' => tr('جاهزة للمراجعة', 'Ready for review'),
    'completed' => tr('مكتملة', 'Completed'),
    'blocked' => tr('متوقفة', 'Blocked'),
    'cancelled' => tr('ملغاة', 'Cancelled'),
    _ => value,
  };
  String _filingStatus(String value) => switch (value) {
    'not_started' => tr('لم يبدأ', 'Not started'),
    'in_progress' => tr('جاري التجهيز', 'In progress'),
    'ready_for_review' => tr('جاهز للمراجعة', 'Ready for review'),
    'filed' => tr('تم التقديم', 'Filed'),
    'paid' => tr('تم السداد', 'Paid'),
    'closed' => tr('مغلق', 'Closed'),
    _ => value,
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: widget.clientsFuture,
    builder: (context, clientSnapshot) {
      if (clientSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (clientSnapshot.hasError) return Center(child: Text(clientSnapshot.error.toString()));
      final clients = clientSnapshot.data ?? [];
      if (clients.isEmpty) return Center(child: Text(tr('أضف عميلًا أولًا لبدء إعداد التقارير.', 'Add a client first to build reports.')));
      _clientId ??= clients.first['id'] as String;
      final selectedClient = clients.firstWhere((c) => c['id'] == _clientId, orElse: () => clients.first);
      if (_clientId != selectedClient['id']) _clientId = selectedClient['id'] as String;
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('تقارير العملاء', 'Client reports'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 5),
                Text(tr('ملخص قابل للاستخراج عن مهام العميل وإقراراته خلال أي فترة تختارها.', 'An exportable summary of a client’s tasks and filings for any selected period.')),
                const SizedBox(height: 18),
                Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  SizedBox(
                    width: 340,
                    child: DropdownButtonFormField<String>(
                      initialValue: _clientId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('العميل', 'Client'), border: const OutlineInputBorder()),
                      items: clients.map((client) => DropdownMenuItem<String>(
                        value: client['id'] as String,
                        child: Text(client['display_name'] as String, overflow: TextOverflow.ellipsis),
                      )).toList(),
                      onChanged: (value) => value == null ? null : _buildReport(value),
                    ),
                  ),
                  OutlinedButton.icon(onPressed: _chooseRange, icon: const Icon(Icons.date_range), label: Text('${_date(_range.start)} — ${_date(_range.end)}')),
                ]),
                const SizedBox(height: 18),
                if (_reportFuture == null)
                  Card(child: Padding(padding: const EdgeInsets.all(24), child: Text(tr('اختر العميل والفترة لعرض التقرير.', 'Choose a client and date range to view the report.'))))
                else
                  FutureBuilder<_ClientReportData>(
                    future: _reportFuture,
                    builder: (context, reportSnapshot) {
                      if (reportSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
                      if (reportSnapshot.hasError) return Card(child: Padding(padding: const EdgeInsets.all(20), child: SelectableText(reportSnapshot.error.toString())));
                      final data = reportSnapshot.data!;
                      final openTasks = data.tasks.where((t) => !{'completed', 'cancelled'}.contains(t['status'])).length;
                      final completedTasks = data.tasks.where((t) => t['status'] == 'completed').length;
                      final filed = data.periods.where((p) => {'filed', 'paid', 'closed'}.contains(p['status'])).length;
                      final overdue = data.tasks.where((t) => t['due_at'] != null && DateTime.tryParse(t['due_at'].toString())?.isBefore(DateTime.now()) == true && !{'completed', 'cancelled'}.contains(t['status'])).length;
                      final clientName = selectedClient['display_name'] as String;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(child: Text(clientName, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                            FilledButton.icon(onPressed: () => _copyCsv(data, clientName), icon: const Icon(Icons.content_copy), label: Text(tr('نسخ التقرير Excel / CSV', 'Copy Excel / CSV'))),
                          ]),
                          const SizedBox(height: 12),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            _Metric(label: tr('إجمالي المهام', 'Total tasks'), value: data.tasks.length.toString()),
                            _Metric(label: tr('مهام مفتوحة', 'Open tasks'), value: openTasks.toString()),
                            _Metric(label: tr('مهام مكتملة', 'Completed tasks'), value: completedTasks.toString()),
                            _Metric(label: tr('مهام متأخرة', 'Overdue tasks'), value: overdue.toString()),
                            _Metric(label: tr('فترات الإقرار', 'Filing periods'), value: data.periods.length.toString()),
                            _Metric(label: tr('مقدمة / مسددة', 'Filed / paid'), value: filed.toString()),
                          ]),
                          const SizedBox(height: 18),
                          _Section(title: tr('المهام خلال الفترة', 'Tasks in period'), child: data.tasks.isEmpty
                            ? Text(tr('لا توجد مهام أُنشئت خلال الفترة المحددة.', 'No tasks were created during this period.'))
                            : Column(children: data.tasks.map((task) => ListTile(
                                dense: true,
                                title: Text(task['title'] as String),
                                subtitle: Text('${_taskStatus(task['status'] as String)} • ${tr('المسؤول', 'Assignee')}: ${_memberName(data, task['assignee_membership_id'])} • ${tr('الاستحقاق', 'Due')}: ${_dateValue(task['due_at'])}'),
                              )).toList())),
                          const SizedBox(height: 14),
                          _Section(title: tr('الإقرارات والفترات الضريبية', 'Tax filings and periods'), child: data.periods.isEmpty
                            ? Text(tr('لا توجد فترات إقرار متداخلة مع الفترة المحددة.', 'No filing periods overlap the selected period.'))
                            : Column(children: data.periods.map((period) => ListTile(
                                dense: true,
                                title: Text(data.obligationNames[data.obligationIds[period['client_tax_obligation_id']]] ?? tr('التزام ضريبي', 'Tax obligation')),
                                subtitle: Text('${period['period_start']} — ${period['period_end']} • ${_filingStatus(period['status'] as String)} • ${tr('الاستحقاق', 'Due')}: ${period['due_date'] ?? '—'}'),
                              )).toList())),
                          const SizedBox(height: 12),
                          Text(tr('التقرير مبني على المهام التي أُنشئت داخل الفترة المحددة، وفترات الإقرار التي تتقاطع معها. لا يتضمن إيرادات أو ضرائب مستحقة ما لم تُسجل في النظام.', 'This report includes tasks created within the selected range and filing periods overlapping it. It does not include revenue or tax liabilities unless those are recorded in the system.'), style: Theme.of(context).textTheme.bodySmall),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _ClientReportData {
  const _ClientReportData({
    required this.tasks,
    required this.periods,
    required this.obligationIds,
    required this.obligationNames,
    required this.memberNames,
    required this.range,
  });
  final List<Map<String, dynamic>> tasks, periods;
  final Map<String, String> obligationIds, obligationNames, memberNames;
  final DateTimeRange range;
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Card(
    child: SizedBox(
      width: 170,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(label),
        ]),
      ),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const Divider(),
        child,
      ]),
    ),
  );
}
