import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CorporateCasesPanel extends StatefulWidget {
  const CorporateCasesPanel({
    required this.locale,
    required this.firmId,
    required this.membershipId,
    required this.canManage,
    required this.clientsFuture,
    required this.membersFuture,
    super.key,
  });

  final String locale;
  final String firmId;
  final String membershipId;
  final bool canManage;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;

  @override
  State<CorporateCasesPanel> createState() => _CorporateCasesPanelState();
}

class _CorporateCasesPanelState extends State<CorporateCasesPanel> {
  late Future<List<Map<String, dynamic>>> _casesFuture;
  final _db = Supabase.instance.client.schema('taxos_prototype');
  String _statusFilter = 'all';

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  static const _statuses = [
    'intake',
    'documents_pending',
    'under_preparation',
    'under_review',
    'ready_to_submit',
    'submitted',
    'authority_follow_up',
    'approved',
    'rejected',
    'closed',
    'on_hold',
  ];

  static const _types = [
    'incorporation',
    'name_change',
    'address_change',
    'activity_change',
    'capital_change',
    'ownership_change',
    'manager_change',
    'articles_amendment',
    'branch_opening',
    'branch_closure',
    'merger',
    'transformation',
    'liquidation',
    'renewal',
    'other',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _casesFuture = _db
        .from('corporate_change_cases')
        .select('id, client_id, case_number, change_type, legal_form, status, authority_name, assigned_to_membership_id, reviewer_membership_id, submitted_at, authority_reference, decision_date, next_follow_up_date, notes, created_at')
        .eq('firm_id', widget.firmId)
        .order('next_follow_up_date', ascending: true, nullsFirst: false)
        .order('created_at', ascending: false);
  }

  Future<void> _refresh() async {
    setState(_load);
    await _casesFuture;
  }

  String _statusLabel(String value) {
    const arLabels = {
      'intake': 'استلام الطلب',
      'documents_pending': 'مستندات ناقصة',
      'under_preparation': 'قيد التجهيز',
      'under_review': 'قيد المراجعة',
      'ready_to_submit': 'جاهز للتقديم',
      'submitted': 'تم التقديم',
      'authority_follow_up': 'متابعة الجهة',
      'approved': 'تمت الموافقة',
      'rejected': 'مرفوض',
      'closed': 'مغلق',
      'on_hold': 'معلق',
    };
    const enLabels = {
      'intake': 'Intake',
      'documents_pending': 'Documents pending',
      'under_preparation': 'In preparation',
      'under_review': 'Under review',
      'ready_to_submit': 'Ready to submit',
      'submitted': 'Submitted',
      'authority_follow_up': 'Authority follow-up',
      'approved': 'Approved',
      'rejected': 'Rejected',
      'closed': 'Closed',
      'on_hold': 'On hold',
    };
    return (ar ? arLabels : enLabels)[value] ?? value;
  }

  String _typeLabel(String value) {
    const arLabels = {
      'incorporation': 'تأسيس شركة',
      'name_change': 'تغيير الاسم',
      'address_change': 'تغيير العنوان',
      'activity_change': 'تعديل النشاط',
      'capital_change': 'تعديل رأس المال',
      'ownership_change': 'تغيير الشركاء / الملكية',
      'manager_change': 'تغيير المدير',
      'articles_amendment': 'تعديل عقد التأسيس',
      'branch_opening': 'فتح فرع',
      'branch_closure': 'غلق فرع',
      'merger': 'اندماج',
      'transformation': 'تغيير الشكل القانوني',
      'liquidation': 'تصفية',
      'renewal': 'تجديد',
      'other': 'أخرى',
    };
    const enLabels = {
      'incorporation': 'Incorporation',
      'name_change': 'Name change',
      'address_change': 'Address change',
      'activity_change': 'Activity change',
      'capital_change': 'Capital change',
      'ownership_change': 'Ownership change',
      'manager_change': 'Manager change',
      'articles_amendment': 'Articles amendment',
      'branch_opening': 'Branch opening',
      'branch_closure': 'Branch closure',
      'merger': 'Merger',
      'transformation': 'Legal-form transformation',
      'liquidation': 'Liquidation',
      'renewal': 'Renewal',
      'other': 'Other',
    };
    return (ar ? arLabels : enLabels)[value] ?? value;
  }

