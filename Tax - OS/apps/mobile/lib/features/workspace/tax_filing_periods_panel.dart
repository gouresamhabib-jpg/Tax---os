import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class TaxFilingPeriodsPanel extends StatefulWidget {
  const TaxFilingPeriodsPanel({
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
  State<TaxFilingPeriodsPanel> createState() => _TaxFilingPeriodsPanelState();
}

class _TaxFilingPeriodsPanelState extends State<TaxFilingPeriodsPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<_FilingData> _future;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_FilingData> _load() async {
    final clients = await _db
        .from('clients')
        .select('id, display_name')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null)
        .order('display_name');
    final catalogue = await _db
        .from('tax_obligation_catalog')
        .select('id, name_ar, name_en, frequency')
        .eq('is_active', true)
        .order('name_ar');
    final clientObligations = await _db
        .from('client_tax_obligations')
        .select('id, client_id, obligation_id')
        .eq('firm_id', widget.firmId)
        .eq('is_active', true);
    final periods = await _db
        .from('tax_filing_periods')
        .select('id, client_id, client_tax_obligation_id, period_start, period_end, due_date, status, assignee_membership_id, reviewer_membership_id')
        .eq('firm_id', widget.firmId)
        .order('due_date');
    final members = await _db.rpc(
      'list_firm_members',
      params: {'p_firm_id': widget.firmId},
    );
    return _FilingData(
      clients: List<Map<String, dynamic>>.from(clients),
      catalogue: List<Map<String, dynamic>>.from(catalogue),
      clientObligations: List<Map<String, dynamic>>.from(clientObligations),
      periods: List<Map<String, dynamic>>.from(periods),
      members: List<Map<String, dynamic>>.from(members as List),
    );
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  Future<void> _create(_FilingData data) async {
    if (data.clientObligations.isEmpty || data.members.isEmpty) {
      _message(tr('يجب ربط التزام بعميل وإضافة أعضاء للمكتب أولًا.', 'Assign an obligation to a client and add office members first.'), error: true);
      return;
    }
    final draft = await showDialog<_FilingDraft>(
      context: context,
      builder: (_) => _FilingDialog(locale: widget.locale, data: data),
    );
    if (draft == null) return;
    try {
      await _db.from('tax_filing_periods').insert({
        'firm_id': widget.firmId,
        'client_id': draft.clientId,
        'client_tax_obligation_id': draft.clientObligationId,
        'period_start': _date(draft.start),
        'period_end': _date(draft.end),
        'due_date': draft.due == null ? null : _date(draft.due!),
        'assignee_membership_id': draft.assigneeId,
        'reviewer_membership_id': draft.reviewerId,
        'notes': draft.notes.trim().isEmpty ? null : draft.notes.trim(),
        'created_by_membership_id': widget.membershipId,
        'updated_by_membership_id': widget.membershipId,
      });
      await _refresh();
      _message(tr('تم إنشاء فترة الإقرار وتعيين المسؤول.', 'Filing period created and assigned.'));
    } on PostgrestException catch (e) {
      _message(e.code == '23505' ? tr('هذه الفترة مسجلة بالفعل لهذا الالتزام.', 'This filing period already exists for this obligation.') : e.message, error: true);
    }
  }

  Future<void> _changeStatus(String id, String status) async {
    try {
      final update = <String, dynamic>{'status': status, 'updated_by_membership_id': widget.membershipId};
      if (status == 'filed') update['filed_at'] = DateTime.now().toUtc().toIso8601String();
      if (status == 'paid') update['paid_at'] = DateTime.now().toUtc().toIso8601String();
      await _db.from('tax_filing_periods').update(update).eq('firm_id', widget.firmId).eq('id', id);
      await _refresh();
    } on PostgrestException catch (e) {
      _message(e.message, error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(value),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_FilingData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) {
        return Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('تعذر تحميل متابعة الإقرارات.', 'Could not load filing periods.')),
            const SizedBox(height: 8),
            SelectableText(snapshot.error.toString()),
            TextButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: Text(tr('إعادة المحاولة', 'Retry'))),
          ]),
        ));
      }
      final data = snapshot.data!;
      final clients = {for (final x in data.clients) x['id'] as String: x['display_name'] as String};
      final obligations = {for (final x in data.catalogue) x['id'] as String: x};
      final links = {for (final x in data.clientObligations) x['id'] as String: x};
      final members = {for (final x in data.members) x['membership_id'] as String: x['display_name'] as String};
      final rows = data.periods.where((p) => clients.containsKey(p['client_id']) && links.containsKey(p['client_tax_obligation_id'])).toList();
      final counts = {for (final s in _statuses) s: rows.where((x) => x['status'] == s).length};
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('متابعة الإقرارات', 'Filing workflow'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 5),
                Text(tr('تابع كل فترة ضريبية من بدء التجهيز حتى التقديم والسداد.', 'Track each tax period from preparation through filing and payment.')),
              ])),
              if (widget.canManage) FilledButton.icon(onPressed: () => _create(data), icon: const Icon(Icons.add), label: Text(tr('فترة إقرار جديدة', 'New filing period'))),
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final s in _statuses) Chip(label: Text('${_statusLabel(s)}: ${counts[s]}'))]),
            const SizedBox(height: 16),
            if (rows.isEmpty)
              Card(child: Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('لا توجد فترات إقرار بعد. أنشئ فترة جديدة لالتزام مربوط بأحد العملاء.', 'No filing periods yet. Create a period for an obligation assigned to a client.'), textAlign: TextAlign.center))))
            else
              Card(child: Column(children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  Builder(builder: (context) {
                    final row = rows[i];
                    final link = links[row['client_tax_obligation_id']]!;
                    final obligation = obligations[link['obligation_id']];
                    final status = row['status'] as String;
                    final due = row['due_date'] as String?;
                    final assignee = members[row['assignee_membership_id']] ?? tr('غير محدد', 'Unassigned');
                    final reviewer = members[row['reviewer_membership_id']] ?? tr('غير محدد', 'Unassigned');
                    return ListTile(
                      isThreeLine: true,
                      leading: CircleAvatar(child: Icon(status == 'filed' || status == 'paid' ? Icons.task_alt : Icons.receipt_long_outlined)),
                      title: Text('${clients[row['client_id']]} — ${obligation == null ? '' : (ar ? obligation['name_ar'] : obligation['name_en'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${row['period_start']} → ${row['period_end']} • ${tr('الاستحقاق', 'Due')}: ${due ?? tr('غير محدد', 'Not set')}\n${tr('المسؤول', 'Assigned')}: $assignee • ${tr('المراجع', 'Reviewer')}: $reviewer'),
                      trailing: SizedBox(width: 175, child: DropdownButtonFormField<String>(
                        initialValue: status,
                        isExpanded: true,
                        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                        items: _statuses.map((s) => DropdownMenuItem(value: s, child: Text(_statusLabel(s), overflow: TextOverflow.ellipsis))).toList(),
                        onChanged: (v) { if (v != null) _changeStatus(row['id'] as String, v); },
                      )),
                    );
                  }),
                ],
              ])),
            const SizedBox(height: 12),
            Text(tr('المواعيد لا تُحتسب تلقائيًا. أدخل موعد الاستحقاق بعد التحقق من الدورية والقواعد القانونية المنطبقة على العميل والفترة.', 'Due dates are not calculated automatically. Enter a due date only after verifying the rules applicable to the client and period.'), style: Theme.of(context).textTheme.bodySmall),
          ]),
        )),
      );
    },
  );

  String _statusLabel(String value) => switch (value) {
    'not_started' => tr('لم يبدأ', 'Not started'),
    'in_progress' => tr('جاري التجهيز', 'In progress'),
    'ready_for_review' => tr('جاهز للمراجعة', 'Ready for review'),
    'filed' => tr('تم التقديم', 'Filed'),
    'paid' => tr('تم السداد', 'Paid'),
    'closed' => tr('مغلق', 'Closed'),
    _ => value,
  };

  static String _date(DateTime value) => value.toIso8601String().substring(0, 10);
  static const _statuses = ['not_started', 'in_progress', 'ready_for_review', 'filed', 'paid', 'closed'];
}

