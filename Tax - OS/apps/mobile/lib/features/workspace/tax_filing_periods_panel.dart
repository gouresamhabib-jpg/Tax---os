import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class TaxFilingPeriodsPanel extends StatefulWidget {
  const TaxFilingPeriodsPanel({
    required this.locale,
    required this.firmId,
    required this.membershipId,
    required this.canManage,
    required this.onOpenTasks,
    required this.onOpenClients,
    required this.onRefreshWorkspace,
    required this.filterClientId,
    required this.filterPeriodId,
    required this.onClearFilters,
    super.key,
  });

  final String locale;
  final String firmId;
  final String membershipId;
  final bool canManage;
  final VoidCallback onOpenTasks;
  final VoidCallback onOpenClients;
  final VoidCallback onRefreshWorkspace;
  final String? filterClientId;
  final String? filterPeriodId;
  final VoidCallback onClearFilters;

  @override
  State<TaxFilingPeriodsPanel> createState() => _TaxFilingPeriodsPanelState();
}

class _TaxFilingPeriodsPanelState extends State<TaxFilingPeriodsPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<_FilingData> _future;
  String _viewFilter = 'all';
  final Set<String> _selectedPeriodIds = <String>{};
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
        .select('id, display_name, archived_at')
        .eq('firm_id', widget.firmId)
        .order('display_name');
    final catalogue = await _db
        .from('tax_obligation_catalog')
        .select('id, name_ar, name_en, frequency')
        .eq('is_active', true)
        .order('name_ar');
    final clientObligations = await _db
        .from('client_tax_obligations')
        .select('id, client_id, obligation_id, is_active')
        .eq('firm_id', widget.firmId);
    final periods = await _db
        .from('tax_filing_periods')
        .select('id, client_id, client_tax_obligation_id, period_start, period_end, due_date, status, assignee_membership_id, reviewer_membership_id, notes')
        .eq('firm_id', widget.firmId)
        .order('due_date');
    final members = await _db.rpc(
      'list_firm_members',
      params: {'p_firm_id': widget.firmId},
    );
    final workItems = await _db
        .from('work_items')
        .select('id, title, status, assignee_membership_id, tax_filing_period_id')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null);
    return _FilingData(
      clients: List<Map<String, dynamic>>.from(clients),
      catalogue: List<Map<String, dynamic>>.from(catalogue),
      clientObligations: List<Map<String, dynamic>>.from(clientObligations),
      periods: List<Map<String, dynamic>>.from(periods),
      members: List<Map<String, dynamic>>.from(members as List),
      workItems: List<Map<String, dynamic>>.from(workItems),
    );
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  Future<void> _create(_FilingData data) async {
    if (data.clients.where((c) => c['archived_at'] == null).isEmpty || data.clientObligations.where((o) => o['is_active'] == true).isEmpty || data.members.isEmpty) {
      _message(tr('يجب ربط التزام بعميل وإضافة أعضاء للمكتب أولًا.', 'Assign an obligation to a client and add office members first.'), error: true);
      return;
    }
    final draft = await showDialog<_FilingDraft>(
      context: context,
      builder: (_) => _FilingDialog(locale: widget.locale, data: data, currentMembershipId: widget.membershipId),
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
      widget.onRefreshWorkspace();
      _message(tr('تم إنشاء فترة الإقرار والمهمة المرتبطة بها.', 'Filing period and linked task created.'));
    } on PostgrestException catch (e) {
      _message(e.code == '23505' ? tr('هذه الفترة مسجلة بالفعل لهذا الالتزام.', 'This filing period already exists for this obligation.') : e.message, error: true);
    }
  }

  Future<void> _createBulk(_FilingData data) async {
    if (!widget.canManage) return;
    final eligible = data.clientObligations.where((x) => x['is_active'] == true).toList();
    if (eligible.isEmpty || data.members.isEmpty) {
      _message(tr('لا توجد التزامات نشطة أو أعضاء بالمكتب.', 'No active client obligations or office members.'), error: true);
      return;
    }
    final draft = await showDialog<_BulkFilingDraft>(
      context: context,
      builder: (_) => _BulkFilingDialog(
        locale: widget.locale,
        catalogue: data.catalogue,
        clientObligations: eligible,
        members: data.members,
        periods: data.periods,
        workItems: data.workItems,
        currentMembershipId: widget.membershipId,
      ),
    );
    if (draft == null) return;
    final links = eligible.where((x) => x['obligation_id'] == draft.obligationId).toList();
    if (links.isEmpty) {
      _message(tr('لا يوجد عملاء مرتبطون بهذا الالتزام.', 'No clients are assigned to this obligation.'), error: true);
      return;
    }
    final frequency = data.catalogue.firstWhere((x) => x['id'] == draft.obligationId)['frequency'] as String;
    final periodCount = switch (frequency) {
      'monthly' => 12,
      'quarterly' => 4,
      'annual' => 1,
      _ => 0,
    };
    if (periodCount == 0) {
      _message(tr('دورية الالتزام غير مدعومة للإنشاء الجماعي.', 'This obligation frequency is not supported for bulk creation.'), error: true);
      return;
    }
    final existing = data.periods.map((p) =>
      '${p['client_tax_obligation_id']}|${p['period_start']}|${p['period_end']}',
    ).toSet();
    final rows = <Map<String, dynamic>>[];
    final workload = <String, int>{
      for (final member in data.members)
        member['membership_id'] as String:
          data.periods.where((period) =>
            period['assignee_membership_id'] == member['membership_id'] &&
            !{'filed', 'paid', 'closed'}.contains(period['status'])
          ).length +
          data.workItems.where((task) =>
            task['assignee_membership_id'] == member['membership_id'] &&
            task['tax_filing_period_id'] == null &&
            !{'completed', 'cancelled'}.contains(task['status'])
          ).length,
    };
    final eligibleAssignees = data.members.where((member) =>
      member['membership_id'] != draft.reviewerId
    ).toList();
    if (draft.autoDistribute && eligibleAssignees.isEmpty) {
      _message(tr('لا يوجد محاسب متاح للتوزيع بعد استبعاد المراجع.', 'No eligible accountant remains after excluding the reviewer.'), error: true);
      return;
    }
    var skipped = 0;
    for (final link in links) {
      for (var i = 0; i < periodCount; i++) {
        final start = switch (frequency) {
          'monthly' => DateTime(draft.year, i + 1, 1),
          'quarterly' => DateTime(draft.year, i * 3 + 1, 1),
          _ => DateTime(draft.year, 1, 1),
        };
        final end = switch (frequency) {
          'monthly' => DateTime(draft.year, i + 2, 0),
          'quarterly' => DateTime(draft.year, i * 3 + 4, 0),
          _ => DateTime(draft.year, 12, 31),
        };
        final key = '${link['id']}|${_date(start)}|${_date(end)}';
        if (existing.contains(key)) {
          skipped++;
          continue;
        }
        var assigneeId = draft.assigneeId;
        if (draft.autoDistribute) {
          eligibleAssignees.sort((a, b) =>
            (workload[a['membership_id']] ?? 0).compareTo(workload[b['membership_id']] ?? 0)
          );
          assigneeId = eligibleAssignees.first['membership_id'] as String;
          workload[assigneeId] = (workload[assigneeId] ?? 0) + 1;
        }
        rows.add({
          'firm_id': widget.firmId,
          'client_id': link['client_id'],
          'client_tax_obligation_id': link['id'],
          'period_start': _date(start),
          'period_end': _date(end),
          'due_date': null,
          'assignee_membership_id': assigneeId,
          'reviewer_membership_id': draft.reviewerId,
          'notes': draft.notes.trim().isEmpty ? null : draft.notes.trim(),
          'created_by_membership_id': widget.membershipId,
          'updated_by_membership_id': widget.membershipId,
        });
        existing.add(key);
      }
    }
    if (rows.isEmpty) {
      _message(tr('كل الفترات المحددة موجودة بالفعل. لم يتم إنشاء سجلات جديدة.', 'All selected periods already exist. Nothing new was created.'));
      return;
    }
    try {
      for (var offset = 0; offset < rows.length; offset += 100) {
        final end = (offset + 100 < rows.length) ? offset + 100 : rows.length;
        await _db.from('tax_filing_periods').insert(rows.sublist(offset, end));
      }
      await _refresh();
      widget.onRefreshWorkspace();
      _message(tr(
        draft.autoDistribute
          ? 'تم إنشاء ${rows.length} فترة وتوزيعها تلقائيًا حسب إجمالي الإقرارات والمهام المفتوحة لكل محاسب. تم تخطي ${skipped} فترة موجودة.'
          : 'تم إنشاء ${rows.length} فترة إقرار. تم تخطي ${skipped} فترة موجودة مسبقًا.',
        draft.autoDistribute
          ? 'Created ${rows.length} periods and automatically balanced assignments by each accountant total open filings and tasks. Skipped ${skipped} existing periods.'
          : 'Created ${rows.length} filing periods; skipped ${skipped} existing periods.'
      ));
    } on PostgrestException catch (e) {
      _message(e.code == '23505'
        ? tr('حدث تعارض بسبب وجود فترة مكررة. حدّث القائمة وحاول مرة أخرى.', 'A duplicate period was detected. Refresh and try again.')
        : e.message, error: true);
      await _refresh();
    }
  }

  Future<void> _bulkAssign(_FilingData data) async {
    if (!widget.canManage || _selectedPeriodIds.isEmpty) return;
    final selectedIds = _selectedPeriodIds.toList();
    final draft = await showDialog<_BulkAssignmentDraft>(
      context: context,
      builder: (_) => _BulkAssignmentDialog(
        locale: widget.locale,
        members: data.members,
        currentMembershipId: widget.membershipId,
      ),
    );
    if (draft == null) return;
    try {
      final changes = <String, dynamic>{
        'assignee_membership_id': draft.assigneeId,
        'reviewer_membership_id': draft.reviewerId,
        'updated_by_membership_id': widget.membershipId,
      };
      if (draft.updateDueDate && draft.dueDate != null) {
        changes['due_date'] = _date(draft.dueDate!);
      }
      await _db.from('tax_filing_periods').update(changes)
          .eq('firm_id', widget.firmId).inFilter('id', selectedIds);
      setState(() => _selectedPeriodIds.clear());
      await _refresh();
      widget.onRefreshWorkspace();
      _message(tr('تم تحديث تكليف ${selectedIds.length} فترة إقرار.', 'Updated assignments for ${selectedIds.length} filing periods.'));
    } on PostgrestException catch (e) {
      _message(e.message, error: true);
    }
  }

  Future<void> _changeStatus(String id, String status) async {
    try {
      final update = <String, dynamic>{'status': status, 'updated_by_membership_id': widget.membershipId};
      if (status == 'filed') update['filed_at'] = DateTime.now().toUtc().toIso8601String();
      if (status == 'paid') update['paid_at'] = DateTime.now().toUtc().toIso8601String();
      await _db.from('tax_filing_periods').update(update).eq('firm_id', widget.firmId).eq('id', id);
      await _refresh();
      widget.onRefreshWorkspace();
    } on PostgrestException catch (e) {
      _message(e.message, error: true);
    }
  }

  Future<void> _editAssignment(Map<String, dynamic> period, _FilingData data) async {
    final draft = await showDialog<_FilingAssignmentDraft>(
      context: context,
      builder: (_) => _FilingAssignmentDialog(
        locale: widget.locale,
        members: data.members,
        period: period,
      ),
    );
    if (draft == null) return;
    try {
      await _db.from('tax_filing_periods').update({
        'assignee_membership_id': draft.assigneeId,
        'reviewer_membership_id': draft.reviewerId,
        'due_date': draft.dueDate,
        'notes': draft.notes.trim().isEmpty ? null : draft.notes.trim(),
        'updated_by_membership_id': widget.membershipId,
      }).eq('firm_id', widget.firmId).eq('id', period['id']);
      await _refresh();
      widget.onRefreshWorkspace();
      _message(tr('تم تحديث المسؤول والمراجع وموعد الاستحقاق.', 'Assignment, reviewer and due date updated.'));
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
      final tasks = {for (final x in data.workItems.where((x) => x['tax_filing_period_id'] != null)) x['tax_filing_period_id'] as String: x};
      final allRows = data.periods.where((p) =>
        clients.containsKey(p['client_id']) &&
        links.containsKey(p['client_tax_obligation_id']) &&
        (widget.filterClientId == null || p['client_id'] == widget.filterClientId) &&
        (widget.filterPeriodId == null || p['id'] == widget.filterPeriodId)
      ).toList();
      final today = DateTime.now();
      final todayDate = DateTime(today.year, today.month, today.day);
      bool isOpen(Map<String, dynamic> p) => !{'filed', 'paid', 'closed'}.contains(p['status']);
      bool isOverdue(Map<String, dynamic> p) {
        final due = DateTime.tryParse(p['due_date']?.toString() ?? '');
        return isOpen(p) && due != null && DateTime(due.year, due.month, due.day).isBefore(todayDate);
      }
      bool isDueSoon(Map<String, dynamic> p) {
        final due = DateTime.tryParse(p['due_date']?.toString() ?? '');
        if (!isOpen(p) || due == null) return false;
        final day = DateTime(due.year, due.month, due.day);
        return !day.isBefore(todayDate) && !day.isAfter(todayDate.add(const Duration(days: 7)));
      }
      final overdueCount = allRows.where(isOverdue).length;
      final dueSoonCount = allRows.where(isDueSoon).length;
      final unassignedCount = allRows.where((p) => isOpen(p) && p['assignee_membership_id'] == null).length;
      final noDueDateCount = allRows.where((p) => isOpen(p) && p['due_date'] == null).length;
      final rows = allRows.where((p) => widget.filterPeriodId != null
        ? true
        : switch (_viewFilter) {
            'overdue' => isOverdue(p),
            'due_soon' => isDueSoon(p),
            'unassigned' => isOpen(p) && p['assignee_membership_id'] == null,
            'no_due_date' => isOpen(p) && p['due_date'] == null,
            'open' => isOpen(p),
            _ => true,
          }
      ).toList();
      final counts = {for (final s in _statuses) s: allRows.where((x) => x['status'] == s).length};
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
              if (widget.filterClientId != null || widget.filterPeriodId != null)
                TextButton.icon(onPressed: widget.onClearFilters, icon: const Icon(Icons.clear, size: 16), label: Text(tr('عرض الكل', 'Show all'))),
              if (widget.canManage && _selectedPeriodIds.isNotEmpty)
                OutlinedButton.icon(onPressed: () => _bulkAssign(data), icon: const Icon(Icons.group_add_outlined), label: Text(tr('توزيع المحدد (${_selectedPeriodIds.length})', 'Assign selected (${_selectedPeriodIds.length})'))),
              if (widget.canManage) ...[
                OutlinedButton.icon(onPressed: () => _createBulk(data), icon: const Icon(Icons.playlist_add), label: Text(tr('إنشاء جماعي', 'Bulk create'))),
                const SizedBox(width: 8),
                FilledButton.icon(onPressed: () => _create(data), icon: const Icon(Icons.add), label: Text(tr('فترة إقرار جديدة', 'New filing period'))),
              ],
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in _statuses) Chip(label: Text('${_statusLabel(s)}: ${counts[s]}')),
              Chip(avatar: const Icon(Icons.warning_amber_rounded, size: 16), label: Text('${tr('متأخرة', 'Overdue')}: $overdueCount')),
              Chip(avatar: const Icon(Icons.upcoming_outlined, size: 16), label: Text('${tr('خلال 7 أيام', 'Due in 7 days')}: $dueSoonCount')),
              Chip(avatar: const Icon(Icons.person_off_outlined, size: 16), label: Text('${tr('دون مسؤول', 'Unassigned')}: $unassignedCount')),
              Chip(avatar: const Icon(Icons.event_busy_outlined, size: 16), label: Text('${tr('دون موعد', 'No due date')}: $noDueDateCount')),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final filter in const ['all', 'open', 'overdue', 'due_soon', 'unassigned', 'no_due_date'])
                FilterChip(
                  selected: _viewFilter == filter,
                  label: Text(switch (filter) {
                    'open' => tr('المفتوحة', 'Open'),
                    'overdue' => tr('المتأخرة', 'Overdue'),
                    'due_soon' => tr('تستحق خلال 7 أيام', 'Due in 7 days'),
                    'unassigned' => tr('دون مسؤول', 'Unassigned'),
                    'no_due_date' => tr('دون موعد استحقاق', 'No due date'),
                    _ => tr('الكل', 'All'),
                  }),
                  onSelected: (_) => setState(() => _viewFilter = filter),
                ),
            ]),
            const SizedBox(height: 16),
            if (rows.isEmpty)
              Card(child: Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(
                allRows.isEmpty
                    ? tr('لا توجد فترات إقرار بعد. أنشئ فترة جديدة لالتزام مربوط بأحد العملاء.', 'No filing periods yet. Create a period for an obligation assigned to a client.')
                    : tr('لا توجد نتائج لهذا الفلتر.', 'No filing periods match this filter.'),
                textAlign: TextAlign.center,
              ))))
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
                    final linkedTask = tasks[row['id'] as String];
                    return ListTile(
                      isThreeLine: true,
                      onTap: widget.onOpenTasks,
                      leading: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (widget.canManage && isOpen(row))
                          Checkbox(
                            value: _selectedPeriodIds.contains(row['id']),
                            onChanged: (checked) => setState(() {
                              if (checked == true) {
                                _selectedPeriodIds.add(row['id'] as String);
                              } else {
                                _selectedPeriodIds.remove(row['id'] as String);
                              }
                            }),
                          ),
                        CircleAvatar(child: Icon(status == 'filed' || status == 'paid' ? Icons.task_alt : Icons.receipt_long_outlined)),
                      ]),
                      title: Text('${clients[row['client_id']]} — ${obligation == null ? '' : (ar ? obligation['name_ar'] : obligation['name_en'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${row['period_start']} → ${row['period_end']} • ${tr('الاستحقاق', 'Due')}: ${due ?? tr('غير محدد', 'Not set')}\n${tr('المسؤول', 'Assigned')}: $assignee • ${tr('المراجع', 'Reviewer')}: $reviewer'),
                          if (linkedTask != null) Text('${tr('المهمة المرتبطة: ', 'Linked task: ')}${linkedTask['title']}'),
                          Wrap(spacing: 4, children: [
                            TextButton.icon(onPressed: widget.onOpenClients, icon: const Icon(Icons.business_outlined, size: 15), label: Text(tr('العميل', 'Client'))),
                            TextButton.icon(onPressed: linkedTask == null ? null : widget.onOpenTasks, icon: const Icon(Icons.task_alt, size: 15), label: Text(tr('المهمة', 'Task'))),
                            if (widget.canManage)
                              TextButton.icon(onPressed: () => _editAssignment(row, data), icon: const Icon(Icons.edit_outlined, size: 15), label: Text(tr('تعديل التكليف', 'Edit assignment'))),
                          ]),
                        ],
                      ),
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
  const _FilingData({required this.clients, required this.catalogue, required this.clientObligations, required this.periods, required this.members, required this.workItems});
  final List<Map<String, dynamic>> clients, catalogue, clientObligations, periods, members, workItems;
}

