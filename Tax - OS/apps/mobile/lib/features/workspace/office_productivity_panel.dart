import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class OfficeProductivityPanel extends StatefulWidget {
  const OfficeProductivityPanel({
    required this.locale,
    required this.firmId,
    required this.membershipId,
    required this.canManage,
    required this.tasksFuture,
    required this.clientsFuture,
    required this.membersFuture,
    super.key,
  });

  final String locale;
  final String firmId;
  final String membershipId;
  final bool canManage;
  final Future<List<Map<String, dynamic>>> tasksFuture;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;

  @override
  State<OfficeProductivityPanel> createState() => _OfficeProductivityPanelState();
}

class _OfficeProductivityPanelState extends State<OfficeProductivityPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  DateTimeRange _range = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateTime.now(),
  );
  Future<_OfficeProductivityData>? _future;

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_OfficeProductivityData> _load() async {
    final start = DateTime(_range.start.year, _range.start.month, _range.start.day);
    final end = DateTime(_range.end.year, _range.end.month, _range.end.day).add(const Duration(days: 1));
    final startIso = start.toUtc().toIso8601String();
    final endIso = end.toUtc().toIso8601String();

    final results = await Future.wait([
      widget.tasksFuture,
      widget.clientsFuture,
      widget.membersFuture,
    ]);
    var tasks = List<Map<String, dynamic>>.from(results[0] as List<Map<String, dynamic>>);
    final clients = results[1] as List<Map<String, dynamic>>;
    final members = results[2] as List<Map<String, dynamic>>;
    if (!widget.canManage) {
      tasks = tasks.where((t) => t['assignee_membership_id'] == widget.membershipId).toList();
    }

    final taskIds = tasks.map((t) => t['id'] as String).toList();
    final reviewEvents = taskIds.isEmpty
        ? <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(await _db
            .from('work_item_review_events')
            .select('work_item_id, action, created_at')
            .eq('firm_id', widget.firmId)
            .inFilter('work_item_id', taskIds)
            .gte('created_at', startIso)
            .lt('created_at', endIso));

    final periods = widget.canManage
        ? List<Map<String, dynamic>>.from(await _db
            .from('tax_filing_periods')
            .select('id, client_id, status, due_date, period_start, period_end, filed_at, paid_at')
            .eq('firm_id', widget.firmId)
            .lte('period_start', end.subtract(const Duration(days: 1)).toIso8601String().substring(0, 10))
            .gte('period_end', start.toIso8601String().substring(0, 10)))
        : <Map<String, dynamic>>[];

    final names = <String, String>{
      for (final m in members)
        m['membership_id'] as String: (m['display_name'] ?? m['email'] ?? tr('عضو بالفريق', 'Team member')).toString(),
    };
    final clientNames = <String, String>{
      for (final c in clients) c['id'] as String: (c['display_name'] ?? '').toString(),
    };

    return _OfficeProductivityData(
      tasks: tasks,
      periods: periods,
      reviewEvents: reviewEvents,
      memberNames: names,
      clientNames: clientNames,
      range: _range,
      canManage: widget.canManage,
    );
  }

  void _reload() => setState(() => _future = _load());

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
      _future = _load();
    });
  }

  String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  int _countInPeriod(List<Map<String, dynamic>> tasks, String field, DateTime start, DateTime end) {
    return tasks.where((t) {
      final value = DateTime.tryParse(t[field]?.toString() ?? '');
      return value != null && !value.isBefore(start) && value.isBefore(end);
    }).length;
  }

  Future<void> _copyCsv(_OfficeProductivityData data) async {
    final start = DateTime(data.range.start.year, data.range.start.month, data.range.start.day);
    final end = DateTime(data.range.end.year, data.range.end.month, data.range.end.day).add(const Duration(days: 1));
    final created = _countInPeriod(data.tasks, 'created_at', start, end);
    final completed = _countInPeriod(data.tasks, 'completed_at', start, end);
    final open = data.tasks.where((t) => !{'completed', 'cancelled'}.contains(t['status'])).toList();
    final overdue = open.where((t) {
      final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
      return due != null && due.isBefore(DateTime.now());
    }).length;
    final byMember = <String, int>{};
    final byClient = <String, int>{};
    for (final task in open) {
      final member = task['assignee_membership_id']?.toString();
      final client = task['client_id']?.toString();
      if (member != null) byMember.update(member, (v) => v + 1, ifAbsent: () => 1);
      if (client != null) byClient.update(client, (v) => v + 1, ifAbsent: () => 1);
    }
    final rows = <List<Object?>>[
      [tr('تقرير إنتاجية المكتب', 'Office productivity report')],
      [tr('من', 'From'), _date(data.range.start)],
      [tr('إلى', 'To'), _date(data.range.end)],
      [],
      [tr('المؤشر', 'Metric'), tr('القيمة', 'Value')],
      [tr('مهام أُنشئت خلال الفترة', 'Tasks created in period'), created],
      [tr('مهام أُنجزت خلال الفترة', 'Tasks completed in period'), completed],
      [tr('مرات إرجاع للمراجعة خلال الفترة', 'Review returns in period'), data.reviewEvents.where((e) => e['action'] == 'returned').length],
      [tr('المهام المفتوحة حاليًا', 'Current open tasks'), open.length],
      [tr('المهام المتأخرة حاليًا', 'Current overdue tasks'), overdue],
      [tr('بانتظار المراجعة حاليًا', 'Currently awaiting review'), open.where((t) => t['status'] == 'ready_for_review').length],
      [tr('فترات الإقرار المتداخلة مع الفترة', 'Filing periods overlapping range'), data.periods.length],
      [],
      [tr('توزيع العمل الحالي حسب الموظف', 'Current workload by employee')],
      [tr('الموظف', 'Employee'), tr('مهام مفتوحة', 'Open tasks')],
      ...byMember.entries.map((e) => [data.memberNames[e.key] ?? tr('غير معروف', 'Unknown'), e.value]),
      [],
      [tr('العملاء الأعلى في المهام المفتوحة', 'Clients with most open tasks')],
      [tr('العميل', 'Client'), tr('مهام مفتوحة', 'Open tasks')],
      ...byClient.entries.map((e) => [data.clientNames[e.key] ?? tr('غير معروف', 'Unknown'), e.value]),
    ];
    final csv = rows.map((r) => r.map((v) => '"${(v ?? '').toString().replaceAll('"', '""').replaceAll('\r', ' ').replaceAll('\n', ' ')}"').join(',')).join('\r\n');
    await Clipboard.setData(ClipboardData(text: '\uFEFF$csv'));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('تم نسخ التقرير. الصقه في Excel.', 'Report copied. Paste it into Excel.'))));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_OfficeProductivityData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return Center(child: SelectableText(snapshot.error.toString()));
      final data = snapshot.data!;
      final start = DateTime(data.range.start.year, data.range.start.month, data.range.start.day);
      final end = DateTime(data.range.end.year, data.range.end.month, data.range.end.day).add(const Duration(days: 1));
      final created = _countInPeriod(data.tasks, 'created_at', start, end);
      final completed = _countInPeriod(data.tasks, 'completed_at', start, end);
      final returned = data.reviewEvents.where((e) => e['action'] == 'returned').length;
      final open = data.tasks.where((t) => !{'completed', 'cancelled'}.contains(t['status'])).toList();
      final overdue = open.where((t) {
        final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
        return due != null && due.isBefore(DateTime.now());
      }).toList();
      final review = open.where((t) => t['status'] == 'ready_for_review').toList();
      final workload = <String, int>{};
      final clientLoad = <String, int>{};
      for (final task in open) {
        final memberId = task['assignee_membership_id']?.toString();
        final clientId = task['client_id']?.toString();
        if (memberId != null) workload.update(memberId, (v) => v + 1, ifAbsent: () => 1);
        if (clientId != null) clientLoad.update(clientId, (v) => v + 1, ifAbsent: () => 1);
      }
      final sortedWorkload = workload.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final sortedClients = clientLoad.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final filed = data.periods.where((p) => {'filed', 'paid', 'closed'}.contains(p['status'])).length;
      final today = DateTime.now();
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('إنتاجية المكتب', 'Office productivity'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              Text(tr('صورة إجمالية لحركة المهام خلال الفترة، وحجم العمل المفتوح حاليًا على مستوى المكتب.', 'Office-wide view of task activity during the period and the current open workload.')),
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 12, children: [
                OutlinedButton.icon(onPressed: _chooseRange, icon: const Icon(Icons.date_range), label: Text('${_date(_range.start)} — ${_date(_range.end)}')),
                OutlinedButton.icon(onPressed: _reload, icon: const Icon(Icons.refresh), label: Text(tr('تحديث', 'Refresh'))),
                FilledButton.icon(onPressed: () => _copyCsv(data), icon: const Icon(Icons.content_copy), label: Text(tr('نسخ Excel / CSV', 'Copy Excel / CSV'))),
              ]),
              const SizedBox(height: 16),
              Wrap(spacing: 10, runSpacing: 10, children: [
                _OfficeMetric(label: tr('مهام أُنشئت خلال الفترة', 'Created in period'), value: created),
                _OfficeMetric(label: tr('مهام أُنجزت خلال الفترة', 'Completed in period'), value: completed),
                _OfficeMetric(label: tr('مرات الإرجاع', 'Review returns'), value: returned),
                _OfficeMetric(label: tr('مفتوحة حاليًا', 'Open now'), value: open.length),
                _OfficeMetric(label: tr('متأخرة حاليًا', 'Overdue now'), value: overdue.length),
                _OfficeMetric(label: tr('بانتظار المراجعة', 'Awaiting review'), value: review.length),
              ]),
              const SizedBox(height: 18),
              _OfficeSection(
                title: tr('توزيع عبء العمل الحالي على الفريق', 'Current team workload'),
                child: sortedWorkload.isEmpty
                    ? Text(tr('لا توجد مهام مفتوحة مسندة حاليًا.', 'No currently open assigned tasks.'))
                    : Column(children: [
                        for (final entry in sortedWorkload)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                            title: Text(data.memberNames[entry.key] ?? tr('عضو غير معروف', 'Unknown member')),
                            trailing: Chip(label: Text(entry.value.toString())),
                          ),
                      ]),
              ),
              const SizedBox(height: 12),
              _OfficeSection(
                title: tr('العملاء الأعلى في حجم المهام المفتوحة', 'Clients with the largest open workload'),
                child: sortedClients.isEmpty
                    ? Text(tr('لا توجد مهام مفتوحة مرتبطة بعملاء.', 'No open tasks linked to clients.'))
                    : Column(children: [
                        for (final entry in sortedClients.take(10))
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.business_outlined),
                            title: Text(data.clientNames[entry.key] ?? tr('عميل غير معروف', 'Unknown client')),
                            trailing: Chip(label: Text(entry.value.toString())),
                          ),
                      ]),
              ),
              const SizedBox(height: 12),
              _OfficeSection(
                title: tr('متابعة فترات الإقرارات', 'Filing-period overview'),
                child: Wrap(spacing: 24, runSpacing: 12, children: [
                  _OfficeSmallMetric(label: tr('فترات متداخلة مع الفترة', 'Periods overlapping range'), value: data.periods.length),
                  _OfficeSmallMetric(label: tr('مقدمة / مسددة / مغلقة', 'Filed / paid / closed'), value: filed),
                  _OfficeSmallMetric(label: tr('غير منتهية', 'Not yet closed'), value: data.periods.length - filed),
                ]),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'المهام المنشأة تُحسب بتاريخ الإنشاء، والمهام المنجزة بتاريخ الإنجاز. الإرجاعات تُحسب من سجل المراجعة خلال الفترة. المفتوحة والمتأخرة وعبء الموظفين والعملاء تمثل الوضع الحالي وقت تحديث التقرير، وليست تاريخية. فترات الإقرارات تُحسب إذا تداخلت تواريخها مع الفترة المختارة.',
                  'Tasks created are counted by creation date and completed tasks by completion date. Returns come from review history during the period. Open, overdue, employee and client workload figures are a current snapshot, not historical measures. Filing periods are included when their date range overlaps the selected period.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (!data.canManage) ...[
                const SizedBox(height: 6),
                Text(tr('يعرض التقرير المهام المسندة إليك فقط.', 'This report is limited to tasks assigned to you.'), style: Theme.of(context).textTheme.bodySmall),
              ],
            ]),
          ),
        ),
      );
    },
  );
}

class _OfficeProductivityData {
  const _OfficeProductivityData({
    required this.tasks,
    required this.periods,
    required this.reviewEvents,
    required this.memberNames,
    required this.clientNames,
    required this.range,
    required this.canManage,
  });
  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> periods;
  final List<Map<String, dynamic>> reviewEvents;
  final Map<String, String> memberNames;
  final Map<String, String> clientNames;
  final DateTimeRange range;
  final bool canManage;
}

class _OfficeMetric extends StatelessWidget {
  const _OfficeMetric({required this.label, required this.value});
  final String label;
  final int value;
  @override
  Widget build(BuildContext context) => Card(
    child: SizedBox(
      width: 158,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value.toString(), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(label),
        ]),
      ),
    ),
  );
}

class _OfficeSection extends StatelessWidget {
  const _OfficeSection({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const Divider(height: 20),
        child,
      ]),
    ),
  );
}

class _OfficeSmallMetric extends StatelessWidget {
  const _OfficeSmallMetric({required this.label, required this.value});
  final String label;
  final int value;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: Theme.of(context).textTheme.bodySmall),
    Text(value.toString(), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
  ]);
}