  Future<void> _createCase() async {
    final clients = await widget.clientsFuture;
    final members = await widget.membersFuture;
    if (!mounted) return;
    if (clients.isEmpty) {
      _message(tr('أضف عميلاً أولاً قبل فتح ملف شركة.', 'Add a client before opening a corporate case.'), error: true);
      return;
    }
    final draft = await showDialog<_CorporateCaseDraft>(
      context: context,
      builder: (_) => _CorporateCaseDialog(
        locale: widget.locale,
        clients: clients,
        members: members,
        currentMembershipId: widget.membershipId,
        types: _types,
      ),
    );
    if (draft == null) return;
    try {
      await _db.from('corporate_change_cases').insert({
        'firm_id': widget.firmId,
        'client_id': draft.clientId,
        'case_number': draft.caseNumber,
        'change_type': draft.changeType,
        'legal_form': _nullIfEmpty(draft.legalForm),
        'status': draft.status,
        'authority_name': _nullIfEmpty(draft.authorityName),
        'assigned_to_membership_id': draft.assigneeId,
        'reviewer_membership_id': draft.reviewerId,
        'next_follow_up_date': draft.followUpDate?.toIso8601String().split('T').first,
        'notes': _nullIfEmpty(draft.notes),
        'created_by_membership_id': widget.membershipId,
      });
      await _refresh();
      if (mounted) _message(tr('تم فتح ملف الشركة.', 'Corporate case created.'));
    } catch (e) {
      if (mounted) _message(e.toString(), error: true);
    }
  }