class _FilingDraft {
  const _FilingDraft({required this.clientId, required this.clientObligationId, required this.start, required this.end, required this.due, required this.assigneeId, required this.reviewerId, required this.notes});
  final String clientId, clientObligationId;
  final DateTime start, end;
  final DateTime? due;
  final String assigneeId;
  final String? reviewerId;
  final String notes;
}


class _FilingAssignmentDraft {
  const _FilingAssignmentDraft({
    required this.assigneeId,
    required this.reviewerId,
    required this.dueDate,
    required this.notes,
  });
  final String? assigneeId;
  final String? reviewerId;
  final String? dueDate;
  final String notes;
}

class _FilingAssignmentDialog extends StatefulWidget {
  const _FilingAssignmentDialog({
    required this.locale,
    required this.members,
    required this.period,
  });
  final String locale;
  final List<Map<String, dynamic>> members;
  final Map<String, dynamic> period;

  @override
  State<_FilingAssignmentDialog> createState() => _FilingAssignmentDialogState();
}

class _FilingAssignmentDialogState extends State<_FilingAssignmentDialog> {
  late String? _assigneeId = widget.period['assignee_membership_id'] as String?;
  late String? _reviewerId = widget.period['reviewer_membership_id'] as String?;
  late String? _dueDate = widget.period['due_date'] as String?;
  late final TextEditingController _notes = TextEditingController(
    text: widget.period['notes'] as String? ?? '',
  );
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDate() => showDatePicker(
    context: context,
    initialDate: _dueDate == null ? DateTime.now() : DateTime.parse(_dueDate!),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('تعديل تكليف فترة الإقرار', 'Edit filing assignment')),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String?>(
              initialValue: _assigneeId,
              decoration: InputDecoration(labelText: tr('المحاسب المسؤول', 'Assigned accountant')),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('غير محدد', 'Unassigned'))),
                ...widget.members.map((m) => DropdownMenuItem<String?>(
                  value: m['membership_id'] as String,
                  child: Text((m['display_name'] ?? m['email'] ?? '') as String),
                )),
              ],
              onChanged: (v) => setState(() {
                _assigneeId = v;
                if (_reviewerId == _assigneeId) _reviewerId = null;
              }),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _reviewerId,
              decoration: InputDecoration(labelText: tr('المراجع', 'Reviewer')),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('غير محدد', 'Unassigned'))),
                ...widget.members.where((m) => m['membership_id'] != _assigneeId).map((m) => DropdownMenuItem<String?>(
                  value: m['membership_id'] as String,
                  child: Text((m['display_name'] ?? m['email'] ?? '') as String),
                )),
              ],
              onChanged: (v) => setState(() => _reviewerId = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await _pickDate();
                    if (picked != null) setState(() => _dueDate = picked.toIso8601String().substring(0, 10));
                  },
                  icon: const Icon(Icons.event),
                  label: Text('${tr('موعد الاستحقاق', 'Due date')}: ${_dueDate ?? tr('غير محدد', 'Not set')}'),
                )),
                IconButton(
                  tooltip: tr('مسح الموعد', 'Clear due date'),
                  onPressed: _dueDate == null ? null : () => setState(() => _dueDate = null),
                  icon: const Icon(Icons.clear),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: tr('ملاحظات', 'Notes')),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(
        onPressed: () => Navigator.pop(context, _FilingAssignmentDraft(
          assigneeId: _assigneeId,
          reviewerId: _reviewerId,
          dueDate: _dueDate,
          notes: _notes.text,
        )),
        child: Text(tr('حفظ التعديلات', 'Save changes')),
      ),
    ],
  );
}

