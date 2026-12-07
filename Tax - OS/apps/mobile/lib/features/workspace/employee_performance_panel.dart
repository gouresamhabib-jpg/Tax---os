import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class EmployeePerformancePanel extends StatefulWidget {
  const EmployeePerformancePanel({
    required this.locale,
    required this.firmId,
    required this.membershipId,
    required this.canManage,
    required this.membersFuture,
    super.key,
  });

  final String locale;
  final String firmId;
  final String membershipId;
  final bool canManage;
  final Future<List<Map<String, dynamic>>> membersFuture;

  @override
  State<EmployeePerformancePanel> createState() => _EmployeePerformancePanelState();
}

class _EmployeePerformancePanelState extends State<EmployeePerformancePanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  DateTimeRange _range = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateTime.now(),
  );
  String _memberId = '';
  Future<_PerformanceData>? _future;

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_PerformanceData> _load() async {
    final start = DateTime(_range.start.year, _range.start.month, _range.start.day);
    final end = DateTime(_range.end.year, _range.end.month, _range.end.day).add(const Duration(days: 1));
    var query = _db
        .from('work_items')
        .select('id, title, status, assignee_membership_id, due_at, created_at, completed_at')
        .eq('firm_id', widget.firmId)
        .gte('created_at', start.toUtc().toIso8601String())
        .lt('created_at', end.toUtc().toIso8601String())
        .isFilter('archived_at', null);
    if (!widget.canManage) query = query.eq('assignee_membership_id', widget.membershipId);
    final tasks = List<Map<String, dynamic>>.from(await query.order('created_at', ascending: false));
    final taskIds = tasks.map((t) => t['id'] as String).toList();
    List<Map<String, dynamic>> events = [];
    if (taskIds.isNotEmpty) {
      events = List<Map<String, dynamic>>.from(await _db
          .from('work_item_review_events')
          .select('work_item_id, action, created_at')
          .eq('firm_id', widget.firmId)
          .inFilter('work_item_id', taskIds)
          .eq('action', 'returned')
          .gte('created_at', start.toUtc().toIso8601String())
          .lt('created_at', end.toUtc().toIso8601String()));
    }
    final members = await widget.membersFuture;
    final names = <String, String>{
      for (final m in members)
        m['membership_id'] as String: (m['display_name'] ?? m['email'] ?? tr('عضو بالفريق', 'Team member')).toString(),
    };
    final byMember = <String, List<Map<String, dynamic>>>{};
    for (final task in tasks) {
      final id = task['assignee_membership_id'] as String?;
      if (id == null) continue;
      byMember.putIfAbsent(id, () => []).add(task);
    }
    final returnedByMember = <String, int>{};
    final taskAssignees = {for (final t in tasks) t['id'] as String: t['assignee_membership_id'] as String?};
    for (final event in events) {
      final assignee = taskAssignees[event['work_item_id']];
      if (assignee != null) returnedByMember.update(assignee, (v) => v + 1, ifAbsent: () => 1);
    }
    return _PerformanceData(names: names, tasksByMember: byMember, returnedByMember: returnedByMember, range: _range);
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _chooseRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _range,
      helpText: tr('اختر فترة التقرير', 'Select report period'),
    );
    if (picked == null) return;
    setState(() {
      _range = picked;
      _future = _load();
    });
  }

  String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _copyCsv(_PerformanceData data, List<String> memberIds) async {
    final rows = <List<Object?>>[
      [tr('الموظف', 'Employee'), tr('إجمالي المهام', 'Assigned tasks'), tr('مكتملة', 'Completed'), tr('متأخرة حاليًا', 'Overdue now'), tr('بانتظار المراجعة', 'Pending review'), tr('مرات الإرجاع', 'Returns'), tr('نسبة الإنجاز', 'Completion rate')],
      for (final id in memberIds)
        [
          data.names[id] ?? tr('عضو بالفريق', 'Team member'),
          data.tasksByMember[id]!.length,
          data.tasksByMember[id]!.where((t) => t['status'] == 'completed').length,
          data.tasksByMember[id]!.where((t) {
            final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
            return due != null && due.isBefore(DateTime.now()) && !{'completed', 'cancelled'}.contains(t['status']);
          }).length,
          data.tasksByMember[id]!.where((t) => t['status'] == 'ready_for_review').length,
          data.returnedByMember[id] ?? 0,
          '${_rate(data.tasksByMember[id]!)}%',
        ],
    ];
    final csv = rows.map((r) => r.map((v) => '"${(v ?? '').toString().replaceAll('"', '""')}"').join(',')).join('\r\n');
    await Clipboard.setData(ClipboardData(text: '\uFEFF$csv'));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('تم نسخ التقرير. الصقه في Excel.', 'Report copied. Paste it into Excel.'))));
    }
  }

  int _rate(List<Map<String, dynamic>> tasks) {
    if (tasks.isEmpty) return 0;
    return (tasks.where((t) => t['status'] == 'completed').length * 100 / tasks.length).round();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_PerformanceData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return Center(child: SelectableText(snapshot.error.toString()));
      final data = snapshot.data!;
      final ids = (widget.canManage ? data.tasksByMember.keys.toList() : [widget.membershipId])
        ..sort((a, b) => (data.names[a] ?? '').compareTo(data.names[b] ?? ''));
      final visibleIds = _memberId.isEmpty ? ids : ids.where((id) => id == _memberId).toList();
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('أداء الموظفين', 'Employee performance'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              Text(tr('مؤشرات المهام حسب الموظف خلال فترة الإنشاء المحددة. المتأخرات محسوبة حتى اليوم.', 'Task metrics by assignee for tasks created in the selected period. Overdue counts are current as of today.')),
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 12, children: [
                OutlinedButton.icon(onPressed: _chooseRange, icon: const Icon(Icons.date_range), label: Text('${_date(_range.start)} — ${_date(_range.end)}')),
                if (widget.canManage)
                  FutureBuilder<List<Map<String, dynamic>>>(
                    future: widget.membersFuture,
                    builder: (context, membersSnapshot) {
                      final members = membersSnapshot.data ?? [];
                      return SizedBox(width: 260, child: DropdownButtonFormField<String>(
                        initialValue: _memberId,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: tr('الموظف', 'Employee'), border: const OutlineInputBorder()),
                        items: [
                          DropdownMenuItem(value: '', child: Text(tr('كل الموظفين', 'All employees'))),
                          ...members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '').toString(), overflow: TextOverflow.ellipsis))),
                        ],
                        onChanged: (v) => setState(() => _memberId = v ?? ''),
                      ));
                    },
                  ),
                OutlinedButton.icon(onPressed: _reload, icon: const Icon(Icons.refresh), label: Text(tr('تحديث', 'Refresh'))),
                FilledButton.icon(onPressed: () => _copyCsv(data, visibleIds), icon: const Icon(Icons.content_copy), label: Text(tr('نسخ Excel / CSV', 'Copy Excel / CSV'))),
              ]),
              const SizedBox(height: 16),
              if (visibleIds.isEmpty)
                Card(child: Padding(padding: const EdgeInsets.all(24), child: Text(tr('لا توجد مهام مسندة خلال الفترة المحددة.', 'No tasks assigned in the selected period.'))))
              else
                ...visibleIds.map((id) {
                  final tasks = data.tasksByMember[id] ?? <Map<String, dynamic>>[];
                  final completed = tasks.where((t) => t['status'] == 'completed').length;
                  final overdue = tasks.where((t) {
                    final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
                    return due != null && due.isBefore(DateTime.now()) && !{'completed', 'cancelled'}.contains(t['status']);
                  }).length;
                  final review = tasks.where((t) => t['status'] == 'ready_for_review').length;
                  final returned = data.returnedByMember[id] ?? 0;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(data.names[id] ?? tr('عضو بالفريق', 'Team member'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        _Metric(label: tr('إجمالي المهام', 'Assigned'), value: tasks.length.toString()),
                        _Metric(label: tr('مكتملة', 'Completed'), value: completed.toString()),
                        _Metric(label: tr('متأخرة حاليًا', 'Overdue now'), value: overdue.toString()),
                        _Metric(label: tr('بانتظار المراجعة', 'Pending review'), value: review.toString()),
                        _Metric(label: tr('مرات الإرجاع', 'Returns'), value: returned.toString()),
                        _Metric(label: tr('نسبة الإنجاز', 'Completion rate'), value: '${_rate(tasks)}%'),
                      ]),
                    ])),
                  );
                }),
              const SizedBox(height: 8),
              Text(tr('نسبة الإنجاز = المهام المكتملة ÷ إجمالي المهام المسندة خلال الفترة. مرات الإرجاع تُحسب من سجل المراجعة، وقد تتكرر للمهمة نفسها. المهام المرتبطة بإقرارات ضريبية تدخل ضمن التقرير إذا كانت ضمن الفترة.', 'Completion rate = completed tasks divided by all tasks assigned during the period. Returns are review-event counts and may include multiple returns for one task. Filing-linked tasks are included when created in the period.'), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
      );
    },
  );
}

class _PerformanceData {
  const _PerformanceData({required this.names, required this.tasksByMember, required this.returnedByMember, required this.range});
  final Map<String, String> names;
  final Map<String, List<Map<String, dynamic>>> tasksByMember;
  final Map<String, int> returnedByMember;
  final DateTimeRange range;
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Card(
    child: SizedBox(width: 145, child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(label),
      ]),
    )),
  );
}