  Future<void> _changeStatus(Map<String, dynamic> item) async {
    final next = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('تحديث حالة الملف', 'Update case status')),
        content: DropdownButtonFormField<String>(
          initialValue: item['status'] as String,
          decoration: InputDecoration(labelText: tr('الحالة', 'Status')),
          items: [for (final status in _statuses) DropdownMenuItem(value: status, child: Text(_statusLabel(status)))],
          onChanged: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
        ],
      ),
    );
    if (next == null || next == item['status']) return;
    try {
      final updates = <String, dynamic>{'status': next};
      if (next == 'submitted') updates['submitted_at'] = DateTime.now().toUtc().toIso8601String();
      if (next == 'approved') updates['decision_date'] = DateTime.now().toIso8601String().split('T').first;
      await _db.from('corporate_change_cases').update(updates).eq('firm_id', widget.firmId).eq('id', item['id']);
      await _refresh();
    } catch (e) {
      if (mounted) _message(e.toString(), error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value), backgroundColor: error ? Theme.of(context).colorScheme.error : null));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _casesFuture,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return Center(child: Text(snapshot.error.toString()));
      final clientsFuture = widget.clientsFuture;
      final rows = snapshot.data ?? [];
      return FutureBuilder<List<Map<String, dynamic>>>(
        future: clientsFuture,
        builder: (context, clientsSnapshot) {
          final clients = clientsSnapshot.data ?? [];
          final clientNames = {for (final client in clients) client['id']: client['display_name']};
          final visible = rows.where((row) => _statusFilter == 'all' || row['status'] == _statusFilter).toList();
          final today = DateTime.now().toIso8601String().split('T').first;
          final due = rows.where((row) => row['next_follow_up_date'] != null && row['next_follow_up_date'].toString().compareTo(today) <= 0 && !{'approved','rejected','closed'}.contains(row['status'])).length;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('ملفات تأسيس وتعديل الشركات', 'Corporate formation & change cases'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(tr('متابعة كل ملف من استلام المستندات حتى قرار الجهة.', 'Track each case from document intake through the authority decision.')),
                    ])),
                    IconButton(tooltip: tr('تحديث', 'Refresh'), onPressed: _refresh, icon: const Icon(Icons.refresh)),
                    if (widget.canManage) FilledButton.icon(onPressed: _createCase, icon: const Icon(Icons.add), label: Text(tr('ملف جديد', 'New case'))),
                  ]),
                  const SizedBox(height: 16),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    _SummaryChip(label: tr('إجمالي الملفات', 'Total cases'), value: rows.length),
                    _SummaryChip(label: tr('متابعة مستحقة', 'Follow-ups due'), value: due),
                    _SummaryChip(label: tr('قيد التنفيذ', 'Active'), value: rows.where((r) => !{'approved','rejected','closed'}.contains(r['status'])).length),
                  ]),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: _statusFilter,
                    decoration: InputDecoration(labelText: tr('تصفية بالحالة', 'Filter by status'), border: const OutlineInputBorder()),
                    items: [DropdownMenuItem(value: 'all', child: Text(tr('كل الحالات', 'All statuses'))), for (final status in _statuses) DropdownMenuItem(value: status, child: Text(_statusLabel(status)))],
                    onChanged: (value) => setState(() => _statusFilter = value ?? 'all'),
                  ),
                  const SizedBox(height: 12),
                  if (visible.isEmpty)
                    Card(child: Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('لا توجد ملفات مطابقة. ابدأ بفتح ملف جديد.', 'No matching cases. Create the first case to get started.')))))
                  else
                    ...visible.map((item) {
                      final followUp = item['next_follow_up_date']?.toString();
                      final isDue = followUp != null && followUp.compareTo(today) <= 0 && !{'approved','rejected','closed'}.contains(item['status']);
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text('${item['case_number']} • ${clientNames[item['client_id']] ?? tr('عميل غير متاح', 'Client unavailable')}', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                              Chip(label: Text(_statusLabel(item['status'] as String))),
                              if (widget.canManage) IconButton(tooltip: tr('تحديث الحالة', 'Update status'), onPressed: () => _changeStatus(item), icon: const Icon(Icons.edit_outlined)),
                            ]),
                            const SizedBox(height: 5),
                            Text(_typeLabel(item['change_type'] as String)),
                            if (item['authority_name'] != null) Text('${tr('الجهة: ', 'Authority: ')}${item['authority_name']}'),
                            if (item['authority_reference'] != null) Text('${tr('رقم الجهة: ', 'Authority ref: ')}${item['authority_reference']}'),
                            if (followUp != null) Row(children: [
                              Icon(Icons.event_available_outlined, size: 17, color: isDue ? Theme.of(context).colorScheme.error : null),
                              const SizedBox(width: 5),
                              Text('${tr('المتابعة التالية: ', 'Next follow-up: ')}$followUp', style: TextStyle(color: isDue ? Theme.of(context).colorScheme.error : null, fontWeight: isDue ? FontWeight.w700 : null)),
                            ]),
                            if ((item['notes'] as String?)?.isNotEmpty == true) Text(item['notes'] as String),
                          ]),
                        ),
                      );
                    }),
                ]),
              ),
            ),
          );
        },
      );
    },
  );
}

String? _nullIfEmpty(String value) => value.trim().isEmpty ? null : value.trim();

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({required this.label, required this.value});
  final String label;
  final int value;
  @override
  Widget build(BuildContext context) => Chip(avatar: const Icon(Icons.analytics_outlined, size: 17), label: Text('$label: $value'));
}

class _CorporateCaseDraft {
  const _CorporateCaseDraft({required this.clientId, required this.caseNumber, required this.changeType, required this.status, required this.authorityName, required this.legalForm, required this.assigneeId, required this.reviewerId, required this.followUpDate, required this.notes});
  final String clientId, caseNumber, changeType, status, authorityName, legalForm, notes;
  final String? assigneeId, reviewerId;
  final DateTime? followUpDate;
}

class _CorporateCaseDialog extends StatefulWidget {
  const _CorporateCaseDialog({required this.locale, required this.clients, required this.members, required this.currentMembershipId, required this.types});
  final String locale;
  final List<Map<String, dynamic>> clients, members;
  final String currentMembershipId;
  final List<String> types;
  @override
  State<_CorporateCaseDialog> createState() => _CorporateCaseDialogState();
}