class _FilingData {
  const _FilingData({required this.clients, required this.catalogue, required this.clientObligations, required this.periods, required this.members});
  final List<Map<String, dynamic>> clients, catalogue, clientObligations, periods, members;
}

class _FilingDraft {
  const _FilingDraft({required this.clientId, required this.clientObligationId, required this.start, required this.end, required this.due, required this.assigneeId, required this.reviewerId, required this.notes});
  final String clientId, clientObligationId;
  final DateTime start, end;
  final DateTime? due;
  final String? assigneeId, reviewerId;
  final String notes;
}

class _FilingDialog extends StatefulWidget {
  const _FilingDialog({required this.locale, required this.data});
  final String locale;
  final _FilingData data;
  @override
  State<_FilingDialog> createState() => _FilingDialogState();
}

class _FilingDialogState extends State<_FilingDialog> {
  late String _clientId = widget.data.clients.first['id'] as String;
  String? _obligationId, _assigneeId, _reviewerId, _due;
  DateTime _start = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _end = DateTime.now();
  final _notes = TextEditingController();
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  List<Map<String, dynamic>> get _links => widget.data.clientObligations.where((x) => x['client_id'] == _clientId).toList();

  @override
  void initState() {
    super.initState();
    if (_links.isNotEmpty) _obligationId = _links.first['id'] as String;
  }