class _FilingDialog extends StatefulWidget {
  const _FilingDialog({required this.locale, required this.data, required this.currentMembershipId});
  final String locale;
  final _FilingData data;
  final String currentMembershipId;
  @override
  State<_FilingDialog> createState() => _FilingDialogState();
}

class _FilingDialogState extends State<_FilingDialog> {
  List<Map<String, dynamic>> get _activeClients => widget.data.clients.where((client) => client['archived_at'] == null).toList();
  late String _clientId = (_activeClients.firstWhere(
    (client) => widget.data.clientObligations.any((link) => link['client_id'] == client['id'] && link['is_active'] == true),
    orElse: () => _activeClients.first,
  ))['id'] as String;
  String? _obligationId, _reviewerId, _due;
  late String _assigneeId = widget.currentMembershipId;
  DateTime _start = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _end = DateTime.now();
  final _notes = TextEditingController();
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  List<Map<String, dynamic>> get _links => widget.data.clientObligations.where((x) => x['client_id'] == _clientId && x['is_active'] == true).toList();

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
        items: _activeClients.map((x) => DropdownMenuItem(value: x['id'] as String, child: Text(x['display_name'] as String))).toList(),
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
        items: widget.data.members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '') as String))).toList(),
        onChanged: (v) => setState(() { _assigneeId = v!; if (_reviewerId == _assigneeId) _reviewerId = null; }),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String?>(
        initialValue: _reviewerId,
        decoration: InputDecoration(labelText: tr('المراجع', 'Reviewer')),
        items: [DropdownMenuItem<String?>(value: null, child: Text(tr('غير محدد', 'Unassigned'))), ...widget.data.members.where((m) => m['membership_id'] != _assigneeId).map((m) => DropdownMenuItem<String?>(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '') as String)))],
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


