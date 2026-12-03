import 'package:material_ui/material_ui.dart';

class DashboardPanel extends StatelessWidget {
  const DashboardPanel({
    required this.locale,
    required this.clientsFuture,
    required this.tasksFuture,
    required this.membersFuture,
    required this.onOpenClients,
    required this.onOpenTasks,
    super.key,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> tasksFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;
  final VoidCallback onOpenClients;
  final VoidCallback onOpenTasks;

  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
        future: Future.wait([clientsFuture, tasksFuture, membersFuture]),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _DashboardMessage(snapshot.error.toString(), error: true);
          }
          final clients = List<Map<String, dynamic>>.from(snapshot.data![0] as List);
          final tasks = List<Map<String, dynamic>>.from(snapshot.data![1] as List);
          final members = List<Map<String, dynamic>>.from(snapshot.data![2] as List);
          final today = DateUtils.dateOnly(DateTime.now());
          final active = tasks.where((t) => !{'completed', 'cancelled'}.contains(t['status'])).toList();
          final overdue = active.where((t) {
            final due = DateTime.tryParse(t['due_at'] as String? ?? '');
            return due != null && DateUtils.dateOnly(due).isBefore(today);
          }).toList();
          final dueSoon = active.where((t) {
            final due = DateTime.tryParse(t['due_at'] as String? ?? '');
            return due != null &&
                !DateUtils.dateOnly(due).isBefore(today) &&
                !DateUtils.dateOnly(due).isAfter(today.add(const Duration(days: 7)));
          }).toList();
          final names = {
            for (final m in members)
              m['membership_id'] as String: m['display_name'] as String,
          };
          final sorted = [...active]
            ..sort((a, b) {
              final da = DateTime.tryParse(a['due_at'] as String? ?? '') ??
                  DateTime.utc(9999);
              final db = DateTime.tryParse(b['due_at'] as String? ?? '') ??
                  DateTime.utc(9999);
              return da.compareTo(db);
            });
          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('نظرة عامة على المكتب', 'Office overview'),
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 5),
                    Text(tr('ملخص مباشر للعملاء والمهام ومواعيد التسليم.', 'Live snapshot of clients, tasks, and upcoming due dates.')),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _MetricCard(label: tr('إجمالي العملاء', 'Total clients'), value: clients.length, icon: Icons.people_alt_outlined, onTap: onOpenClients),
                        _MetricCard(label: tr('المهام المفتوحة', 'Open tasks'), value: active.length, icon: Icons.pending_actions_outlined, onTap: onOpenTasks),
                        _MetricCard(label: tr('مهام متأخرة', 'Overdue tasks'), value: overdue.length, icon: Icons.warning_amber_outlined, onTap: onOpenTasks, warning: overdue.isNotEmpty),
                        _MetricCard(label: tr('مستحقة خلال 7 أيام', 'Due in 7 days'), value: dueSoon.length, icon: Icons.event_available_outlined, onTap: onOpenTasks),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        Expanded(child: Text(tr('أقرب المواعيد', 'Upcoming work'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                        TextButton(onPressed: onOpenTasks, child: Text(tr('عرض كل المهام', 'All tasks'))),
                      ],
                    ),
                    if (sorted.isEmpty)
                      _DashboardMessage(tr('لا توجد مهام مفتوحة حاليًا.', 'There are no open tasks right now.'))
                    else
                      Card(
                        child: Column(
                          children: [
                            for (var i = 0; i < sorted.take(8).length; i++) ...[
                              if (i > 0) const Divider(height: 1),
                              _TaskLine(task: sorted[i], memberNames: names, locale: locale),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 24),
                    Text(tr('توزيع المهام حسب المسؤول', 'Tasks by assignee'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    if (active.isEmpty)
                      _DashboardMessage(tr('لا توجد مهام تحتاج إلى متابعة.', 'No tasks currently need attention.'))
                    else
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final entry in _groupByAssignee(active).entries)
                            Chip(
                              avatar: const Icon(Icons.person_outline, size: 18),
                              label: Text('${names[entry.key] ?? tr('عضو غير معروف', 'Unknown member')}: ${entry.value}'),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      );

  Map<String, int> _groupByAssignee(List<Map<String, dynamic>> tasks) {
    final counts = <String, int>{};
    for (final task in tasks) {
      final id = task['assignee_membership_id'] as String? ?? 'unassigned';
      counts.update(id, (value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }
}

class CalendarPanel extends StatelessWidget {
  const CalendarPanel({
    required this.locale,
    required this.tasksFuture,
    required this.membersFuture,
    super.key,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> tasksFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;

  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
        future: Future.wait([tasksFuture, membersFuture]),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _DashboardMessage(snapshot.error.toString(), error: true);
          }
          final tasks = List<Map<String, dynamic>>.from(snapshot.data![0] as List);
          final members = List<Map<String, dynamic>>.from(snapshot.data![1] as List);
          final names = {
            for (final m in members)
              m['membership_id'] as String: m['display_name'] as String,
          };
          final scheduled = tasks.where((task) =>
              task['due_at'] != null &&
              !{'completed', 'cancelled'}.contains(task['status'])).toList()
            ..sort((a, b) => DateTime.parse(a['due_at'] as String)
                .compareTo(DateTime.parse(b['due_at'] as String)));
          final today = DateUtils.dateOnly(DateTime.now());
          final grouped = <DateTime, List<Map<String, dynamic>>>{};
          for (final task in scheduled) {
            final date = DateUtils.dateOnly(DateTime.parse(task['due_at'] as String));
            grouped.putIfAbsent(date, () => []).add(task);
          }
          final dates = grouped.keys.toList()..sort();
          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('التقويم والمواعيد', 'Calendar and due dates'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 5),
                    Text(tr('عرض زمني للمهام ومواعيد الإقرارات المسجلة بالمكتب. المواعيد المعروضة هي المواعيد المدخلة داخل TaxOS.', 'Timeline of office tasks and filing deadlines. Dates shown are the dates entered in TaxOS.')),
                    const SizedBox(height: 18),
                    if (dates.isEmpty)
                      _DashboardMessage(tr('لا توجد مهام لها موعد استحقاق مسجل.', 'No tasks have a due date yet.'))
                    else
                      for (final date in dates) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 8),
                          child: Row(
                            children: [
                              Text(MaterialLocalizations.of(context).formatFullDate(date), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                              const SizedBox(width: 8),
                              if (date.isBefore(today))
                                Chip(label: Text(tr('متأخر', 'Overdue')), visualDensity: VisualDensity.compact),
                              const Spacer(),
                              Text('${grouped[date]!.length} ${tr('مهمة', 'tasks')}'),
                            ],
                          ),
                        ),
                        Card(
                          child: Column(
                            children: [
                              for (var i = 0; i < grouped[date]!.length; i++) ...[
                                if (i > 0) const Divider(height: 1),
                                _TaskLine(task: grouped[date]![i], memberNames: names, locale: locale),
                              ],
                            ],
                          ),
                        ),
                      ],
                  ],
                ),
              ),
            ),
          );
        },
      );
}