  @override
  void dispose() { _notes.dispose(); super.dispose(); }

  Future<DateTime?> _pick(DateTime initial) => showDatePicker(context: context, initialDate: initial, firstDate: DateTime(2000), lastDate: DateTime(2100));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('إنشاء فترة إقرار', 'Create filing period')),
    content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      DropdownButtonFormField<String>(
        initialValue: _clientId,
        decoration: InputDecoration(labelText: tr('العميل', 'Client')),
        items: widget.data.clients.map((x) => DropdownMenuItem(value: x['id'] as String, child: Text(x['display_name'] as String))).toList(),
        onChanged: (v) => setState(() { _clientId = v!; _obligationId = _links.isEmpty ? null : _links.first['id'] as String; }),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _links.any((x) => x['id'] == _obligationId) ? _obligationId : null,
        decoration: InputDecoration(labelText: tr('الالتزام الضريبي', 'Tax obligation')),
        items: _links.map((x) {
          final matches = widget.data.catalogue.where((o) => o['id'] == x['obligation_id']);
          final item = matches.isEmpty ? null : matches.first;
          final label = item == null ? '—' : (ar ? item['name_ar'] : item['name_en']) as String;
          return DropdownMenuItem(value: x['id'] as String, child: Text(label));
        }).toList(),
        onChanged: (v) => setState(() => _obligationId = v),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, children: [
        OutlinedButton(onPressed: () async { final d = await _pick(_start); if (d != null) setState(() => _start = d); }, child: Text('${tr('بداية الفترة', 'Period start')}: ${_date(_start)}')),
        OutlinedButton(onPressed: () async { final d = await _pick(_end); if (d != null) setState(() => _end = d); }, child: Text('${tr('نهاية الفترة', 'Period end')}: ${_date(_end)}')),
        OutlinedButton(onPressed: () async { final d = await _pick(DateTime.now()); if (d != null) setState(() => _due = _date(d)); }, child: Text('${tr('الاستحقاق', 'Due')}: ${_due ?? tr('غير محدد', 'Not set')}')),
      ]),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _assigneeId,
        decoration: InputDecoration(labelText: tr('المحاسب المسؤول', 'Assigned accountant')),
        items: [DropdownMenuItem<String>(value: null, child: Text(tr('غير محدد', 'Unassigned'))), ...widget.data.members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '') as String)))],
        onChanged: (v) => setState(() => _assigneeId = v),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _reviewerId,
        decoration: InputDecoration(labelText: tr('المراجع', 'Reviewer')),
        items: [DropdownMenuItem<String>(value: null, child: Text(tr('غير محدد', 'Unassigned'))), ...widget.data.members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '') as String)))],
        onChanged: (v) => setState(() => _reviewerId = v),
      ),
      TextField(controller: _notes, decoration: InputDecoration(labelText: tr('ملاحظات', 'Notes'))),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(
        onPressed: _obligationId == null || _end.isBefore(_start) ? null : () => Navigator.pop(context, _FilingDraft(clientId: _clientId, clientObligationId: _obligationId!, start: _start, end: _end, due: _due == null ? null : DateTime.parse(_due!), assigneeId: _assigneeId, reviewerId: _reviewerId, notes: _notes.text)),
        child: Text(tr('حفظ الفترة', 'Save period')),
      ),
    ],
  );

  String _date(DateTime value) => value.toIso8601String().substring(0, 10);
}