class _BulkAssignmentDraft {
  const _BulkAssignmentDraft({
    required this.assigneeId,
    required this.reviewerId,
    required this.updateDueDate,
    required this.dueDate,
  });
  final String assigneeId;
  final String? reviewerId;
  final bool updateDueDate;
  final DateTime? dueDate;
}

class _BulkAssignmentDialog extends StatefulWidget {
  const _BulkAssignmentDialog({
    required this.locale,
    required this.members,
    required this.currentMembershipId,
  });
  final String locale;
  final List<Map<String, dynamic>> members;
  final String currentMembershipId;

  @override
  State<_BulkAssignmentDialog> createState() => _BulkAssignmentDialogState();
}

class _BulkAssignmentDialogState extends State<_BulkAssignmentDialog> {
  late String _assigneeId = widget.members.any((m) => m['membership_id'] == widget.currentMembershipId)
      ? widget.currentMembershipId
      : widget.members.first['membership_id'] as String;
  String? _reviewerId;
  bool _updateDueDate = false;
  DateTime? _dueDate;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  Future<void> _pickDueDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null) setState(() => _dueDate = selected);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('توزيع فترات الإقرار المحددة', 'Assign selected filing periods')),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tr('سيتم تحديث المحاسب المسؤول والمراجع للفترات المحددة فقط.', 'Only the selected periods will have their assignee and reviewer updated.')),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _assigneeId,
            decoration: InputDecoration(labelText: tr('المحاسب المسؤول', 'Assigned accountant')),
            items: widget.members.map((m) => DropdownMenuItem(
              value: m['membership_id'] as String,
              child: Text((m['display_name'] ?? m['email'] ?? '') as String),
            )).toList(),
            onChanged: (v) => setState(() {
              if (v == null) return;
              _assigneeId = v;
              if (_reviewerId == v) _reviewerId = null;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _reviewerId,
            decoration: InputDecoration(labelText: tr('المراجع', 'Reviewer')),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(tr('بدون مراجع', 'No reviewer'))),
              ...widget.members.where((m) => m['membership_id'] != _assigneeId).map((m) => DropdownMenuItem<String?>(
                value: m['membership_id'] as String,
                child: Text((m['display_name'] ?? m['email'] ?? '') as String),
              )),
            ],
            onChanged: (v) => setState(() => _reviewerId = v),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _updateDueDate,
            onChanged: (v) => setState(() {
              _updateDueDate = v == true;
              if (!_updateDueDate) _dueDate = null;
            }),
            title: Text(tr('توحيد موعد الاستحقاق للفترات المحددة', 'Set one due date for selected periods')),
            subtitle: Text(tr('اختياري — لن تتغير المواعيد الحالية إذا لم تفعّل هذا الاختيار.', 'Optional — existing due dates stay unchanged unless enabled.')),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          if (_updateDueDate)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: _pickDueDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(_dueDate == null
                    ? tr('اختيار موعد الاستحقاق', 'Choose due date')
                    : tr('موعد الاستحقاق: ', 'Due date: ') + _dueDate!.toIso8601String().substring(0, 10)),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(
        onPressed: _updateDueDate && _dueDate == null ? null : () => Navigator.pop(context, _BulkAssignmentDraft(
          assigneeId: _assigneeId,
          reviewerId: _reviewerId,
          updateDueDate: _updateDueDate,
          dueDate: _dueDate,
        )),
        child: Text(tr('تأكيد التوزيع', 'Confirm assignment')),
      ),
    ],
  );
}

