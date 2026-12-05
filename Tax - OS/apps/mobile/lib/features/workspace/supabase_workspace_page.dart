import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';
import 'tax_obligations_panel.dart';
import 'tax_filing_periods_panel.dart';
import 'client_reports_panel.dart';
import 'client_documents_panel.dart';
import 'office_dashboard_panel.dart';
import 'office_calendar_panel.dart';
import '../team/team_management_panel.dart';

class SupabaseWorkspacePage extends StatefulWidget {
  const SupabaseWorkspacePage({
    required this.locale,
    required this.onToggleLocale,
    required this.membershipId,
    required this.firmId,
    required this.firmName,
    required this.role,
    super.key,
  });

  final String locale;
  final VoidCallback onToggleLocale;
  final String membershipId;
  final String firmId;
  final String firmName;
  final String role;

  @override
  State<SupabaseWorkspacePage> createState() => _SupabaseWorkspacePageState();
}

class _SupabaseWorkspacePageState extends State<SupabaseWorkspacePage> {
  int _selectedIndex = 0;
  int _refreshNonce = 0;
  String? _filingClientFilterId;
  String? _filingPeriodFilterId;
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<List<Map<String, dynamic>>> _clientsFuture;
  late Future<List<Map<String, dynamic>>> _tasksFuture;
  late Future<List<Map<String, dynamic>>> _membersFuture;
  late Future<int> _unreadNotificationsFuture;
  RealtimeChannel? _notificationChannel;