class _CorporateCaseDialogState extends State<_CorporateCaseDialog> {
  final _formKey = GlobalKey<FormState>();
  final _number = TextEditingController();
  final _authority = TextEditingController();
  final _legalForm = TextEditingController();
  final _notes = TextEditingController();
  late String _clientId = widget.clients.first['id'] as String;
  String _type = 'incorporation';
  String _status = 'intake';
  String? _assignee;
  String? _reviewer;
  DateTime? _followUp;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    _assignee = widget.currentMembershipId;
  }

  @override
  void dispose() {
    _number.dispose();
    _authority.dispose();
    _legalForm.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('فتح ملف شركة', 'Open corporate case')),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(child: Form(
        key: _formKey,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(initialValue: _clientId, decoration: InputDecoration(labelText: tr('العميل', 'Client')), items: [for (final c in widget.clients) DropdownMenuItem(value: c['id'] as String, child: Text(c['display_name'].toString()))], onChanged: (v) => setState(() => _clientId = v!)),
          TextFormField(controller: _number, decoration: InputDecoration(labelText: tr('رقم الملف', 'Case number')), validator: (v) => v == null || v.trim().isEmpty ? tr('مطلوب', 'Required') : null),
          DropdownButtonFormField<String>(initialValue: _type, decoration: InputDecoration(labelText: tr('نوع الإجراء', 'Change type')), items: [for (final t in widget.types) DropdownMenuItem(value: t, child: Text(t.replaceAll('_', ' ')))], onChanged: (v) => setState(() => _type = v!)),
          DropdownButtonFormField<String>(initialValue: _status, decoration: InputDecoration(labelText: tr('الحالة', 'Status')), items: [for (final s in _CorporateCasesPanelState._statuses) DropdownMenuItem(value: s, child: Text(s.replaceAll('_', ' ')))], onChanged: (v) => setState(() => _status = v!)),
          TextFormField(controller: _legalForm, decoration: InputDecoration(labelText: tr('الشكل القانوني', 'Legal form'))),
          TextFormField(controller: _authority, decoration: InputDecoration(labelText: tr('الجهة المختصة', 'Authority'))),
          DropdownButtonFormField<String>(initialValue: _assignee, decoration: InputDecoration(labelText: tr('المسؤول', 'Assignee')), items: [for (final m in widget.members) DropdownMenuItem(value: m['membership_id'] as String, child: Text(m['display_name']?.toString() ?? ''))], onChanged: (v) => setState(() => _assignee = v)),
          DropdownButtonFormField<String>(initialValue: _reviewer, decoration: InputDecoration(labelText: tr('المراجع', 'Reviewer')), items: [DropdownMenuItem(value: null, child: Text(tr('بدون مراجع', 'No reviewer'))), for (final m in widget.members) DropdownMenuItem(value: m['membership_id'] as String, child: Text(m['display_name']?.toString() ?? ''))], onChanged: (v) => setState(() => _reviewer = v)),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(onPressed: () async { final picked = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100)); if (picked != null) setState(() => _followUp = picked); }, icon: const Icon(Icons.calendar_today), label: Text(_followUp == null ? tr('تحديد موعد متابعة', 'Set follow-up date') : _followUp!.toIso8601String().split('T').first))),
          TextFormField(controller: _notes, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: tr('ملاحظات', 'Notes'))),
        ]),
      )),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: () { if (_formKey.currentState!.validate()) Navigator.pop(context, _CorporateCaseDraft(clientId: _clientId, caseNumber: _number.text.trim(), changeType: _type, status: _status, authorityName: _authority.text.trim(), legalForm: _legalForm.text.trim(), assigneeId: _assignee, reviewerId: _reviewer, followUpDate: _followUp, notes: _notes.text.trim())); }, child: Text(tr('حفظ الملف', 'Save case'))),
    ],
  );
}