class _BulkFilingDraft {
  const _BulkFilingDraft({required this.obligationId, required this.year, required this.assigneeId, required this.reviewerId, required this.notes, required this.autoDistribute});
  final String obligationId;
  final int year;
  final String assigneeId;
  final String? reviewerId;
  final String notes;
  final bool autoDistribute;
}

class _BulkFilingDialog extends StatefulWidget {
  const _BulkFilingDialog({required this.locale, required this.catalogue, required this.clientObligations, required this.members, required this.periods, required this.workItems, required this.currentMembershipId});
  final String locale;
  final List<Map<String, dynamic>> catalogue, clientObligations, members, periods, workItems;
  final String currentMembershipId;
  @override
  State<_BulkFilingDialog> createState() => _BulkFilingDialogState();
}

class _BulkFilingDialogState extends State<_BulkFilingDialog> {
  late final _available = widget.catalogue.where((o) => widget.clientObligations.any((l) => l['obligation_id'] == o['id'])).toList();
  late String? _obligationId = _available.isEmpty ? null : _available.first['id'] as String;
  late int _year = DateTime.now().year;
  late String _assigneeId = widget.members.any((m) => m['membership_id'] == widget.currentMembershipId)
      ? widget.currentMembershipId
      : widget.members.first['membership_id'] as String;
  String? _reviewerId;
  bool _autoDistribute = true;
  final _notes = TextEditingController();
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  int _clientCount(String? id) => widget.clientObligations.where((x) => x['obligation_id'] == id).length;
  @override
  void dispose() { _notes.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('إنشاء فترات الإقرارات دفعة واحدة', 'Bulk create filing periods')),
    content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      DropdownButtonFormField<String>(
        initialValue: _obligationId,
        decoration: InputDecoration(labelText: tr('الالتزام الضريبي', 'Tax obligation')),
        items: _available.map((o) => DropdownMenuItem(value: o['id'] as String, child: Text('${ar ? o['name_ar'] : o['name_en']}'))).toList(),
        onChanged: (v) => setState(() => _obligationId = v),
      ),
      const SizedBox(height: 8),
      Align(alignment: AlignmentDirectional.centerStart, child: Text('${tr('عدد العملاء المرتبطين: ', 'Assigned clients: ')}${_clientCount(_obligationId)}')),
      const SizedBox(height: 12),
      DropdownButtonFormField<int>(
        initialValue: _year,
        decoration: InputDecoration(labelText: tr('السنة الضريبية', 'Tax year')),
        items: [for (var y = DateTime.now().year - 3; y <= DateTime.now().year + 2; y++) DropdownMenuItem(value: y, child: Text('$y'))],
        onChanged: (v) => setState(() { if (v != null) _year = v; }),
      ),
      const SizedBox(height: 12),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _autoDistribute,
        onChanged: (value) => setState(() => _autoDistribute = value == true),
        title: Text(tr('توزيع تلقائي حسب ضغط العمل', 'Automatically balance workload')),
        subtitle: Text(tr('يوزع الفترات الجديدة على الأقل تحميلًا، مع احتساب فترات الإقرار والمهام المفتوحة غير المرتبطة بإقرار.', 'New periods go to the least-loaded accountants, counting open filing periods and other open tasks.')),
        controlAffinity: ListTileControlAffinity.leading,
      ),
      if (!_autoDistribute) ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _assigneeId,
          decoration: InputDecoration(labelText: tr('المحاسب المسؤول', 'Assigned accountant')),
          items: widget.members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '') as String))).toList(),
          onChanged: (v) => setState(() { if (v != null) { _assigneeId = v; if (_reviewerId == v) _reviewerId = null; } }),
        ),
      ],
      const SizedBox(height: 12),
      if (_autoDistribute) ...[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            tr('عبء العمل الحالي (الإقرارات والمهام المفتوحة)', 'Current workload (open filings and tasks)'),
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        const SizedBox(height: 4),
        for (final member in widget.members.where((m) => m['membership_id'] != _reviewerId))
          Builder(builder: (context) {
            final id = member['membership_id'];
            final count = widget.periods.where((p) =>
              p['assignee_membership_id'] == id &&
              !{'filed', 'paid', 'closed'}.contains(p['status'])
            ).length + widget.workItems.where((task) =>
              task['assignee_membership_id'] == id &&
              task['tax_filing_period_id'] == null &&
              !{'completed', 'cancelled'}.contains(task['status'])
            ).length;
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text('• ${member['display_name'] ?? member['email']}: $count'),
            );
          }),
      ],
      const SizedBox(height: 12),
      DropdownButtonFormField<String?>(
        initialValue: _reviewerId,
        decoration: InputDecoration(labelText: tr('المراجع', 'Reviewer')),
        items: [DropdownMenuItem<String?>(value: null, child: Text(tr('غير محدد', 'Unassigned'))), ...widget.members.where((m) => m['membership_id'] != _assigneeId).map((m) => DropdownMenuItem<String?>(value: m['membership_id'] as String, child: Text((m['display_name'] ?? m['email'] ?? '') as String)))],
        onChanged: (v) => setState(() => _reviewerId = v),
      ),
      const SizedBox(height: 12),
      TextField(controller: _notes, decoration: InputDecoration(labelText: tr('ملاحظات مشتركة (اختياري)', 'Shared notes (optional)'))),
      const SizedBox(height: 12),
      Text(tr('سيتم إنشاء 12 فترة للشهري أو 4 للربع سنوي أو فترة واحدة للسنوي لكل عميل مرتبط. لن يتم تحديد مواعيد الاستحقاق تلقائيًا، وسيتم تخطي الفترات الموجودة.', 'Creates 12 monthly, 4 quarterly, or 1 annual period per assigned client. Due dates are not calculated automatically; existing periods are skipped.'), style: Theme.of(context).textTheme.bodySmall),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: _obligationId == null || _clientCount(_obligationId) == 0 || (_autoDistribute && widget.members.where((m) => m['membership_id'] != _reviewerId).isEmpty) ? null : () => Navigator.pop(context, _BulkFilingDraft(obligationId: _obligationId!, year: _year, assigneeId: _assigneeId, reviewerId: _reviewerId, notes: _notes.text, autoDistribute: _autoDistribute)), child: Text(tr('إنشاء الفترات', 'Create periods'))),
    ],
  );
}
