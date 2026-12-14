import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class EngagementReportsPanel extends StatefulWidget {
  const EngagementReportsPanel({
    required this.locale,
    required this.firmId,
    required this.membershipId,
    required this.canManage,
    super.key,
  });

  final String locale;
  final String firmId;
  final String membershipId;
  final bool canManage;

  @override
  State<EngagementReportsPanel> createState() => _EngagementReportsPanelState();
}

class _EngagementReportsPanelState extends State<EngagementReportsPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<_ReportData> _future;
  String _filter = 'all';

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ReportData> _load() async {
    final engagements = await _db.from('client_engagements')
        .select('id,client_id,title,engagement_type,status,start_date,due_date,assignee_membership_id,reviewer_membership_id')
        .eq('firm_id', widget.firmId)
        .order('due_date');
    final clients = await _db.from('clients').select('id,display_name')
        .eq('firm_id', widget.firmId).isFilter('archived_at', null);
    final members = await _db.rpc(
      'list_firm_members',
      params: {'p_firm_id': widget.firmId},
    );
    return _ReportData(
      List<Map<String, dynamic>>.from(engagements),
      List<Map<String, dynamic>>.from(clients),
      List<Map<String, dynamic>>.from(members as List),
    );
  }

  void _reload() => setState(() => _future = _load());

  String _status(String value) => switch (value) {
    'new' => tr('جديد', 'New'),
    'in_progress' => tr('جاري العمل', 'In progress'),
    'waiting_client' => tr('بانتظار العميل', 'Waiting for client'),
    'waiting_authority' => tr('بانتظار المصلحة', 'Waiting for authority'),
    'completed' => tr('مكتمل', 'Completed'),
    'cancelled' => tr('ملغي', 'Cancelled'),
    _ => value,
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<_ReportData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('تعذر تحميل تقرير ملفات الأعمال.', 'Could not load engagement report.')),
          SelectableText(snapshot.error.toString()),
          TextButton(onPressed: _reload, child: Text(tr('إعادة المحاولة', 'Retry'))),
        ]));
      }
      final data = snapshot.data!;
      final clients = {for (final c in data.clients) c['id'] as String: c['display_name'] as String};
      final members = {for (final m in data.members) m['membership_id'] as String: (m['display_name'] ?? m['email'] ?? '').toString()};
      var rows = data.engagements;
      if (!widget.canManage) {
        rows = rows.where((r) => r['assignee_membership_id'] == widget.membershipId).toList();
      }
      final now = DateTime.now();
      final open = rows.where((r) => !{'completed', 'cancelled'}.contains(r['status'])).toList();
      final overdue = open.where((r) {
        final due = DateTime.tryParse(r['due_date']?.toString() ?? '');
        return due != null && due.isBefore(DateTime(now.year, now.month, now.day));
      }).toList();
      final waitingClient = open.where((r) => r['status'] == 'waiting_client').toList();
      final waitingAuthority = open.where((r) => r['status'] == 'waiting_authority').toList();
      final completed = rows.where((r) => r['status'] == 'completed').length;
      final byMember = <String, int>{};
      for (final row in open) {
        final id = row['assignee_membership_id']?.toString();
        if (id != null) byMember.update(id, (v) => v + 1, ifAbsent: () => 1);
      }
      final workload = byMember.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final visible = switch (_filter) {
        'overdue' => overdue,
        'waiting_client' => waitingClient,
        'waiting_authority' => waitingAuthority,
        'open' => open,
        _ => rows,
      };
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('متابعة ملفات الأعمال والخدمات', 'Engagement tracking report'),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  Text(tr('حالة الملفات المفتوحة والمتأخرة وما ينتظر العميل أو المصلحة، مع توزيع الملفات على المسؤولين.',
                    'Open and overdue engagements, items waiting on clients or authorities, and workload by assignee.')),
                ])),
                IconButton(onPressed: _reload, tooltip: tr('تحديث', 'Refresh'), icon: const Icon(Icons.refresh)),
              ]),
              const SizedBox(height: 16),
              Wrap(spacing: 10, runSpacing: 10, children: [
                _Metric(label: tr('إجمالي الملفات', 'Total files'), value: rows.length),
                _Metric(label: tr('مفتوحة', 'Open'), value: open.length),
                _Metric(label: tr('متأخرة', 'Overdue'), value: overdue.length, warning: overdue.isNotEmpty),
                _Metric(label: tr('بانتظار العميل', 'Waiting for client'), value: waitingClient.length),
                _Metric(label: tr('بانتظار المصلحة', 'Waiting for authority'), value: waitingAuthority.length),
                _Metric(label: tr('مكتملة', 'Completed'), value: completed),
              ]),
              const SizedBox(height: 18),
              Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('توزيع الملفات المفتوحة حسب المسؤول', 'Open files by assignee'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const Divider(),
                if (workload.isEmpty) Text(tr('لا توجد ملفات مفتوحة مسندة.', 'No open assigned engagements.')),
                for (final item in workload)
                  ListTile(contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                    title: Text(members[item.key].toString().isEmpty ? tr('عضو غير معروف', 'Unknown member') : members[item.key]!),
                    trailing: Chip(label: Text(item.value.toString()))),
              ]))),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _filter,
                decoration: InputDecoration(labelText: tr('عرض الملفات', 'Show files')),
                items: [
                  DropdownMenuItem(value: 'all', child: Text(tr('كل الملفات', 'All files'))),
                  DropdownMenuItem(value: 'open', child: Text(tr('المفتوحة', 'Open'))),
                  DropdownMenuItem(value: 'overdue', child: Text(tr('المتأخرة', 'Overdue'))),
                  DropdownMenuItem(value: 'waiting_client', child: Text(tr('بانتظار العميل', 'Waiting for client'))),
                  DropdownMenuItem(value: 'waiting_authority', child: Text(tr('بانتظار المصلحة', 'Waiting for authority'))),
                ],
                onChanged: (v) => setState(() => _filter = v ?? 'all'),
              ),
              const SizedBox(height: 10),
              if (visible.isEmpty)
                Card(child: Padding(padding: const EdgeInsets.all(20), child: Text(tr('لا توجد ملفات في هذا التصنيف.', 'No engagements in this category.'))))
              else
                for (final row in visible)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(overdue.any((x) => x['id'] == row['id']) ? Icons.warning_amber : Icons.folder_outlined),
                      title: Text(row['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text([
                        clients[row['client_id']] ?? '',
                        _status(row['status'] as String),
                        tr('المسؤول: ', 'Assigned: ') + (members[row['assignee_membership_id']] ?? '—'),
                        if (row['due_date'] != null) tr('الاستحقاق: ', 'Due: ') + row['due_date'].toString(),
                      ].where((x) => x.isNotEmpty).join(' • ')),
                    ),
                  ),
              if (!widget.canManage) Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(tr('يعرض التقرير الملفات المسندة إليك فقط.', 'This report is limited to engagements assigned to you.'),
                  style: Theme.of(context).textTheme.bodySmall),
              ),
            ]),
          ),
        ),
      );
    },
  );
}

class _ReportData {
  const _ReportData(this.engagements, this.clients, this.members);
  final List<Map<String, dynamic>> engagements;
  final List<Map<String, dynamic>> clients;
  final List<Map<String, dynamic>> members;
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, this.warning = false});
  final String label;
  final int value;
  final bool warning;
  @override
  Widget build(BuildContext context) => Card(
    child: SizedBox(width: 155, child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value.toString(), style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w800,
          color: warning ? Theme.of(context).colorScheme.error : null)),
        const SizedBox(height: 4),
        Text(label),
      ]),
    )),
  );
}