class _TaskLine extends StatelessWidget {
  const _TaskLine({required this.task, required this.memberNames, required this.locale});
  final Map<String, dynamic> task;
  final Map<String, String> memberNames;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final ar = locale == 'ar';
    final due = DateTime.tryParse(task['due_at'] as String? ?? '');
    final status = task['status'] as String? ?? 'todo';
    final assignee = memberNames[task['assignee_membership_id']] ??
        (ar ? 'عضو غير معروف' : 'Unknown member');
    final overdue = due != null &&
        DateUtils.dateOnly(due).isBefore(DateUtils.dateOnly(DateTime.now())) &&
        !{'completed', 'cancelled'}.contains(status);
    return ListTile(
      leading: CircleAvatar(
        child: Icon(overdue ? Icons.warning_amber_outlined : Icons.task_alt_outlined),
      ),
      title: Text(task['title'] as String? ?? ''),
      subtitle: Text('${ar ? 'المسؤول: ' : 'Assigned: '}$assignee${due == null ? '' : ' • ${MaterialLocalizations.of(context).formatMediumDate(DateTime(due.year, due.month, due.day))}'}'),
      trailing: Chip(label: Text(_status(status, ar))),
    );
  }

  String _status(String status, bool ar) => switch (status) {
        'in_progress' => ar ? 'جاري التنفيذ' : 'In progress',
        'ready_for_review' => ar ? 'للمراجعة' : 'For review',
        'blocked' => ar ? 'متوقفة' : 'Blocked',
        'completed' => ar ? 'مكتملة' : 'Completed',
        'cancelled' => ar ? 'ملغاة' : 'Cancelled',
        _ => ar ? 'لم تبدأ' : 'To do',
      };
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value, required this.icon, required this.onTap, this.warning = false});
  final String label;
  final int value;
  final IconData icon;
  final VoidCallback onTap;
  final bool warning;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 245,
        child: Card(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Icon(icon, size: 28, color: warning ? Theme.of(context).colorScheme.error : const Color(0xFF176B67)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$value', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                        Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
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

class _DashboardMessage extends StatelessWidget {
  const _DashboardMessage(this.message, {this.error = false});
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(message, style: error ? TextStyle(color: Theme.of(context).colorScheme.error) : null),
        ),
      );
}
