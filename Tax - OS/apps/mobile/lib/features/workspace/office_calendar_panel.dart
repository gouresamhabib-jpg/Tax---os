import 'package:material_ui/material_ui.dart';

class OfficeCalendarPanel extends StatefulWidget {
  const OfficeCalendarPanel({
    required this.locale,
    required this.tasksFuture,
    required this.clientsFuture,
    required this.membersFuture,
    required this.onRefresh,
    super.key,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> tasksFuture;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;
  final VoidCallback onRefresh;

  @override
  State<OfficeCalendarPanel> createState() => _OfficeCalendarPanelState();
}

class _OfficeCalendarPanelState extends State<OfficeCalendarPanel> {
  late DateTime _weekStart = _startOfWeek(DateTime.now());
  String _selectedMemberId = '';

  bool get _ar => widget.locale == 'ar';
  String tr(String ar, String en) => _ar ? ar : en;

  DateTime _startOfWeek(DateTime value) {
    final day = DateTime(value.year, value.month, value.day);
    return day.subtract(Duration(days: day.weekday - DateTime.monday));
  }


  String _weekday(DateTime value) {
    const ar = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
    const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return (_ar ? ar : en)[value.weekday - 1];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
        future: Future.wait([
          widget.tasksFuture,
          widget.clientsFuture,
          widget.membersFuture,
        ]),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: SelectableText(
                snapshot.error.toString(),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            );
          }

          final tasks = snapshot.data![0] as List<Map<String, dynamic>>;
          final clients = snapshot.data![1] as List<Map<String, dynamic>>;
          final members = snapshot.data![2] as List<Map<String, dynamic>>;
          final clientNames = {
            for (final item in clients) item['id']: item['display_name'],
          };
          final memberNames = {
            for (final item in members) item['membership_id']: item['display_name'],
          };
          final filteredTasks = tasks.where((task) {
            return _selectedMemberId.isEmpty ||
                task['assignee_membership_id']?.toString() == _selectedMemberId;
          }).toList();
          final weekDays = List.generate(
            7,
            (index) => _weekStart.add(Duration(days: index)),
          );
          final datedTasks = filteredTasks.where((task) {
            final due = task['due_at'];
            return due != null && DateTime.tryParse(due.toString()) != null;
          }).toList();

          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr('تقويم المكتب', 'Office calendar'),
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              Text(tr(
                                'عرض أسبوعي للمواعيد التشغيلية ومهام الفريق.',
                                'Weekly view of operational due dates and team tasks.',
                              )),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: tr('الأسبوع السابق', 'Previous week'),
                          onPressed: () => setState(() {
                            _weekStart = _weekStart.subtract(const Duration(days: 7));
                          }),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        IconButton(
                          tooltip: tr('الأسبوع التالي', 'Next week'),
                          onPressed: () => setState(() {
                            _weekStart = _weekStart.add(const Duration(days: 7));
                          }),
                          icon: const Icon(Icons.chevron_right),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _weekStart = _startOfWeek(DateTime.now());
                          }),
                          child: Text(tr('هذا الأسبوع', 'This week')),
                        ),
                        IconButton(
                          tooltip: tr('تحديث', 'Refresh'),
                          onPressed: widget.onRefresh,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SizedBox(
                        width: 360,
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedMemberId,
                          decoration: InputDecoration(
                            labelText: tr('عرض مهام الموظف', 'Show tasks for'),
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: [
                            DropdownMenuItem(
                              value: '',
                              child: Text(tr('كل موظفي المكتب', 'All office members')),
                            ),
                            for (final member in members)
                              DropdownMenuItem(
                                value: member['membership_id'].toString(),
                                child: Text(member['display_name']?.toString() ?? ''),
                              ),
                          ],
                          onChanged: (value) => setState(() {
                            _selectedMemberId = value ?? '';
                          }),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final compact = constraints.maxWidth < 650;
                            return Column(
                              children: [
                                for (final day in weekDays) ...[
                                  if (day != weekDays.first)
                                    const Divider(height: 18),
                                  _CalendarDay(
                                    date: day,
                                    weekday: _weekday(day),
                                    compact: compact,
                                    tasks: datedTasks.where((task) {
                                      final due = DateTime.parse(task['due_at'].toString()).toLocal();
                                      return due.year == day.year &&
                                          due.month == day.month &&
                                          due.day == day.day;
                                    }).toList()
                                      ..sort((a, b) => a['due_at']
                                          .toString()
                                          .compareTo(b['due_at'].toString())),
                                    clientNames: clientNames,
                                    memberNames: memberNames,
                                    locale: widget.locale,
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr(
                        'يعرض التقويم مواعيد المهام المسجلة فقط؛ ولا يمثل المواعيد القانونية للإقرارات الضريبية.',
                        'This calendar shows saved task due dates only; it does not establish statutory tax filing deadlines.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.date,
    required this.weekday,
    required this.compact,
    required this.tasks,
    required this.clientNames,
    required this.memberNames,
    required this.locale,
  });

  final DateTime date;
  final String weekday;
  final bool compact;
  final List<Map<String, dynamic>> tasks;
  final Map<dynamic, dynamic> clientNames;
  final Map<dynamic, dynamic> memberNames;
  final String locale;

  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final isToday = date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: compact ? 88 : 130,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                weekday,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: isToday ? Theme.of(context).colorScheme.primary : null,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (isToday)
                Text(
                  tr('اليوم', 'Today'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: tasks.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    tr('لا توجد مهام مستحقة', 'No tasks due'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : Column(
                  children: [
                    for (final task in tasks)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.task_alt_outlined),
                        title: Text(task['title']?.toString() ?? ''),
                        subtitle: Text([
                          clientNames[task['client_id']]?.toString() ?? '',
                          if (task['assignee_membership_id'] != null)
                            tr('المسؤول: ', 'Assignee: ') +
                                (memberNames[task['assignee_membership_id']]?.toString() ??
                                    tr('غير معروف', 'Unknown')),
                          tr('الحالة: ', 'Status: ') +
                              (task['status']?.toString() ?? ''),
                        ].where((value) => value.isNotEmpty).join(' • ')),
                        trailing: compact
                            ? null
                            : Chip(
                                label: Text(
                                  task['priority']?.toString() ?? 'normal',
                                ),
                              ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