  bool get _isArabic => widget.locale == 'ar';
  bool get _canManage => const {'owner', 'admin', 'manager'}.contains(widget.role);
  String tr(String ar, String en) => _isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _refresh();
    _subscribeToNotifications();
  }

  void _subscribeToNotifications() {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;

    _notificationChannel = Supabase.instance.client
        .channel('taxos-notifications-${widget.firmId}-$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: AppEnvironment.supabaseSchema,
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_user_id',
            value: userId,
          ),
          callback: (_) {
            if (!mounted) return;
            setState(() {
              _unreadNotificationsFuture = _loadUnreadNotificationsCount();
            });
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    final channel = _notificationChannel;
    if (channel != null) {
      unawaited(Supabase.instance.client.removeChannel(channel).then<void>((_) {}));
    }
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadClients() async {
    final rows = await _db
        .from('clients')
        .select('id, client_type, display_name, email, phone, notes, archived_at')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null)
        .order('display_name');
    final assignments = await _db
        .from('client_assignments')
        .select('client_id, member_id')
        .eq('firm_id', widget.firmId)
        .eq('assignment_role', 'primary')
        .isFilter('ended_at', null);
    final responsibleByClient = {
      for (final assignment in assignments)
        assignment['client_id'] as String: assignment['member_id'] as String,
    };
    return List<Map<String, dynamic>>.from(rows).map((client) {
      return {
        ...client,
        'responsible_membership_id': responsibleByClient[client['id']],
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> _loadTasks() async {
    final rows = await _db
        .from('work_items')
        .select('id, title, client_id, status, priority, assignee_membership_id, reviewer_membership_id, due_at, tax_filing_period_id')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null)
        .order('due_at');
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> _loadMembers() async {
    try {
      final rows = await _db.rpc(
        'list_firm_members',
        params: {'p_firm_id': widget.firmId},
      );
      return List<Map<String, dynamic>>.from(rows as List);
    } on PostgrestException {
      // The secure directory RPC is a separate reviewed migration. Until it is
      // deployed, fall back to the RLS-protected membership list without
      // exposing auth.users data.
      final rows = await _db
          .from('firm_memberships')
          .select('id, user_id, role, status')
          .eq('firm_id', widget.firmId)
          .eq('status', 'active');
      return List<Map<String, dynamic>>.from(rows).map((member) {
        final id = member['id'] as String;
        return {
          'membership_id': id,
          'user_id': member['user_id'],
          'role': member['role'],
          'status': member['status'],
          'display_name': tr('عضو ', 'Member ') + id.substring(0, 6),
          'email': '',
        };
      }).toList();
    }
  }

  Future<int> _loadUnreadNotificationsCount() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return 0;
    final rows = await _db
        .from('notifications')
        .select('id')
        .eq('firm_id', widget.firmId)
        .eq('recipient_user_id', userId)
        .isFilter('read_at', null);
    return rows.length;
  }

  void _refresh() {
    setState(() {
      _clientsFuture = _loadClients();
      _tasksFuture = _loadTasks();
      _membersFuture = _loadMembers();
      _unreadNotificationsFuture = _loadUnreadNotificationsCount();
      _refreshNonce++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final destinations = [
      NavigationDestination(icon: const Icon(Icons.dashboard_outlined), label: tr('لوحة التحكم', 'Dashboard')),
      NavigationDestination(icon: const Icon(Icons.people_alt_outlined), label: tr('العملاء', 'Clients')),
      NavigationDestination(icon: const Icon(Icons.checklist_outlined), label: tr('المهام', 'Tasks')),
      NavigationDestination(icon: const Icon(Icons.groups_outlined), label: tr('الفريق', 'Team')),
      NavigationDestination(icon: const Icon(Icons.receipt_long_outlined), label: tr('الالتزامات', 'Obligations')),
      NavigationDestination(icon: const Icon(Icons.fact_check_outlined), label: tr('متابعة الإقرارات', 'Filing workflow')),
      NavigationDestination(icon: const Icon(Icons.assessment_outlined), label: tr('التقارير', 'Reports')),
      NavigationDestination(icon: const Icon(Icons.folder_copy_outlined), label: tr('المستندات', 'Documents')),
      NavigationDestination(icon: const Icon(Icons.calendar_month_outlined), label: tr('التقويم', 'Calendar')),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.firmName, style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          FutureBuilder<int>(
            future: _unreadNotificationsFuture,
            builder: (context, snapshot) => IconButton(
              tooltip: tr('الإشعارات', 'Notifications'),
              onPressed: _openNotifications,
              icon: _notificationIcon(snapshot.data ?? 0),
            ),
          ),
          IconButton(tooltip: tr('تحديث', 'Refresh'), onPressed: _refresh, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: tr('تغيير اللغة', 'Change language'), onPressed: widget.onToggleLocale, icon: const Icon(Icons.language)),
          IconButton(tooltip: tr('تسجيل الخروج', 'Sign out'), onPressed: () => Supabase.instance.client.auth.signOut(), icon: const Icon(Icons.logout)),
          const SizedBox(width: 8),
        ],
      ),
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (value) => setState(() => _selectedIndex = value),
              labelType: NavigationRailLabelType.all,
              destinations: destinations
                  .map((item) => NavigationRailDestination(icon: item.icon, selectedIcon: item.icon, label: Text(item.label)))
                  .toList(),
            ),
          if (wide) const VerticalDivider(width: 1),
          Expanded(
            child: IndexedStack(
              index: _selectedIndex,
              children: [
                OfficeDashboardPanel(locale: widget.locale, clientsFuture: _clientsFuture, tasksFuture: _tasksFuture, membersFuture: _membersFuture, onOpenClients: () => setState(() => _selectedIndex = 1), onOpenTasks: () => setState(() => _selectedIndex = 2), onRefresh: _refresh),
                _ClientsPanel(
                  locale: widget.locale,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                  canManage: _canManage,
                  onRefresh: _refresh,
                  onAdd: _addClient,
                  onAssign: _assignClient,
                  onOpenFilings: (clientId) => setState(() {
                    _filingClientFilterId = clientId;
                    _filingPeriodFilterId = null;
                    _selectedIndex = 5;
                  }),
                ),
                _TasksPanel(
                  locale: widget.locale,
                  tasksFuture: _tasksFuture,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                  canManage: _canManage,
                  onRefresh: _refresh,
                  onAdd: _addTask,
                  onStatusChanged: _changeTaskStatus,
                  onOpenFiling: (periodId) => setState(() {
                    _filingPeriodFilterId = periodId;
                    _filingClientFilterId = null;
                    _selectedIndex = 4;
                  }),
                ),
                TeamManagementPanel(
                  locale: widget.locale,
                  firmId: widget.firmId,
                  role: widget.role,
                  membersFuture: _membersFuture,
                ),
                TaxObligationsPanel(
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                ),
                TaxFilingPeriodsPanel(
                  key: ValueKey(_refreshNonce),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                  onOpenTasks: () => setState(() => _selectedIndex = 2),
                  onOpenClients: () => setState(() => _selectedIndex = 1),
                  onRefreshWorkspace: _refresh,
                  filterClientId: _filingClientFilterId,
                  filterPeriodId: _filingPeriodFilterId,
                  onClearFilters: () => setState(() {
                    _filingClientFilterId = null;
                    _filingPeriodFilterId = null;
                  }),
                ),
                ClientReportsPanel(
                  key: ValueKey(_refreshNonce),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                ),
                ClientDocumentsPanel(
                  key: ValueKey(_refreshNonce),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                  clientsFuture: _clientsFuture,
                ),
                OfficeCalendarPanel(
                  locale: widget.locale,
                  tasksFuture: _tasksFuture,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                  onRefresh: _refresh,
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (value) => setState(() => _selectedIndex = value),
              destinations: destinations,
            ),
    );
  }

  Future<void> _addClient() async {
    final members = await _membersFuture;
    if (!mounted) return;
    final draft = await showDialog<_ClientDraft>(
      context: context,
      builder: (_) => _ClientDialog(locale: widget.locale, members: members, currentMembershipId: widget.membershipId),
    );
    if (draft == null) return;
    try {
      final user = Supabase.instance.client.auth.currentUser!;
      final row = await _db.from('clients').insert({
        'firm_id': widget.firmId,
        'client_type': draft.type,
        'display_name': draft.name,
        'email': _emptyToNull(draft.email),
        'phone': _emptyToNull(draft.phone),
        'notes': _emptyToNull(draft.notes),
        'created_by': user.id,
      }).select('id').single();
      if (draft.taxId.trim().isNotEmpty) {
        await _db.from('client_identifiers').insert({
          'firm_id': widget.firmId,
          'client_id': row['id'],
          'identifier_type': 'tax_registration',
          'identifier_value': draft.taxId.trim(),
          'normalized_value': draft.taxId.trim().replaceAll(RegExp(r'\s+'), ''),
          'label': 'Tax registration number',
        });
      }
      await _db.from('client_assignments').insert({
        'firm_id': widget.firmId,
        'client_id': row['id'],
        'member_id': draft.responsibleMembershipId,
        'assignment_role': 'primary',
        'assigned_by_membership_id': widget.membershipId,
      });
      if (!mounted) return;
      _refresh();
      _showMessage(tr('تم حفظ العميل وتحديد المسؤول.', 'Client saved and responsibility assigned.'));
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    } catch (_) {
      if (mounted) _showMessage(tr('تعذر حفظ العميل.', 'Could not save the client.'), isError: true);
    }
  }

  Future<void> _assignClient(String clientId, String memberId) async {
    try {
      final active = await _db
          .from('client_assignments')
          .select('id')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .eq('assignment_role', 'primary')
          .isFilter('ended_at', null);
      for (final assignment in active) {
        await _db.from('client_assignments').update({
          'ended_at': DateTime.now().toUtc().toIso8601String(),
          'ended_by_membership_id': widget.membershipId,
          'end_reason': 'Responsibility reassigned in TaxOS',
        }).eq('id', assignment['id']);
      }
      await _db.from('client_assignments').insert({
        'firm_id': widget.firmId,
        'client_id': clientId,
        'member_id': memberId,
        'assignment_role': 'primary',
        'assigned_by_membership_id': widget.membershipId,
      });
      if (mounted) {
        _refresh();
        _showMessage(tr('تم تحديث المسؤول عن العميل.', 'Client responsibility updated.'));
      }
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    }
  }

  Future<void> _addTask() async {
    final clients = await _clientsFuture;
    final members = await _membersFuture;
    if (!mounted || clients.isEmpty || members.isEmpty) {
      if (mounted) _showMessage(tr('أضف عميلًا وعضوًا بالمكتب أولاً.', 'Add a client and an office member first.'), isError: true);
      return;
    }
    final draft = await showDialog<_TaskDraft>(
      context: context,
      builder: (_) => _TaskDialog(locale: widget.locale, clients: clients, members: members, currentMembershipId: widget.membershipId),
    );
    if (draft == null) return;
    try {
      await _db.from('work_items').insert({
        'firm_id': widget.firmId,
        'client_id': draft.clientId,
        'title': draft.title,
        'status': 'todo',
        'priority': draft.priority,
        'assignee_membership_id': draft.assigneeId,
        'reviewer_membership_id': draft.reviewerId,
        'created_by_membership_id': widget.membershipId,
        'updated_by_membership_id': widget.membershipId,
        'due_at': draft.dueAt == null
            ? null
            : DateTime.utc(
                draft.dueAt!.year,
                draft.dueAt!.month,
                draft.dueAt!.day,
              ).toIso8601String(),
      });
      if (mounted) {
        _refresh();
        _showMessage(tr('تمت إضافة المهمة.', 'Task created.'));
      }
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    }
  }

  Future<void> _changeTaskStatus(String taskId, String status) async {
    try {
      await _db.from('work_items').update({
        'status': status,
        'updated_by_membership_id': widget.membershipId,
      }).eq('firm_id', widget.firmId).eq('id', taskId);
      if (!mounted) return;
      _refresh();
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    }
  }

  Widget _notificationIcon(int count) => Stack(
    clipBehavior: Clip.none,
    children: [
      const Icon(Icons.notifications_outlined),
      if (count > 0)
        Positioned(
          top: -7,
          right: -9,
          child: Container(
            constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.error,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              count > 9 ? '9+' : '$count',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
    ],
  );

  String _notificationTypeLabel(String type) => switch (type) {
    'task_assigned' => tr('تم إسناد مهمة جديدة إليك', 'A new task was assigned to you'),
    'task_reassigned' => tr('تم إعادة إسناد مهمة إليك', 'A task was reassigned to you'),
    'task_review_assigned' => tr('تم تكليفك بمراجعة مهمة', 'You were assigned to review a task'),
    'task_review_reassigned' => tr('تم تغيير تكليفك بمراجعة مهمة', 'A task review was reassigned to you'),
    'task_due_today' => tr('مهمة مستحقة اليوم', 'Task due today'),
    'task_due_soon' => tr('مهمة مستحقة غدًا', 'Task due tomorrow'),
    'task_overdue' => tr('مهمة متأخرة', 'Overdue task'),
    _ => tr('إشعار جديد', 'New notification'),
  };

  Future<void> _openNotifications() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;

    try {
      final result = await _db
          .from('notifications')
          .select('id, notification_type, title, body, created_at, read_at, entity_id')
          .eq('firm_id', widget.firmId)
          .eq('recipient_user_id', userId)
          .order('created_at', ascending: false)
          .limit(50);
      final rows = List<Map<String, dynamic>>.from(result);
      if (!mounted) return;

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('الإشعارات', 'Notifications')),
          content: SizedBox(
            width: 560,
            height: 480,
            child: rows.isEmpty
                ? Center(
                    child: Text(tr('لا توجد إشعارات حتى الآن.', 'No notifications yet.')),
                  )
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final createdAt = row['created_at'] as String? ?? '';
                      final clientName = (row['body'] as String? ?? '').trim();
                      final notificationType =
                          row['notification_type'] as String? ?? '';
                      final notificationIcon = switch (notificationType) {
                        'task_due_today' => Icons.today_outlined,
                        'task_due_soon' => Icons.schedule_outlined,
                        'task_overdue' => Icons.warning_amber_rounded,
                        _ => Icons.assignment_outlined,
                      };
                      return ListTile(
                        leading: CircleAvatar(
                          child: Icon(notificationIcon),
                        ),
                        title: Text(
                          row['title'] as String? ?? '',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text([
                          _notificationTypeLabel(row['notification_type'] as String? ?? ''),
                          if (clientName.isNotEmpty)
                            tr('العميل: ', 'Client: ') + clientName,
                          if (createdAt.length >= 16) createdAt.substring(0, 16),
                        ].join('\n')),
                        isThreeLine: true,
                        trailing: row['read_at'] == null
                            ? Icon(Icons.circle, size: 9, color: Theme.of(context).colorScheme.primary)
                            : null,
                        onTap: () async {
                          try {
                            if (row['read_at'] == null) {
                              await _db
                                  .from('notifications')
                                  .update({
                                    'read_at': DateTime.now().toUtc().toIso8601String(),
                                  })
                                  .eq('firm_id', widget.firmId)
                                  .eq('recipient_user_id', userId)
                                  .eq('id', row['id']);
                            }
                            if (!mounted) return;
                            Navigator.of(dialogContext).pop();
                            setState(() => _selectedIndex = 2);
                            _refresh();
                          } on PostgrestException catch (error) {
                            if (mounted) _showMessage(error.message, isError: true);
                          }
                        },
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(tr('إغلاق', 'Close')),
            ),
            if (rows.any((row) => row['read_at'] == null))
              TextButton(
                onPressed: () async {
                  try {
                    await _db
                        .from('notifications')
                        .update({
                          'read_at': DateTime.now().toUtc().toIso8601String(),
                        })
                        .eq('firm_id', widget.firmId)
                        .eq('recipient_user_id', userId)
                        .isFilter('read_at', null);
                    if (!mounted) return;
                    Navigator.of(dialogContext).pop();
                    _refresh();
                  } on PostgrestException catch (error) {
                    if (mounted) _showMessage(error.message, isError: true);
                  }
                },
                child: Text(tr('تحديد الكل كمقروء', 'Mark all as read')),
              ),
          ],
        ),
      );
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    }
  }

  void _showMessage(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  String? _emptyToNull(String value) => value.trim().isEmpty ? null : value.trim();
}

class _ClientsPanel extends StatelessWidget {
  const _ClientsPanel({
    required this.locale,
    required this.clientsFuture,
    required this.membersFuture,
    required this.canManage,
    required this.onRefresh,
    required this.onAdd,
    required this.onAssign,
    required this.onOpenFilings,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;
  final bool canManage;
  final VoidCallback onRefresh;
  final VoidCallback onAdd;
  final Future<void> Function(String clientId, String memberId) onAssign;
  final ValueChanged<String> onOpenFilings;

  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  Widget build(BuildContext context) => _PanelFrame(
    title: tr('سجل العملاء', 'Client registry'),
    subtitle: tr('قائمة موحدة لعملاء المكتب والمسؤول عن كل عميل.', 'One office-wide list of clients and their responsible accountant.'),
    action: canManage ? FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: Text(tr('إضافة عميل', 'Add client'))) : null,
    child: FutureBuilder<List<Map<String, dynamic>>>(
      future: clientsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return _ErrorText(error: snapshot.error.toString());
        final clients = snapshot.data ?? [];
        if (clients.isEmpty) return _EmptyState(text: tr('لا يوجد عملاء حتى الآن. أضف أول عميل للمكتب.', 'No clients yet. Add the office first client.'));
        return FutureBuilder<List<Map<String, dynamic>>>(
          future: membersFuture,
          builder: (context, memberSnapshot) {
            if (memberSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (memberSnapshot.hasError) return _ErrorText(error: memberSnapshot.error.toString());
            final members = memberSnapshot.data ?? [];
            final memberNames = {for (final m in members) m['membership_id'] as String: m['display_name'] as String};
            return Card(
              child: Column(
                children: [
                  for (var i = 0; i < clients.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      onTap: () => onOpenFilings(clients[i]['id'] as String),
                      leading: CircleAvatar(child: Icon(clients[i]['client_type'] == 'company' ? Icons.business_outlined : Icons.person_outline)),
                      title: Text(clients[i]['display_name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text([
                        if ((clients[i]['phone'] as String?)?.isNotEmpty == true) clients[i]['phone'] as String,
                        if ((clients[i]['email'] as String?)?.isNotEmpty == true) clients[i]['email'] as String,
                      ].join(' • ')),
                      trailing: PopupMenuButton<String>(
                        enabled: canManage && members.isNotEmpty,
                        tooltip: tr('تغيير المسؤول', 'Change responsible accountant'),
                        onSelected: (memberId) => onAssign(clients[i]['id'] as String, memberId),
                        itemBuilder: (_) => members.map((m) => PopupMenuItem<String>(
                          value: m['membership_id'] as String,
                          child: Text(m['display_name'] as String),
                        )).toList(),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(
                            tr('المسؤول: ', 'Owner: ') + (memberNames[clients[i]['responsible_membership_id']] ?? tr('غير محدد', 'Unassigned')),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

class _TasksPanel extends StatelessWidget {
  const _TasksPanel({
    required this.locale,
    required this.tasksFuture,
    required this.clientsFuture,
    required this.membersFuture,
    required this.canManage,
    required this.onRefresh,
    required this.onAdd,
    required this.onStatusChanged,
    required this.onOpenFiling,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> tasksFuture;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;
  final bool canManage;
  final VoidCallback onRefresh;
  final VoidCallback onAdd;
  final Future<void> Function(String id, String status) onStatusChanged;
  final ValueChanged<String> onOpenFiling;

  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  Widget build(BuildContext context) => _PanelFrame(
    title: tr('مهام المكتب', 'Office tasks'),
    subtitle: tr('تابع مهام كل عميل، المسؤول عن التنفيذ، والمراجع وموعد الانتهاء.', 'Track each client task, assignee, reviewer, and due date.'),
    action: canManage ? FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: Text(tr('إضافة مهمة', 'Add task'))) : null,
    child: FutureBuilder<List<Map<String, dynamic>>>(
      future: Future.wait([tasksFuture, clientsFuture, membersFuture]).then((values) => values[0]),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return _ErrorText(error: snapshot.error.toString());
        final tasks = snapshot.data ?? [];
        return FutureBuilder<List<Map<String, dynamic>>>(
          future: clientsFuture,
          builder: (context, clientSnapshot) {
            if (clientSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            final clients = {for (final c in clientSnapshot.data ?? []) c['id'] as String: c['display_name'] as String};
            return FutureBuilder<List<Map<String, dynamic>>>(
              future: membersFuture,
              builder: (context, memberSnapshot) {
                if (memberSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
                final members = {for (final m in memberSnapshot.data ?? []) m['membership_id'] as String: m['display_name'] as String};
                if (tasks.isEmpty) return _EmptyState(text: tr('لا توجد مهام مسجلة.', 'No tasks have been recorded.'));
                final groupedTasks = <String, List<Map<String, dynamic>>>{};
                for (final task in tasks) {
                  final memberId = task['assignee_membership_id'] as String;
                  groupedTasks.putIfAbsent(memberId, () => []).add(task);
                }
                final groups = groupedTasks.entries.toList()
                  ..sort((a, b) => (members[a.key] ?? '').compareTo(members[b.key] ?? ''));
                return Column(
                  children: [
                    for (final group in groups)
                      Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          children: [
                            ListTile(
                              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                              title: Text(
                                members[group.key] ?? tr('عضو غير معروف', 'Unknown member'),
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                              subtitle: Text(
                                '${group.value.length} ${tr('مهمة', 'tasks')}',
                              ),
                            ),
                            for (final task in group.value) ...[
                              const Divider(height: 1),
                              ListTile(
                                onTap: task['tax_filing_period_id'] != null
                                    ? () => onOpenFiling(task['tax_filing_period_id'] as String)
                                    : null,
                                title: Text(
                                  task['title'] as String,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text([
                                    clients[task['client_id']] ?? '',
                                    if (task['reviewer_membership_id'] != null)
                                      tr('المراجع: ', 'Reviewer: ') +
                                          (members[task['reviewer_membership_id']] ?? ''),
                                    if (task['due_at'] != null)
                                      tr('الاستحقاق: ', 'Due: ') +
                                          (task['due_at'] as String).substring(0, 10),
                                    if (task['tax_filing_period_id'] != null)
                                      tr('مرتبطة بمتابعة إقرار', 'Linked to filing workflow'),
                                  ].where((s) => s.isNotEmpty).join(' • ')),
                                ),
                                trailing: PopupMenuButton<String>(
                                  enabled: task['tax_filing_period_id'] == null,
                                  tooltip: tr('تغيير الحالة', 'Change status'),
                                  onSelected: (status) => onStatusChanged(
                                    task['id'] as String,
                                    status,
                                  ),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(value: 'todo', child: Text(tr('لم تبدأ', 'To do'))),
                                    PopupMenuItem(value: 'in_progress', child: Text(tr('جاري التنفيذ', 'In progress'))),
                                    PopupMenuItem(value: 'ready_for_review', child: Text(tr('جاهزة للمراجعة', 'Ready for review'))),
                                    PopupMenuItem(value: 'blocked', child: Text(tr('متوقفة', 'Blocked'))),
                                    PopupMenuItem(value: 'completed', child: Text(tr('مكتملة', 'Completed'))),
                                  ],
                                  child: Chip(
                                    label: Text(_statusLabel(task['status'] as String)),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            );
          },
        );
      },
    ),
  );

  String _statusLabel(String status) => switch (status) {
    'in_progress' => tr('جاري التنفيذ', 'In progress'),
    'ready_for_review' => tr('جاهزة للمراجعة', 'Ready for review'),
    'blocked' => tr('متوقفة', 'Blocked'),
    'completed' => tr('مكتملة', 'Completed'),
    'cancelled' => tr('ملغاة', 'Cancelled'),
    _ => tr('لم تبدأ', 'To do'),
  };
}

class _ClientDraft {
  const _ClientDraft(this.name, this.type, this.taxId, this.phone, this.email, this.notes, this.responsibleMembershipId);
  final String name;
  final String type;
  final String taxId;
  final String phone;
  final String email;
  final String notes;
  final String responsibleMembershipId;
}

class _ClientDialog extends StatefulWidget {
  const _ClientDialog({required this.locale, required this.members, required this.currentMembershipId});
  final String locale;
  final List<Map<String, dynamic>> members;
  final String currentMembershipId;
  @override
  State<_ClientDialog> createState() => _ClientDialogState();
}

class _ClientDialogState extends State<_ClientDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _tax = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _notes = TextEditingController();
  String _type = 'company';
  late String _responsible = widget.currentMembershipId;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    _name.dispose(); _tax.dispose(); _phone.dispose(); _email.dispose(); _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('إضافة عميل جديد', 'Add client')),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(controller: _name, decoration: InputDecoration(labelText: tr('اسم العميل', 'Client name')), validator: (v) => (v == null || v.trim().isEmpty) ? tr('هذا الحقل مطلوب', 'Required') : null),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: InputDecoration(labelText: tr('نوع العميل', 'Client type')),
                items: [DropdownMenuItem(value: 'company', child: Text(tr('شركة / منشأة', 'Company / entity'))), DropdownMenuItem(value: 'individual', child: Text(tr('فرد', 'Individual')))],
                onChanged: (v) => setState(() => _type = v ?? 'company'),
              ),
              const SizedBox(height: 10),
              TextFormField(controller: _tax, decoration: InputDecoration(labelText: tr('رقم التسجيل الضريبي (اختياري)', 'Tax registration number (optional)'))),
              const SizedBox(height: 10),
              TextFormField(controller: _phone, decoration: InputDecoration(labelText: tr('الهاتف', 'Phone'))),
              const SizedBox(height: 10),
              TextFormField(controller: _email, decoration: InputDecoration(labelText: tr('البريد الإلكتروني', 'Email'))),
              const SizedBox(height: 10),
              TextFormField(controller: _notes, maxLines: 2, decoration: InputDecoration(labelText: tr('ملاحظات', 'Notes'))),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _responsible,
                decoration: InputDecoration(labelText: tr('المحاسب المسؤول', 'Responsible accountant')),
                items: widget.members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text(m['display_name'] as String))).toList(),
                onChanged: (v) => setState(() => _responsible = v ?? widget.currentMembershipId),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: () {
        if (_form.currentState!.validate()) {
          Navigator.pop(context, _ClientDraft(_name.text.trim(), _type, _tax.text, _phone.text, _email.text, _notes.text, _responsible));
        }
      }, child: Text(tr('حفظ', 'Save'))),
    ],
  );
}

class _TaskDraft {
  const _TaskDraft(this.title, this.clientId, this.assigneeId, this.reviewerId, this.dueAt, this.priority);
  final String title;
  final String clientId;
  final String assigneeId;
  final String? reviewerId;
  final DateTime? dueAt;
  final String priority;
}

class _TaskDialog extends StatefulWidget {
  const _TaskDialog({required this.locale, required this.clients, required this.members, required this.currentMembershipId});
  final String locale;
  final List<Map<String, dynamic>> clients;
  final List<Map<String, dynamic>> members;
  final String currentMembershipId;
  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  late String _clientId = widget.clients.first['id'] as String;
  late String _assignee = widget.currentMembershipId;
  String? _reviewer;
  DateTime? _dueAt;
  String _priority = 'normal';
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void dispose() { _title.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('إضافة مهمة', 'Add task')),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(controller: _title, decoration: InputDecoration(labelText: tr('عنوان المهمة', 'Task title')), validator: (v) => (v == null || v.trim().isEmpty) ? tr('هذا الحقل مطلوب', 'Required') : null),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _clientId,
              decoration: InputDecoration(labelText: tr('العميل', 'Client')),
              items: widget.clients.map((c) => DropdownMenuItem(value: c['id'] as String, child: Text(c['display_name'] as String))).toList(),
              onChanged: (v) => setState(() => _clientId = v ?? _clientId),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _assignee,
              decoration: InputDecoration(labelText: tr('المسؤول عن التنفيذ', 'Assignee')),
              items: widget.members.map((m) => DropdownMenuItem(value: m['membership_id'] as String, child: Text(m['display_name'] as String))).toList(),
              onChanged: (v) => setState(() {
                _assignee = v ?? _assignee;
                if (_reviewer == _assignee) _reviewer = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: _reviewer,
              decoration: InputDecoration(labelText: tr('المراجع (اختياري)', 'Reviewer (optional)')),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('بدون مراجع', 'No reviewer'))),
                ...widget.members.where((m) => m['membership_id'] != _assignee).map((m) => DropdownMenuItem<String?>(value: m['membership_id'] as String, child: Text(m['display_name'] as String))),
              ],
              onChanged: (v) => setState(() => _reviewer = v),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _priority,
              decoration: InputDecoration(labelText: tr('الأولوية', 'Priority')),
              items: [
                DropdownMenuItem(value: 'low', child: Text(tr('منخفضة', 'Low'))),
                DropdownMenuItem(value: 'normal', child: Text(tr('عادية', 'Normal'))),
                DropdownMenuItem(value: 'high', child: Text(tr('عالية', 'High'))),
                DropdownMenuItem(value: 'urgent', child: Text(tr('عاجلة', 'Urgent'))),
              ],
              onChanged: (v) => setState(() => _priority = v ?? 'normal'),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100));
                  if (picked != null) setState(() => _dueAt = picked);
                },
                icon: const Icon(Icons.event_outlined),
                label: Text(_dueAt == null ? tr('تحديد موعد الاستحقاق', 'Set due date') : _dueAt!.toIso8601String().substring(0, 10)),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: () {
        if (_form.currentState!.validate()) {
          Navigator.pop(context, _TaskDraft(_title.text.trim(), _clientId, _assignee, _reviewer, _dueAt, _priority));
        }
      }, child: Text(tr('حفظ', 'Save'))),
    ],
  );
}

class _PanelFrame extends StatelessWidget {
  const _PanelFrame({required this.title, required this.subtitle, required this.child, this.action});
  final String title;
  final String subtitle;
  final Widget child;
  final Widget? action;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 5),
                Text(subtitle, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.black54)),
              ])),
              if (action != null) action!,
            ]),
            const SizedBox(height: 20),
            child,
          ],
        ),
      ),
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(28), child: Center(child: Text(text, textAlign: TextAlign.center))));
}

class _ErrorText extends StatelessWidget {
  const _ErrorText({required this.error});
  final String error;
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(18), child: SelectableText(error, style: TextStyle(color: Theme.of(context).colorScheme.error))));
}
