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
    final startIso = start.toUtc().toIso8601String();
    final endIso = end.toUtc().toIso8601String();

    // Use the immutable assignment history, not the task's current assignee,
    // to determine who received each task during the selected period.
    final assignmentEvents = List<Map<String, dynamic>>.from(await _db
        .from('work_item_assignment_events')
        .select('work_item_id, event_type, new_assignee_membership_id, event_at')
        .eq('firm_id', widget.firmId)
        .inFilter('event_type', ['created', 'assignee_changed', 'assignee_and_reviewer_changed'])
        .gte('event_at', startIso)
        .lt('event_at', endIso)
        .not('new_assignee_membership_id', 'is', null)
        .order('event_at'));

    final taskIds = assignmentEvents
        .map((e) => e['work_item_id'] as String)
        .toSet()
        .toList();
    final members = await widget.membersFuture;
    final names = <String, String>{
      for (final m in members)
        m['membership_id'] as String: (m['display_name'] ?? m['email'] ?? tr('عضو بالفريق', 'Team member')).toString(),
    };

    if (!widget.canManage) {
      final ownEvents = assignmentEvents
          .where((e) => e['new_assignee_membership_id'] == widget.membershipId)
          .toList();
      taskIds
        ..clear()
        ..addAll(ownEvents.map((e) => e['work_item_id'] as String).toSet());
    }

    final currentTasks = List<Map<String, dynamic>>.from(await _db
        .from('work_items')
        .select('id, status, assignee_membership_id, due_at')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null));
    final currentOpenByMember = <String, int>{};
    final currentOverdueByMember = <String, int>{};
    final currentReviewByMember = <String, int>{};
    var unassignedOpenCount = 0;
    for (final task in currentTasks) {
      if ({'completed', 'cancelled'}.contains(task['status'])) continue;
      final assignee = task['assignee_membership_id'] as String?;
      if (assignee == null) {
        if (widget.canManage) unassignedOpenCount++;
        continue;
      }
      if (!widget.canManage && assignee != widget.membershipId) continue;
      currentOpenByMember.update(assignee, (value) => value + 1, ifAbsent: () => 1);
      final due = DateTime.tryParse(task['due_at']?.toString() ?? '');
      if (due != null && due.isBefore(DateTime.now())) {
        currentOverdueByMember.update(assignee, (value) => value + 1, ifAbsent: () => 1);
      }
      if (task['status'] == 'ready_for_review') {
        currentReviewByMember.update(assignee, (value) => value + 1, ifAbsent: () => 1);
      }
    }

    if (taskIds.isEmpty) {
      return _PerformanceData(
        names: names,
        tasksByMember: const {},
        returnedByMember: const {},
        currentOpenByMember: currentOpenByMember,
        currentOverdueByMember: currentOverdueByMember,
        currentReviewByMember: currentReviewByMember,
        unassignedOpenCount: unassignedOpenCount,
      );
    }

    final tasks = List<Map<String, dynamic>>.from(await _db
        .from('work_items')
        .select('id, title, status, assignee_membership_id, due_at, created_at, completed_at')
        .eq('firm_id', widget.firmId)
        .inFilter('id', taskIds)
        .isFilter('archived_at', null));
    final taskById = {for (final task in tasks) task['id'] as String: task};

    // Full assignment history lets us identify the responsible employee at
    // the moment a review return happened or a task was completed.
    final history = List<Map<String, dynamic>>.from(await _db
        .from('work_item_assignment_events')
        .select('work_item_id, new_assignee_membership_id, event_at')
        .eq('firm_id', widget.firmId)
        .inFilter('work_item_id', taskIds)
        .order('event_at'));
    final historyByTask = <String, List<Map<String, dynamic>>>{};
    for (final event in history) {
      historyByTask.putIfAbsent(event['work_item_id'] as String, () => []).add(event);
    }

    String? assigneeAt(String taskId, DateTime moment) {
      String? assignee;
      for (final event in historyByTask[taskId] ?? const <Map<String, dynamic>>[]) {
        final at = DateTime.tryParse(event['event_at']?.toString() ?? '');
        if (at == null || at.isAfter(moment)) break;
        assignee = event['new_assignee_membership_id'] as String?;
      }
      return assignee;
    }

    final byMemberAndTask = <String, Map<String, Map<String, dynamic>>>{};
    for (final event in assignmentEvents) {
      final taskId = event['work_item_id'] as String;
      final memberId = event['new_assignee_membership_id'] as String?;
      final task = taskById[taskId];
      if (memberId == null || task == null) continue;
      if (!widget.canManage && memberId != widget.membershipId) continue;
      final copy = Map<String, dynamic>.from(task)
        ..['_current_for_member'] = task['assignee_membership_id'] == memberId;
      final completedAt = DateTime.tryParse(task['completed_at']?.toString() ?? '');
      copy['_completed_for_member'] = task['status'] == 'completed' &&
          completedAt != null &&
          !completedAt.isBefore(start.toUtc()) &&
          completedAt.isBefore(end.toUtc()) &&
          assigneeAt(taskId, completedAt) == memberId;
      byMemberAndTask.putIfAbsent(memberId, () => {})[taskId] = copy;
    }

    final events = List<Map<String, dynamic>>.from(await _db
        .from('work_item_review_events')
        .select('work_item_id, action, created_at')
        .eq('firm_id', widget.firmId)
        .inFilter('work_item_id', taskIds)
        .eq('action', 'returned')
        .gte('created_at', startIso)
        .lt('created_at', endIso));
    final returnedByMember = <String, int>{};
    for (final event in events) {
      final taskId = event['work_item_id'] as String;
      final at = DateTime.tryParse(event['created_at']?.toString() ?? '');
      if (at == null) continue;
      final memberId = assigneeAt(taskId, at);
      if (memberId == null || (!widget.canManage && memberId != widget.membershipId)) continue;
      returnedByMember.update(memberId, (value) => value + 1, ifAbsent: () => 1);
    }

    final byMember = <String, List<Map<String, dynamic>>>{
      for (final entry in byMemberAndTask.entries)
        entry.key: entry.value.values.toList(),
    };
    return _PerformanceData(
      names: names,
      tasksByMember: byMember,
      returnedByMember: returnedByMember,
      currentOpenByMember: currentOpenByMember,
      currentOverdueByMember: currentOverdueByMember,
      currentReviewByMember: currentReviewByMember,
      unassignedOpenCount: unassignedOpenCount,
    );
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
      [tr('الموظف', 'Employee'), tr('إجمالي المهام', 'Assigned tasks'), tr('مكتملة', 'Completed'), tr('متأخرة حاليًا بالفترة', 'Period overdue'), tr('بانتظار المراجعة بالفترة', 'Period pending review'), tr('مرات الإرجاع', 'Returns'), tr('نسبة الإنجاز', 'Completion rate'), tr('عبء العمل المفتوح حاليًا', 'Current open workload'), tr('المتأخر حاليًا', 'Currently overdue'), tr('بانتظار المراجعة حاليًا', 'Currently pending review')],
      for (final id in memberIds)
        [
          data.names[id] ?? tr('عضو بالفريق', 'Team member'),
          (data.tasksByMember[id] ?? const <Map<String, dynamic>>[]).length,
          (data.tasksByMember[id] ?? const <Map<String, dynamic>>[]).where((t) => t['_completed_for_member'] == true).length,
          (data.tasksByMember[id] ?? const <Map<String, dynamic>>[]).where((t) {
            final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
            return t['_current_for_member'] == true && due != null && due.isBefore(DateTime.now()) && !{'completed', 'cancelled'}.contains(t['status']);
          }).length,
          data.tasksByMember[id]!.where((t) => t['_current_for_member'] == true && t['status'] == 'ready_for_review').length,
          data.returnedByMember[id] ?? 0,
          '${_rate(data.tasksByMember[id] ?? const <Map<String, dynamic>>[])}%',
          data.currentOpenByMember[id] ?? 0,
          data.currentOverdueByMember[id] ?? 0,
          data.currentReviewByMember[id] ?? 0,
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
      final ids = (widget.canManage ? data.names.keys.toList() : [widget.membershipId])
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
              Text(tr('مؤشرات الأداء حسب سجل إسناد المهام خلال الفترة المحددة. المتأخرات والمراجعات تعكس المسؤول الحالي.', 'Task metrics based on assignment history during the selected period. Overdue and review counts reflect current ownership.')),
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
                  final completed = tasks.where((t) => t['_completed_for_member'] == true).length;
                  final overdue = tasks.where((t) {
                    final due = DateTime.tryParse(t['due_at']?.toString() ?? '');
                    return due != null && due.isBefore(DateTime.now()) && !{'completed', 'cancelled'}.contains(t['status']);
                  }).length;
                  final review = tasks.where((t) => t['_current_for_member'] == true && t['status'] == 'ready_for_review').length;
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
                        _Metric(label: tr('عبء العمل المفتوح حاليًا', 'Current open workload'), value: '${data.currentOpenByMember[id] ?? 0}'),
                        _Metric(label: tr('المتأخر حاليًا', 'Currently overdue'), value: '${data.currentOverdueByMember[id] ?? 0}'),
                        _Metric(label: tr('بانتظار المراجعة حاليًا', 'Currently pending review'), value: '${data.currentReviewByMember[id] ?? 0}'),
                      ]),
                    ])),
                  );
                }),
              if (widget.canManage) ...[
                const SizedBox(height: 8),
                Card(child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(children: [
                    Expanded(child: Text(tr('مهام مفتوحة بدون مسؤول', 'Open tasks without an assignee'), style: Theme.of(context).textTheme.titleMedium)),
                    Text('${data.unassignedOpenCount}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  ]),
                )),
              ],
              const SizedBox(height: 8),
              Text(tr('نسبة الإنجاز = المهام التي أُنجزت خلال الفترة وكان الموظف مسؤولًا عنها وقت الإنجاز ÷ المهام المسندة إليه خلال الفترة. مرات الإرجاع تُنسب للمسؤول وقت الإرجاع. المتأخرات والمراجعات تخص المسؤول الحالي.', 'Completion rate = tasks completed during the period while assigned to the employee divided by distinct tasks assigned during the period. Returns are attributed to the assignee at the time of return. Overdue and review counts reflect current ownership.'), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
      );
    },
  );
}

class _PerformanceData {
  const _PerformanceData({
    required this.names,
    required this.tasksByMember,
    required this.returnedByMember,
    required this.currentOpenByMember,
    required this.currentOverdueByMember,
    required this.currentReviewByMember,
    required this.unassignedOpenCount,
  });
  final Map<String, String> names;
  final Map<String, List<Map<String, dynamic>>> tasksByMember;
  final Map<String, int> returnedByMember;
  final Map<String, int> currentOpenByMember;
  final Map<String, int> currentOverdueByMember;
  final Map<String, int> currentReviewByMember;
  final int unassignedOpenCount;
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
