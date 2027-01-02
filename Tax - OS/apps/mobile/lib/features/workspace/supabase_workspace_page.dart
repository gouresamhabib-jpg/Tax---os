import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_environment.dart';
import 'tax_obligations_panel.dart';
import 'tax_filing_periods_panel.dart';
import 'client_reports_panel.dart';
import 'employee_performance_panel.dart';
import 'office_productivity_panel.dart';
import 'client_documents_panel.dart';
import 'client_portal_credentials_panel.dart';
import 'office_dashboard_panel.dart';
import 'office_calendar_panel.dart';
import 'tax_appeal_cases_panel.dart';
import 'tax_knowledge_center_panel.dart';
import 'tax_import_review_panel.dart';
import 'client_engagements_panel.dart';
import 'corporate_cases_panel.dart';
import 'engagement_reports_panel.dart';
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
  int _selectedWorkspaceIndex = 0;
  int _refreshNonce = 0;
  String? _filingClientFilterId;
  String? _filingPeriodFilterId;
  String? _selectedTaskId;
  String? _engagementClientFilterId;
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<List<Map<String, dynamic>>> _clientsFuture;
  late Future<List<Map<String, dynamic>>> _tasksFuture;
  late Future<List<Map<String, dynamic>>> _membersFuture;
  late Future<int> _unreadNotificationsFuture;
  RealtimeChannel? _notificationChannel;
  RealtimeChannel? _workspaceDataChannel;
  Timer? _workspaceRefreshDebounce;

  bool get _isArabic => widget.locale == 'ar';
  bool get _canManage => const {'owner', 'admin', 'manager'}.contains(widget.role);
  String tr(String ar, String en) => _isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _refresh();
    _subscribeToNotifications();
    _subscribeToWorkspaceData();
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


  void _subscribeToWorkspaceData() {
    final channel = Supabase.instance.client.channel(
      'taxos-workspace-data-${widget.firmId}',
    );

    for (final table in const [
      'clients',
      'client_assignments',
      'client_identifiers',
      'work_items',
      'client_engagements',
      'client_engagement_events',
      'firm_memberships',
    ]) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: AppEnvironment.supabaseSchema,
        table: table,
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'firm_id',
          value: widget.firmId,
        ),
        callback: (_) => _scheduleWorkspaceRefresh(),
      );
    }

    _workspaceDataChannel = channel.subscribe();
  }

  void _scheduleWorkspaceRefresh() {
    if (!mounted) return;
    _workspaceRefreshDebounce?.cancel();
    _workspaceRefreshDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _workspaceRefreshDebounce?.cancel();
    final channels = [_notificationChannel, _workspaceDataChannel];
    for (final channel in channels) {
      if (channel != null) {
        unawaited(Supabase.instance.client.removeChannel(channel).then<void>((_) {}));
      }
    }
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadClients() async {
    final rows = await _db.from('clients')
        .select('id, client_type, display_name, legal_name, legal_form, investment_authority, commercial_register_number, business_activity, address, email, phone, notes, archived_at')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null)
        .order('display_name');
    final identifiers = await _db.from('client_identifiers')
        .select('client_id, identifier_value')
        .eq('firm_id', widget.firmId)
        .eq('identifier_type', 'tax_registration')
        .isFilter('archived_at', null);
    final taxByClient = {for (final row in identifiers) row['client_id'] as String: row['identifier_value'] as String};
    final assignments = await _db.from('client_assignments')
        .select('client_id, member_id, assignment_role')
        .eq('firm_id', widget.firmId)
        .isFilter('ended_at', null);
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final assignment in assignments) {
      grouped.putIfAbsent(assignment['client_id'] as String, () => []).add(assignment);
    }
    return List<Map<String, dynamic>>.from(rows).map((client) {
      final assigned = grouped[client['id']] ?? [];
      final primaryMembers = assigned.where((a) => a['assignment_role'] == 'primary').map((a) => a['member_id'] as String).toList();
      final primary = primaryMembers.isEmpty ? null : primaryMembers.first;
      return {...client, 'tax_registration_number': taxByClient[client['id']], 'responsible_membership_id': primary, 'responsible_membership_ids': assigned.map((a) => a['member_id'] as String).toList()};
    }).toList();
  }

  Future<List<Map<String, dynamic>>> _loadTasks() async {
    final rows = await _db
        .from('work_items')
        .select('id, title, client_id, engagement_id, service_area, status, priority, assignee_membership_id, reviewer_membership_id, due_at, tax_filing_period_id, client_tax_obligation_id, created_at, completed_at')
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null)
        .order('due_at');
    final tasks = List<Map<String, dynamic>>.from(rows);
    if (tasks.isEmpty) return tasks;
    final engagementIds = tasks
        .map((task) => task['engagement_id'])
        .whereType<String>()
        .toSet()
        .toList();
    final engagementRows = engagementIds.isEmpty
        ? <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(await _db
            .from('client_engagements')
            .select('id, title')
            .eq('firm_id', widget.firmId)
            .inFilter('id', engagementIds));
    final engagementTitles = {
      for (final engagement in engagementRows)
        engagement['id'] as String: engagement['title'] as String,
    };
    final taskIds = tasks.map((task) => task['id'] as String).toList();
    final eventRows = await _db
        .from('work_item_review_events')
        .select('id, work_item_id, action, comment, actor_membership_id, created_at')
        .eq('firm_id', widget.firmId)
        .inFilter('work_item_id', taskIds)
        .order('created_at', ascending: false);
    final eventsByTask = <String, List<Map<String, dynamic>>>{};
    for (final event in eventRows) {
      eventsByTask.putIfAbsent(event['work_item_id'] as String, () => [])
          .add(Map<String, dynamic>.from(event));
    }
    return tasks.map((task) => {
      ...task,
      'engagement_title': engagementTitles[task['engagement_id']],
      'review_events': eventsByTask[task['id']] ?? <Map<String, dynamic>>[],
    }).toList();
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
    const workspacePageIndices = <int, List<int>>{
      0: [0, 1, 3, 6, 7, 8],
      1: [6, 7, 3, 8],
      2: [4, 5, 9, 10, 11, 2, 3, 8],
      3: [12, 1, 3, 6, 7, 8],
      4: [1, 2, 13],
    };
    final allDestinations = [
      NavigationDestination(icon: const Icon(Icons.dashboard_outlined), label: tr('لوحة التحكم', 'Dashboard')),
      NavigationDestination(icon: const Icon(Icons.people_alt_outlined), label: tr('العملاء', 'Clients')),
      NavigationDestination(icon: const Icon(Icons.checklist_outlined), label: _selectedWorkspaceIndex == 4 ? tr('المهام', 'Tasks') : tr('المهام الضريبية', 'Tax Tasks')),
      NavigationDestination(icon: const Icon(Icons.groups_outlined), label: tr('الفريق', 'Team')),
      NavigationDestination(icon: const Icon(Icons.receipt_long_outlined), label: tr('الالتزامات', 'Obligations')),
      NavigationDestination(icon: const Icon(Icons.fact_check_outlined), label: tr('متابعة الإقرارات', 'Filing workflow')),
      NavigationDestination(icon: const Icon(Icons.assessment_outlined), label: tr('التقارير', 'Reports')),
      NavigationDestination(icon: const Icon(Icons.folder_copy_outlined), label: tr('المستندات', 'Documents')),
      NavigationDestination(icon: const Icon(Icons.calendar_month_outlined), label: tr('التقويم', 'Calendar')),
      NavigationDestination(icon: const Icon(Icons.gavel_outlined), label: tr('مكتبة الطعون', 'Appeal cases')),
      NavigationDestination(icon: const Icon(Icons.menu_book_outlined), label: tr('مركز الأبحاث', 'Research center')),
      NavigationDestination(icon: const Icon(Icons.cloud_download_outlined), label: tr('مصادر الاستيراد', 'Source imports')),
      NavigationDestination(icon: const Icon(Icons.apartment_outlined), label: tr('ملفات الشركات', 'Corporate cases')),
      NavigationDestination(icon: const Icon(Icons.folder_shared_outlined), label: tr('ملفات الأعمال', 'Engagements')),
    ];
    final visiblePageIndices = workspacePageIndices[_selectedWorkspaceIndex]!;
    final destinations = visiblePageIndices.map((index) => allDestinations[index]).toList();
    final workspaces = [
      (tr('المحاسبة', 'Accounting'), Icons.account_balance_outlined),
      (tr('المراجعة', 'Audit'), Icons.fact_check_outlined),
      (tr('الضرائب', 'Tax'), Icons.receipt_long_outlined),
      (tr('تأسيس وتعديل الشركات', 'Corporate'), Icons.apartment_outlined),
      (tr('العملاء والمهام', 'Clients & Tasks'), Icons.workspaces_outline),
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
      body: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  for (var index = 0; index < workspaces.length; index++) ...[
                    if (index > 0) const SizedBox(width: 8),
                    ChoiceChip(
                      key: ValueKey('office_workspace_$index'),
                      avatar: Icon(workspaces[index].$2, size: 18),
                      label: Text(workspaces[index].$1),
                      selected: _selectedWorkspaceIndex == index,
                      onSelected: (_) => setState(() {
                        _selectedWorkspaceIndex = index;
                        _selectedIndex = workspacePageIndices[index]!.first;
                      }),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Expanded(
            child: Row(
              children: [
          if (wide)
            NavigationRail(
              selectedIndex: visiblePageIndices.indexOf(_selectedIndex),
              onDestinationSelected: (value) => setState(() => _selectedIndex = visiblePageIndices[value]),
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
                OfficeDashboardPanel(locale: widget.locale, clientsFuture: _clientsFuture, tasksFuture: _tasksFuture, membersFuture: _membersFuture, onOpenClients: () => setState(() { _selectedIndex = 1; _selectedWorkspaceIndex = 4; }), onOpenTasks: () => setState(() { _selectedIndex = 2; _selectedWorkspaceIndex = 2; }), onRefresh: _refresh),
                _ClientsPanel(
                  locale: widget.locale,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                  canManage: _canManage,
                  onRefresh: _refresh,
                  onAdd: _addClient,
                  onAssign: _assignClient,
                  onEdit: _editClient,
                  onOpenClient: _openClientDetails,
                  onOpenFilings: (clientId) => setState(() {
                    _filingClientFilterId = clientId;
                    _filingPeriodFilterId = null;
                    _selectedIndex = 5;
                    _selectedWorkspaceIndex = 2;
                  }),
                ),
                _TasksPanel(
                  locale: widget.locale,
                  tasksFuture: _tasksFuture,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                  canManage: _canManage,
                  currentMembershipId: widget.membershipId,
                  onRefresh: _refresh,
                  showAllServiceAreas: _selectedWorkspaceIndex == 4,
                  onAdd: _addTask,
                  onEdit: _editTask,
                  onStatusChanged: _changeTaskStatus,
                  onReview: _reviewTask,
                  selectedTaskId: _selectedTaskId,
                  onClearTaskFilter: () => setState(() => _selectedTaskId = null),
                  onOpenFiling: (periodId) => setState(() {
                    _filingPeriodFilterId = periodId;
                    _filingClientFilterId = null;
                    _selectedIndex = 5;
                    _selectedWorkspaceIndex = 2;
                  }),
                ),
                TeamManagementPanel(
                  locale: widget.locale,
                  firmId: widget.firmId,
                  role: widget.role,
                  membersFuture: _membersFuture,
                ),
                DefaultTabController(
                  length: 2,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: Material(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: TabBar(
                              dividerColor: Colors.transparent,
                              indicatorSize: TabBarIndicatorSize.tab,
                              indicator: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              labelColor: Theme.of(context).colorScheme.onPrimary,
                              unselectedLabelColor: Theme.of(context).colorScheme.onSurface,
                              labelStyle: const TextStyle(fontWeight: FontWeight.w800),
                              tabs: [
                                Tab(text: tr('الالتزامات الدورية', 'Recurring obligations')),
                                Tab(text: tr('ملفات الأعمال والخدمات', 'Engagements & services')),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: TabBarView(
                          children: [
                            TaxObligationsPanel(
                              locale: widget.locale,
                              firmId: widget.firmId,
                              membershipId: widget.membershipId,
                              canManage: _canManage,
                            ),
                            ClientEngagementsPanel(
                              key: ValueKey('engagements-$_refreshNonce'),
                              locale: widget.locale,
                              firmId: widget.firmId,
                              membershipId: widget.membershipId,
                              canManage: _canManage,
                              serviceAreaFilter: 'tax',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                TaxFilingPeriodsPanel(
                  key: ValueKey(_refreshNonce),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                  onOpenTasks: () => setState(() { _selectedIndex = 2; _selectedWorkspaceIndex = 2; }),
                  onOpenClients: () => setState(() { _selectedIndex = 1; _selectedWorkspaceIndex = 4; }),
                  onRefreshWorkspace: _refresh,
                  filterClientId: _filingClientFilterId,
                  filterPeriodId: _filingPeriodFilterId,
                  onClearFilters: () => setState(() {
                    _filingClientFilterId = null;
                    _filingPeriodFilterId = null;
                  }),
                ),
                DefaultTabController(
                  length: 4,
                  child: Column(
                    children: [
                      Material(
                        color: Theme.of(context).colorScheme.surface,
                        child: TabBar(
                          isScrollable: true,
                          tabs: [
                            Tab(text: tr('تقارير العملاء', 'Client reports')),
                            Tab(text: tr('أداء الموظفين', 'Employee performance')),
                            Tab(text: tr('إنتاجية المكتب', 'Office productivity')),
                            Tab(text: tr('ملفات الأعمال', 'Engagements')),
                          ],
                        ),
                      ),
                      Expanded(
                        child: TabBarView(
                          children: [
                            ClientReportsPanel(
                              key: ValueKey('client-reports-$_refreshNonce'),
                              locale: widget.locale,
                              firmId: widget.firmId,
                              clientsFuture: _clientsFuture,
                              membersFuture: _membersFuture,
                            ),
                            EmployeePerformancePanel(
                              key: ValueKey('employee-reports-$_refreshNonce'),
                              locale: widget.locale,
                              firmId: widget.firmId,
                              membershipId: widget.membershipId,
                              canManage: _canManage,
                              membersFuture: _membersFuture,
                            ),
                            OfficeProductivityPanel(
                              key: ValueKey('office-productivity-$_refreshNonce'),
                              locale: widget.locale,
                              firmId: widget.firmId,
                              membershipId: widget.membershipId,
                              canManage: _canManage,
                              tasksFuture: _tasksFuture,
                              clientsFuture: _clientsFuture,
                              membersFuture: _membersFuture,
                            ),
                            EngagementReportsPanel(
                              key: ValueKey('engagement-reports-$_refreshNonce'),
                              locale: widget.locale,
                              firmId: widget.firmId,
                              membershipId: widget.membershipId,
                              canManage: _canManage,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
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
                TaxAppealCasesPanel(
                  key: ValueKey('appeal-cases-$_refreshNonce'),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                ),
                TaxKnowledgeCenterPanel(
                  key: ValueKey('tax-knowledge-$_refreshNonce'),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                ),
                TaxImportReviewPanel(
                  key: ValueKey('tax-imports-$_refreshNonce'),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                ),
                CorporateCasesPanel(
                  key: ValueKey('corporate-cases-$_refreshNonce'),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                  clientsFuture: _clientsFuture,
                  membersFuture: _membersFuture,
                ),
                ClientEngagementsPanel(
                  key: ValueKey('central-engagements-$_refreshNonce'),
                  locale: widget.locale,
                  firmId: widget.firmId,
                  membershipId: widget.membershipId,
                  canManage: _canManage,
                  clientIdFilter: _engagementClientFilterId,
                  onClearClientFilter: () => setState(() => _engagementClientFilterId = null),
                ),
              ],
            ),
          ),
        ],
      ),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: visiblePageIndices.indexOf(_selectedIndex),
              onDestinationSelected: (value) => setState(() => _selectedIndex = visiblePageIndices[value]),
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
        'firm_id': widget.firmId, 'client_type': draft.type, 'display_name': draft.name, 'legal_name': _emptyToNull(draft.legalName),
        'legal_form': _emptyToNull(draft.legalForm), 'investment_authority': _emptyToNull(draft.investmentAuthority),
        'commercial_register_number': _emptyToNull(draft.commercialRegister), 'business_activity': _emptyToNull(draft.activity),
        'address': {'line1': draft.address}, 'email': _emptyToNull(draft.email), 'phone': _emptyToNull(draft.phone),
        'notes': _emptyToNull(draft.notes), 'created_by': user.id,
      }).select('id').single();
      if (draft.taxId.trim().isNotEmpty) {
        await _db.from('client_identifiers').insert({
          'firm_id': widget.firmId, 'client_id': row['id'], 'identifier_type': 'tax_registration',
          'identifier_value': draft.taxId.trim(), 'normalized_value': draft.taxId.trim().replaceAll(RegExp(r'\\s+'), ''),
          'label': 'Tax registration number',
        });
      }
      await _saveTaxRegistrationNumber(row['id'] as String, draft.taxId);
      await _saveClientAssignments(row['id'] as String, draft.responsibleMembershipIds);
      if (!mounted) return;
      _refresh();
      _showMessage(tr('تم حفظ العميل وتحديد المسؤولين.', 'Client saved and responsible members assigned.'));
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    } catch (error) {
      if (mounted) _showMessage(error.toString(), isError: true);
    }
  }

  Future<void> _saveTaxRegistrationNumber(String clientId, String value) async {
    final existing = await _db.from('client_identifiers')
        .select('id')
        .eq('firm_id', widget.firmId)
        .eq('client_id', clientId)
        .eq('identifier_type', 'tax_registration')
        .isFilter('archived_at', null);
    final normalized = value.trim().replaceAll(RegExp(r'\\s+'), '');
    if (normalized.isEmpty) {
      for (final row in existing) {
        await _db.from('client_identifiers').update({'archived_at': DateTime.now().toUtc().toIso8601String()}).eq('id', row['id']);
      }
      return;
    }
    if (existing.isEmpty) {
      await _db.from('client_identifiers').insert({
        'firm_id': widget.firmId, 'client_id': clientId, 'identifier_type': 'tax_registration',
        'identifier_value': value.trim(), 'normalized_value': normalized, 'label': 'Tax registration number',
      });
    } else {
      await _db.from('client_identifiers').update({
        'identifier_value': value.trim(), 'normalized_value': normalized,
      }).eq('id', existing.first['id']);
    }
  }

  Future<void> _saveClientAssignments(String clientId, List<String> memberIds) async {
    final active = await _db.from('client_assignments').select('id')
        .eq('firm_id', widget.firmId).eq('client_id', clientId).isFilter('ended_at', null);
    for (final assignment in active) {
      await _db.from('client_assignments').update({
        'ended_at': DateTime.now().toUtc().toIso8601String(),
        'ended_by_membership_id': widget.membershipId,
        'end_reason': 'Client responsibilities updated in TaxOS',
      }).eq('id', assignment['id']);
    }
    for (var i = 0; i < memberIds.length; i++) {
      await _db.from('client_assignments').insert({
        'firm_id': widget.firmId, 'client_id': clientId, 'member_id': memberIds[i],
        'assignment_role': i == 0 ? 'primary' : 'supporting',
        'assigned_by_membership_id': widget.membershipId,
      });
    }
  }

  Future<void> _editClient(Map<String, dynamic> client) async {
    final members = await _membersFuture;
    if (!mounted) return;
    final draft = await showDialog<_ClientDraft>(
      context: context,
      builder: (_) => _ClientDialog(
        locale: widget.locale,
        members: members,
        currentMembershipId: widget.membershipId,
        client: client,
      ),
    );
    if (draft == null) return;
    try {
      final clientId = client['id'] as String;
      final updated = await _db.from('clients').update({
        'client_type': draft.type,
        'display_name': draft.name,
        'legal_form': _emptyToNull(draft.legalForm),
        'investment_authority': _emptyToNull(draft.investmentAuthority),
        'commercial_register_number': _emptyToNull(draft.commercialRegister),
        'business_activity': _emptyToNull(draft.activity),
        'address': {'line1': draft.address},
        'email': _emptyToNull(draft.email),
        'phone': _emptyToNull(draft.phone),
        'notes': _emptyToNull(draft.notes),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('firm_id', widget.firmId)
        .eq('id', clientId)
        .select('id, display_name, updated_at')
        .maybeSingle();

      if (updated == null) {
        throw Exception(tr(
          'لم يتم تحديث أي سجل. تحقق من صلاحية تعديل العميل وأنه تابع لمكتبك.',
          'No client row was updated. Check your permission and that this client belongs to your office.',
        ));
      }

      await _saveTaxRegistrationNumber(clientId, draft.taxId);
      await _saveClientAssignments(clientId, draft.responsibleMembershipIds);

      if (!mounted) return;
      _refresh();
      _showMessage(tr('تم حفظ بيانات العميل والمسؤولين بنجاح.', 'Client details and responsible members saved successfully.'));
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(
        '${error.message} (code: ${error.code ?? 'unknown'})',
        isError: true,
      );
    } catch (error) {
      if (mounted) _showMessage(error.toString(), isError: true);
    }
  }

  Future<void> _openClientDetails(Map<String, dynamic> client) async {
    try {
      final clientId = client['id'] as String;
      final freshRows = await _db.from('clients')
          .select('id, client_type, display_name, legal_name, legal_form, investment_authority, commercial_register_number, business_activity, address, email, phone, notes, created_at, updated_at')
          .eq('firm_id', widget.firmId)
          .eq('id', clientId)
          .limit(1);
      if (freshRows.isEmpty) {
        throw Exception(tr('تعذر العثور على بيانات العميل.', 'Client record could not be found.'));
      }
      final details = Map<String, dynamic>.from(freshRows.first);

      final taxRows = await _db.from('client_identifiers')
          .select('identifier_value')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .eq('identifier_type', 'tax_registration')
          .isFilter('archived_at', null)
          .limit(1);
      details['tax_registration_number'] = taxRows.isEmpty ? null : taxRows.first['identifier_value'];

      final docs = await _db.from('client_documents')
          .select('id, title, original_file_name, storage_path, category, created_at')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .isFilter('archived_at', null)
          .order('created_at', ascending: false);

      final activityRows = await _db.from('client_activity_events')
          .select('id, event_type, title_ar, title_en, description, actor_membership_id, occurred_at, metadata')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .order('occurred_at', ascending: false)
          .limit(100);

      final tasks = await _db.from('work_items')
          .select('id, title, status, due_at, assignee_membership_id, reviewer_membership_id, priority, tax_filing_period_id')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .isFilter('archived_at', null)
          .order('due_at');

      final engagements = await _db.from('client_engagements')
          .select('id, service_area, engagement_type, title, reference_number, status, due_date')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .order('updated_at', ascending: false);

      final obligations = await _db.from('client_tax_obligations')
          .select('id, obligation_id, effective_from, notes')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .eq('is_active', true);
      final catalogue = await _db.from('tax_obligation_catalog')
          .select('id, name_ar, name_en, frequency')
          .eq('is_active', true);
      final filingPeriods = await _db.from('tax_filing_periods')
          .select('id, client_tax_obligation_id, period_start, period_end, due_date, status, assignee_membership_id, reviewer_membership_id')
          .eq('firm_id', widget.firmId)
          .eq('client_id', clientId)
          .order('due_date');
      final obligationNames = {
        for (final item in catalogue)
          item['id'] as String: _isArabic ? item['name_ar'] as String : item['name_en'] as String,
      };
      final obligationIdByClientLink = {
        for (final item in obligations) item['id'] as String: item['obligation_id'] as String,
      };

      final members = await _membersFuture;
      final names = {
        for (final m in members)
          m['membership_id'] as String: m['display_name'] as String,
      };
      final responsibleIds = (client['responsible_membership_ids'] as List?)?.cast<String>() ?? [];

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
          insetPadding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 1080,
            height: MediaQuery.sizeOf(dialogContext).height * 0.86,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 18, 16, 12),
                  child: Row(
                    children: [
                      const CircleAvatar(radius: 24, child: Icon(Icons.business_outlined)),
                      const SizedBox(width: 12),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(details['display_name'] as String, style: Theme.of(dialogContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                          Text(tr('ملف العميل الكامل', 'Complete client profile')),
                        ],
                      )),
                      if (_canManage)
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(dialogContext);
                            _editClient({...client, ...details, 'responsible_membership_ids': responsibleIds});
                          },
                          icon: const Icon(Icons.edit_outlined),
                          label: Text(tr('تعديل البيانات', 'Edit details')),
                        ),
                      IconButton(
                        tooltip: tr('إغلاق', 'Close'),
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _profileSection(tr('البيانات الأساسية والقانونية', 'General and legal information'), [
                          _detailLine(tr('اسم العميل', 'Client name'), details['display_name']?.toString() ?? ''),
                          _detailLine(tr('الاسم القانوني', 'Legal name'), details['legal_name']?.toString() ?? ''),
                          _detailLine(tr('نوع العميل', 'Client type'), details['client_type']?.toString() == 'individual' ? tr('فرد', 'Individual') : tr('منشأة / شركة', 'Business entity')),
                          _detailLine(tr('الشكل القانوني', 'Legal form'), details['legal_form']?.toString() ?? ''),
                          _detailLine(tr('هيئة الاستثمار', 'Investment authority'), details['investment_authority']?.toString() ?? ''),
                          _detailLine(tr('رقم السجل التجاري', 'Commercial register'), details['commercial_register_number']?.toString() ?? ''),
                          _detailLine(tr('رقم التسجيل الضريبي', 'Tax registration number'), details['tax_registration_number']?.toString() ?? ''),
                          _detailLine(tr('النشاط', 'Business activity'), details['business_activity']?.toString() ?? ''),
                          _detailLine(tr('العنوان', 'Address'), (details['address'] as Map?)?['line1']?.toString() ?? ''),
                          _detailLine(tr('الهاتف', 'Phone'), details['phone']?.toString() ?? ''),
                          _detailLine(tr('البريد الإلكتروني', 'Email'), details['email']?.toString() ?? ''),
                          _detailLine(tr('ملاحظات', 'Notes'), details['notes']?.toString() ?? ''),
                          _detailLine(tr('تاريخ إنشاء الملف', 'Created at'), details['created_at']?.toString() ?? ''),
                          _detailLine(tr('آخر تحديث', 'Last updated'), details['updated_at']?.toString() ?? ''),
                        ]),
                        const SizedBox(height: 18),
                        _profileSection(tr('ملخص الموقف الحالي', 'Current status summary'), [
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              _profileMetric(
                                tr('إجمالي المهام', 'Total tasks'),
                                '${tasks.length}',
                                Icons.task_alt_outlined,
                              ),
                              _profileMetric(
                                tr('مهام مفتوحة', 'Open tasks'),
                                '${tasks.where((task) => !{'completed', 'cancelled'}.contains(task['status'])).length}',
                                Icons.pending_actions_outlined,
                              ),
                              _profileMetric(
                                tr('مهام متأخرة', 'Overdue tasks'),
                                '${tasks.where((task) => _isOverdueTimestamp(task['due_at']) && !{'completed', 'cancelled'}.contains(task['status'])).length}',
                                Icons.warning_amber_outlined,
                              ),
                              _profileMetric(
                                tr('فترات إقرار مفتوحة', 'Open filing periods'),
                                '${filingPeriods.where((period) => !{'filed', 'paid', 'closed'}.contains(period['status'])).length}',
                                Icons.receipt_long_outlined,
                              ),
                              _profileMetric(
                                tr('إقرارات متأخرة', 'Overdue filings'),
                                '${filingPeriods.where((period) => _isBeforeToday(period['due_date']) && !{'filed', 'paid', 'closed'}.contains(period['status'])).length}',
                                Icons.event_busy_outlined,
                              ),
                            ],
                          ),
                        ]),
                        const SizedBox(height: 18),
                        ClientPortalCredentialsPanel(
                          locale: widget.locale,
                          firmId: widget.firmId,
                          clientId: clientId,
                          membershipId: widget.membershipId,
                          canView: _canManage || responsibleIds.contains(widget.membershipId),
                          canManage: _canManage,
                        ),
                        const SizedBox(height: 18),
                        _profileSection(tr('المسؤولون عن العميل', 'Assigned team members'), [
                          if (responsibleIds.isEmpty) Text(tr('لم يتم تعيين مسؤولين بعد.', 'No team members assigned yet.')),
                          for (final id in responsibleIds)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.person_outline),
                              title: Text(names[id] ?? tr('عضو غير معروف', 'Unknown member')),
                              subtitle: Text(id == (client['responsible_membership_id'] as String?) ? tr('المسؤول الأساسي', 'Primary assignee') : tr('مسؤول مساعد', 'Supporting assignee')),
                            ),
                        ]),
                        const SizedBox(height: 18),
                        _profileSection(tr('الالتزامات الضريبية', 'Tax obligations'), [
                          if (obligations.isEmpty) Text(tr('لا توجد التزامات ضريبية مرتبطة بهذا العميل.', 'No tax obligations linked to this client.')),
                          for (final item in obligations)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.receipt_long_outlined),
                              title: Text(obligationNames[item['obligation_id']] ?? tr('التزام غير معروف', 'Unknown obligation')),
                              subtitle: Text(tr('ساري من: ', 'Effective from: ') + (item['effective_from']?.toString() ?? '') + ((item['notes'] as String?)?.isNotEmpty == true ? ' • ${item['notes']}' : '')),
                            ),
                        ]),
                        const SizedBox(height: 18),
                        _profileSection(tr('فترات الإقرارات الضريبية', 'Tax filing periods'), [
                          if (filingPeriods.isEmpty)
                            Text(tr('لا توجد فترات إقرار مسجلة لهذا العميل حتى الآن.', 'No filing periods have been recorded for this client yet.')),
                          for (final period in filingPeriods)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              onTap: () {
                                Navigator.pop(dialogContext);
                                setState(() {
                                  _filingPeriodFilterId = period['id'] as String;
                                  _filingClientFilterId = null;
                                  _selectedIndex = 5;
                                });
                              },
                              leading: const Icon(Icons.receipt_long_outlined),
                              title: Text(
                                obligationNames[obligationIdByClientLink[period['client_tax_obligation_id']]] ??
                                    tr('إقرار ضريبي', 'Tax filing'),
                              ),
                              subtitle: Text([
                                tr('الفترة: ', 'Period: ') + _dateOnly(period['period_start']) + ' – ' + _dateOnly(period['period_end']),
                                tr('الحالة: ', 'Status: ') + _filingStatusLabel(period['status']?.toString()),
                                if (period['due_date'] != null)
                                  tr('موعد الاستحقاق: ', 'Due: ') + _dateOnly(period['due_date']),
                                if (period['assignee_membership_id'] != null)
                                  tr('المسؤول: ', 'Assignee: ') + (names[period['assignee_membership_id']] ?? tr('غير معروف', 'Unknown')),
                                if (period['reviewer_membership_id'] != null)
                                  tr('المراجع: ', 'Reviewer: ') + (names[period['reviewer_membership_id']] ?? tr('غير معروف', 'Unknown')),
                              ].join(' • ')),
                            ),
                        ]),
                        const SizedBox(height: 18),
                        _profileSection(tr('ملفات الأعمال والخدمات', 'Engagements and services'), [
                          Wrap(spacing:10,runSpacing:8,children:[
                            _profileMetric(tr('إجمالي الملفات','Total engagements'),engagements.length.toString(),Icons.folder_shared_outlined),
                            _profileMetric(tr('ملفات مفتوحة','Open engagements'),engagements.where((e)=>!{'completed','cancelled'}.contains(e['status'])).length.toString(),Icons.pending_actions_outlined),
                          ]),
                          if(engagements.isEmpty)Text(tr('لا توجد ملفات أعمال لهذا العميل حتى الآن.','No engagements have been opened for this client yet.')),
                          for(final engagement in engagements)
                            ListTile(
                              dense:true,
                              contentPadding:EdgeInsets.zero,
                              leading:const Icon(Icons.folder_shared_outlined),
                              title:Text(engagement['title'] as String,style:const TextStyle(fontWeight:FontWeight.w700)),
                              subtitle:Text([
                                _serviceAreaLabel(engagement['service_area'] as String),
                                _engagementTypeLabel(engagement['engagement_type'] as String),
                                _engagementStatusLabel(engagement['status'] as String),
                                if(engagement['reference_number']!=null)tr('مرجع: ','Ref: ')+engagement['reference_number'].toString(),
                                if(engagement['due_date']!=null)tr('استحقاق: ','Due: ')+engagement['due_date'].toString(),
                              ].join(' • ')),
                              trailing:const Icon(Icons.open_in_new),
                              onTap:(){
                                Navigator.pop(dialogContext);
                                setState(() {
                                  _engagementClientFilterId=clientId;
                                  _selectedWorkspaceIndex=4;
                                  _selectedIndex=13;
                                });
                              },
                            ),
                          if(engagements.isNotEmpty)Align(alignment:AlignmentDirectional.centerEnd,child:TextButton.icon(
                            onPressed:(){
                              Navigator.pop(dialogContext);
                              setState(() {
                                _engagementClientFilterId=clientId;
                                _selectedWorkspaceIndex=4;
                                _selectedIndex=13;
                              });
                            },
                            icon:const Icon(Icons.arrow_forward),
                            label:Text(tr('عرض كل ملفات العميل','View all client engagements')),
                          )),
                        ]),
                        const SizedBox(height:18),
                        _profileSection(tr('مهام العميل', 'Client tasks'), [
                          if (tasks.isEmpty) Text(tr('لا توجد مهام مسجلة لهذا العميل.', 'No tasks recorded for this client.')),
                          for (final task in tasks)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              onTap: () {
                                Navigator.pop(dialogContext);
                                setState(() {
                                  _selectedTaskId = task['id'] as String;
                                  _selectedIndex = 2;
                                  _selectedWorkspaceIndex = 2;
                                });
                              },
                              leading: const Icon(Icons.task_alt_outlined),
                              title: Text(task['title'] as String),
                              subtitle: Text([
                                tr('الحالة: ', 'Status: ') + _workStatusLabel(task['status']?.toString()),
                                if (task['due_at'] != null) tr('الاستحقاق: ', 'Due: ') + (task['due_at'] as String).substring(0, 10),
                                if (task['assignee_membership_id'] != null) tr('المسؤول: ', 'Assignee: ') + (names[task['assignee_membership_id']] ?? ''),
                              ].join(' • ')),
                            ),
                        ]),
                        const SizedBox(height: 18),
                        _profileSection(tr('مستندات العميل', 'Client documents'), [
                          if (docs.isEmpty) Text(tr('لا توجد مستندات لهذا العميل.', 'No documents for this client yet.')),
                          for (final doc in docs)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.insert_drive_file_outlined),
                              title: Text(doc['original_file_name'] as String? ?? doc['title'] as String),
                              subtitle: Text([
                                doc['title'] as String,
                                if (doc['category'] != null) doc['category'] as String,
                              ].join(' • ')),
                              trailing: IconButton(
                                icon: const Icon(Icons.open_in_new),
                                tooltip: tr('فتح الملف', 'Open file'),
                                onPressed: doc['storage_path'] == null ? null : () async {
                                  try {
                                    final url = await Supabase.instance.client.storage
                                      .from('taxos-client-documents')
                                      .createSignedUrl(doc['storage_path'] as String, 60);
                                    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                                  } catch (error) {
                                    if (mounted) _showMessage(error.toString(), isError: true);
                                  }
                                },
                              ),
                            ),
                        ]),
                        const SizedBox(height: 18),
                        _profileSection(tr('سجل النشاط والمتابعة', 'Activity and audit history'), [
                          if (activityRows.isEmpty)
                            Text(tr('لا توجد أنشطة مسجلة حتى الآن.', 'No activity has been recorded yet.')),
                          for (final activity in activityRows)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.history_outlined),
                              title: Text(_isArabic
                                  ? activity['title_ar'] as String
                                  : activity['title_en'] as String),
                              subtitle: Text([
                                if ((activity['description'] as String?)?.isNotEmpty == true)
                                  activity['description'] as String,
                                if ((activity['metadata'] as Map?)?['member_id'] != null)
                                  tr('المسؤول: ', 'Assigned member: ') +
                                      (names[(activity['metadata'] as Map)['member_id']] ??
                                          tr('عضو بالفريق', 'Team member')),
                                if ((activity['metadata'] as Map?)?['new_assignee'] != null)
                                  tr('المسؤول الجديد: ', 'New assignee: ') +
                                      (names[(activity['metadata'] as Map)['new_assignee']] ??
                                          tr('عضو بالفريق', 'Team member')),
                                if ((activity['metadata'] as Map?)?['new_reviewer'] != null)
                                  tr('المراجع الجديد: ', 'New reviewer: ') +
                                      (names[(activity['metadata'] as Map)['new_reviewer']] ??
                                          tr('عضو بالفريق', 'Team member')),
                                if (activity['actor_membership_id'] != null)
                                  tr('بواسطة: ', 'By: ') +
                                      (names[activity['actor_membership_id']] ??
                                          tr('عضو بالفريق', 'Team member')),
                                if (activity['occurred_at'] != null)
                                  DateTime.parse(activity['occurred_at'] as String)
                                      .toLocal()
                                      .toString()
                                      .substring(0, 16)
                                      .replaceFirst('T', ' '),
                              ].join(' • ')),
                            ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } on PostgrestException catch (error) {
      if (mounted) _showMessage('${error.message} (code: ${error.code ?? 'unknown'})', isError: true);
    } catch (error) {
      if (mounted) _showMessage(error.toString(), isError: true);
    }
  }

  bool _isOverdueTimestamp(dynamic value) {
    if (value == null) return false;
    final due = DateTime.tryParse(value.toString());
    return due != null && due.isBefore(DateTime.now());
  }

  bool _isBeforeToday(dynamic value) {
    if (value == null) return false;
    final date = value.toString();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    return date.length >= 10 && date.substring(0, 10).compareTo(today) < 0;
  }

  String _dateOnly(dynamic value) {
    if (value == null) return '';
    final date = value.toString();
    return date.length >= 10 ? date.substring(0, 10) : date;
  }

  String _workStatusLabel(String? status) => switch (status) {
    'todo' => tr('لم تبدأ', 'To do'),
    'in_progress' => tr('قيد التنفيذ', 'In progress'),
    'ready_for_review' => tr('بانتظار المراجعة', 'Ready for review'),
    'completed' => tr('مكتملة', 'Completed'),
    'cancelled' => tr('ملغاة', 'Cancelled'),
    _ => status ?? tr('غير محدد', 'Not set'),
  };

  String _filingStatusLabel(String? status) => switch (status) {
    'not_started' => tr('لم يبدأ', 'Not started'),
    'in_progress' => tr('قيد التنفيذ', 'In progress'),
    'ready_for_review' => tr('بانتظار المراجعة', 'Ready for review'),
    'filed' => tr('تم التقديم', 'Filed'),
    'paid' => tr('تم السداد', 'Paid'),
    'closed' => tr('مغلق', 'Closed'),
    _ => status ?? tr('غير محدد', 'Not set'),
  };

  String _serviceAreaLabel(String area) => switch (area) {
    'accounting' => tr('المحاسبة', 'Accounting'),
    'audit' => tr('المراجعة', 'Audit'),
    'tax' => tr('الضرائب', 'Tax'),
    'corporate' => tr('تأسيس وتعديل الشركات', 'Corporate'),
    _ => area,
  };

  String _engagementTypeLabel(String type) => switch (type) {
    'bookkeeping' => tr('مسك الدفاتر', 'Bookkeeping'),
    'financial_statements' => tr('إعداد القوائم المالية', 'Financial statements'),
    'accounting_advisory' => tr('استشارات محاسبية', 'Accounting advisory'),
    'financial_statement_audit' => tr('مراجعة قوائم مالية', 'Financial statement audit'),
    'limited_review' => tr('فحص محدود', 'Limited review'),
    'agreed_upon_procedures' => tr('إجراءات متفق عليها', 'Agreed-upon procedures'),
    'tax_audit' => tr('فحص ضريبي', 'Tax audit'),
    'tax_registration' => tr('تسجيل ضريبي', 'Tax registration'),
    'appeal' => tr('طعن / تظلم', 'Appeal / objection'),
    'inspection' => tr('حصر / معاينة', 'Inspection'),
    'tax_advisory' => tr('استشارات ضريبية', 'Tax advisory'),
    'company_formation' => tr('تأسيس شركة', 'Company formation'),
    'corporate_amendment' => tr('تعديل شركة', 'Corporate amendment'),
    'commercial_registration' => tr('سجل تجاري', 'Commercial registration'),
    'investment_services' => tr('خدمات هيئة الاستثمار', 'Investment services'),
    'liquidation' => tr('تصفية شركة', 'Liquidation'),
    _ => tr('أخرى', 'Other'),
  };

  String _engagementStatusLabel(String status) => switch (status) {
    'new' => tr('جديد', 'New'),
    'in_progress' => tr('جاري العمل', 'In progress'),
    'waiting_client' => tr('بانتظار العميل', 'Waiting for client'),
    'waiting_authority' => tr('بانتظار المصلحة', 'Waiting for authority'),
    'completed' => tr('مكتمل', 'Completed'),
    'cancelled' => tr('ملغي', 'Cancelled'),
    _ => status,
  };

  Widget _profileMetric(String label, String value, IconData icon) => Container(
    constraints: const BoxConstraints(minWidth: 145),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ],
    ),
  );

  Widget _profileSection(String title, List<Widget> children) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const Divider(),
          ...children,
        ],
      ),
    ),
  );

  Widget _detailLine(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [SizedBox(width: 150, child: Text(label, style: const TextStyle(color: Colors.black54))), Expanded(child: Text(value))],
    ));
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
      builder: (_) => _TaskDialog(locale: widget.locale, clients: clients, members: members, currentMembershipId: widget.membershipId, allowServiceArea: _selectedWorkspaceIndex == 4),
    );
    if (draft == null) return;
    try {
      await _db.from('work_items').insert({
        'firm_id': widget.firmId,
        'client_id': draft.clientId,
        'title': draft.title,
        'service_area': draft.serviceArea,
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

  Future<void> _editTask(Map<String, dynamic> task) async {
    if (!_canManage || task['tax_filing_period_id'] != null) return;
    final clients = await _clientsFuture;
    final members = await _membersFuture;
    if (!mounted || members.isEmpty) return;
    final draft = await showDialog<_TaskDraft>(
      context: context,
      builder: (_) => _TaskDialog(
        locale: widget.locale,
        clients: clients,
        members: members,
        currentMembershipId: widget.membershipId,
        task: task,
        allowServiceArea: _selectedWorkspaceIndex == 4,
      ),
    );
    if (draft == null) return;
    final assignmentChanged =
        task['assignee_membership_id'] != draft.assigneeId ||
        task['reviewer_membership_id'] != draft.reviewerId;
    try {
      final updated = await _db.from('work_items').update({
        'title': draft.title,
        'service_area': draft.serviceArea,
        'priority': draft.priority,
        'assignee_membership_id': draft.assigneeId,
        'reviewer_membership_id': draft.reviewerId,
        'due_at': draft.dueAt == null
            ? null
            : DateTime.utc(
                draft.dueAt!.year,
                draft.dueAt!.month,
                draft.dueAt!.day,
              ).toIso8601String(),
        'updated_by_membership_id': widget.membershipId,
        if (assignmentChanged)
          'assignment_change_reason': 'Reassigned from TaxOS task screen',
      }).eq('firm_id', widget.firmId).eq('id', task['id'])
        .select('id')
        .maybeSingle();
      if (updated == null) {
        throw Exception(tr('لم يتم تحديث المهمة. تحقق من صلاحياتك.', 'Task was not updated. Check your permissions.'));
      }
      if (!mounted) return;
      _refresh();
      _showMessage(tr('تم حفظ تعديلات المهمة.', 'Task changes saved.'));
    } on PostgrestException catch (error) {
      if (mounted) _showMessage('${error.message} (code: ${error.code ?? 'unknown'})', isError: true);
    } catch (error) {
      if (mounted) _showMessage(error.toString(), isError: true);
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

  Future<void> _reviewTask(Map<String, dynamic> task) async {
    final commentController = TextEditingController();
    try {
      final decision = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('مراجعة المهمة', 'Review task')),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(task['title'] as String? ?? ''),
                const SizedBox(height: 12),
                TextField(
                  controller: commentController,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: tr('ملاحظات المراجعة / سبب الإرجاع', 'Review notes / return reason'),
                    hintText: tr('اكتب سبب الإرجاع عند عدم الاعتماد.', 'A reason is required when returning the task.'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr('إلغاء', 'Cancel')),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'returned'),
              icon: const Icon(Icons.undo),
              label: Text(tr('إرجاع للتعديل', 'Return for changes')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'approved'),
              icon: const Icon(Icons.verified_outlined),
              label: Text(tr('اعتماد', 'Approve')),
            ),
          ],
        ),
      );
      if (decision == null) return;
      final comment = commentController.text.trim();
      if (decision == 'returned' && comment.isEmpty) {
        if (mounted) _showMessage(tr('اكتب سبب الإرجاع قبل المتابعة.', 'Enter a return reason before continuing.'), isError: true);
        return;
      }
      await _db.rpc('review_work_item', params: {
        'p_work_item_id': task['id'],
        'p_decision': decision,
        'p_comment': comment.isEmpty ? null : comment,
      });
      if (!mounted) return;
      _refresh();
      _showMessage(decision == 'approved'
          ? tr('تم اعتماد المهمة وإغلاقها.', 'Task approved and completed.')
          : tr('تم إرجاع المهمة للموظف مع الملاحظات.', 'Task returned to the assignee with notes.'));
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    } finally {
      commentController.dispose();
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
    'task_review_submitted' => tr('مهمة جديدة بانتظار مراجعتك الإدارية', 'A task is awaiting management review'),
    'task_review_returned' => tr('المراجع أعاد المهمة إليك للتعديل', 'The reviewer returned the task for changes'),
    'task_review_approved' => tr('تم اعتماد المهمة من المراجع', 'The reviewer approved the task'),
    'task_due_today' => tr('مهمة مستحقة اليوم', 'Task due today'),
    'task_due_soon' => tr('مهمة مستحقة غدًا', 'Task due tomorrow'),
    'task_overdue' => tr('مهمة متأخرة', 'Overdue task'),
    'filing_due_today' => tr('إقرار مستحق اليوم', 'Filing due today'),
    'filing_due_soon' => tr('إقرار يستحق غدًا', 'Filing due tomorrow'),
    'filing_overdue' => tr('إقرار متأخر', 'Overdue filing'),
    'filing_unassigned_due_today' => tr('إقرار غير مكلف بمسؤول ومستحق اليوم', 'Unassigned filing due today'),
    'filing_unassigned_due_soon' => tr('إقرار غير مكلف بمسؤول ويستحق غدًا', 'Unassigned filing due tomorrow'),
    'filing_unassigned_overdue' => tr('إقرار غير مكلف بمسؤول ومتأخر', 'Unassigned overdue filing'),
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
                        'filing_due_today' => Icons.receipt_long_outlined,
                        'filing_due_soon' => Icons.event_outlined,
                        'filing_overdue' => Icons.warning_amber_rounded,
                        'filing_unassigned_due_today' => Icons.person_off_outlined,
                        'filing_unassigned_due_soon' => Icons.person_off_outlined,
                        'filing_unassigned_overdue' => Icons.warning_amber_rounded,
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
                            final isFilingNotification = notificationType.startsWith('filing_');
                            setState(() {
                              if (isFilingNotification) {
                                _filingPeriodFilterId = row['entity_id'] as String?;
                                _filingClientFilterId = null;
                                _selectedIndex = 5;
                                _selectedWorkspaceIndex = 2;
                              } else {
                                _selectedIndex = 2;
                                _selectedWorkspaceIndex = 2;
                              }
                            });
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
    required this.onEdit,
    required this.onOpenClient,
    required this.onOpenFilings,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;
  final bool canManage;
  final VoidCallback onRefresh;
  final VoidCallback onAdd;
  final Future<void> Function(String clientId, String memberId) onAssign;
  final Future<void> Function(Map<String, dynamic> client) onEdit;
  final Future<void> Function(Map<String, dynamic> client) onOpenClient;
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
            return Card(
              child: Column(
                children: [
                  for (var i = 0; i < clients.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      onTap: () => onOpenClient(clients[i]),
                      leading: CircleAvatar(child: Icon(clients[i]['client_type'] == 'company' ? Icons.business_outlined : Icons.person_outline)),
                      title: Text(clients[i]['display_name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text([
                        if ((clients[i]['legal_form'] as String?)?.isNotEmpty == true) clients[i]['legal_form'] as String,
                        if ((clients[i]['commercial_register_number'] as String?)?.isNotEmpty == true) tr('س.ت: ', 'CR: ') + (clients[i]['commercial_register_number'] as String),
                        if ((clients[i]['phone'] as String?)?.isNotEmpty == true) clients[i]['phone'] as String,
                      ].join(' • ')),
                      trailing: canManage && members.isNotEmpty
                          ? PopupMenuButton<String>(
                              tooltip: tr('تغيير المسؤول', 'Change responsible accountant'),
                              onSelected: (memberId) => onAssign(clients[i]['id'] as String, memberId),
                              itemBuilder: (_) => members.map((m) => PopupMenuItem<String>(
                                value: m['membership_id'] as String,
                                child: Text(m['display_name'] as String),
                              )).toList(),
                              icon: const Icon(Icons.more_vert),
                            )
                          : const Icon(Icons.chevron_right),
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

class _TasksPanel extends StatefulWidget {
  const _TasksPanel({
    required this.locale,
    required this.tasksFuture,
    required this.clientsFuture,
    required this.membersFuture,
    required this.canManage,
    required this.currentMembershipId,
    required this.onRefresh,
    required this.onAdd,
    required this.onEdit,
    required this.onStatusChanged,
    required this.onReview,
    required this.selectedTaskId,
    required this.onClearTaskFilter,
    required this.onOpenFiling,
    this.showAllServiceAreas = false,
  });

  final String locale;
  final Future<List<Map<String, dynamic>>> tasksFuture;
  final Future<List<Map<String, dynamic>>> clientsFuture;
  final Future<List<Map<String, dynamic>>> membersFuture;
  final bool canManage;
  final String currentMembershipId;
  final VoidCallback onRefresh;
  final VoidCallback onAdd;
  final ValueChanged<Map<String, dynamic>> onEdit;
  final Future<void> Function(String id, String status) onStatusChanged;
  final ValueChanged<Map<String, dynamic>> onReview;
  final String? selectedTaskId;
  final VoidCallback onClearTaskFilter;
  final ValueChanged<String> onOpenFiling;
  final bool showAllServiceAreas;

  @override
  State<_TasksPanel> createState() => _TasksPanelState();
}

class _TasksPanelState extends State<_TasksPanel> {
  String _filter = 'all';
  String _serviceAreaFilter = 'all';

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  String _statusLabel(String status) {
    switch (status) {
      case 'todo': return tr('لم تبدأ', 'To do');
      case 'in_progress': return tr('جاري التنفيذ', 'In progress');
      case 'ready_for_review': return tr('جاهزة للمراجعة', 'Ready for review');
      case 'blocked': return tr('متوقفة', 'Blocked');
      case 'completed': return tr('مكتملة', 'Completed');
      default: return status;
    }
  }

  bool _matchesFilter(Map<String, dynamic> task, DateTime today) {
    final status = task['status'] as String? ?? 'todo';
    final dueAt = DateTime.tryParse(task['due_at'] as String? ?? '');
    final dueDay = dueAt == null ? null : DateTime(dueAt.year, dueAt.month, dueAt.day);
    final isOpen = status != 'completed';
    switch (_filter) {
      case 'overdue':
        return isOpen && dueDay != null && dueDay.isBefore(today);
      case 'soon':
        return isOpen && dueDay != null &&
            !dueDay.isBefore(today) &&
            !dueDay.isAfter(today.add(const Duration(days: 7)));
      case 'in_progress':
        return status == 'in_progress';
      case 'review':
        return status == 'ready_for_review';
      case 'completed':
        return status == 'completed';
      default:
        return true;
    }
  }

  Widget _metric(String label, int value, IconData icon, Color color) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(height: 8),
              Text(value.toString(), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              Text(label, style: const TextStyle(fontSize: 11), maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _PanelFrame(
    title: widget.showAllServiceAreas ? tr('مركز المهام', 'Task center') : tr('المهام الضريبية', 'Tax tasks'),
    subtitle: widget.showAllServiceAreas ? tr('جميع مهام المكتب مصنفة حسب القسم، مع متابعة المسؤولين والمواعيد والمراجعات.', 'All office tasks classified by service area, with assignees, deadlines and reviews.') : tr('تابع مهام الضرائب لكل موظف، والمتأخر، والمستحق قريبًا، وما ينتظر المراجعة.', 'Track tax tasks by employee, including overdue work, upcoming deadlines, and items awaiting review.'),
    action: widget.canManage ? FilledButton.icon(onPressed: widget.onAdd, icon: const Icon(Icons.add), label: Text(tr('إضافة مهمة', 'Add task'))) : null,
    child: FutureBuilder<List<Map<String, dynamic>>>(
      future: Future.wait([widget.tasksFuture, widget.clientsFuture, widget.membersFuture]).then((values) => values[0]),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return _ErrorText(error: snapshot.error.toString());
        final allTasks = snapshot.data ?? [];
        final tasks = !widget.showAllServiceAreas
            ? allTasks.where((task) => (task['service_area'] as String? ?? 'tax') == 'tax').toList()
            : _serviceAreaFilter == 'all'
                ? allTasks
                : allTasks.where((task) => (task['service_area'] as String? ?? 'tax') == _serviceAreaFilter).toList();
        return FutureBuilder<List<Map<String, dynamic>>>(
          future: widget.clientsFuture,
          builder: (context, clientSnapshot) {
            if (clientSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            final clients = {for (final c in clientSnapshot.data ?? []) c['id'] as String: c['display_name'] as String};
            return FutureBuilder<List<Map<String, dynamic>>>(
              future: widget.membersFuture,
              builder: (context, memberSnapshot) {
                if (memberSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
                final members = {for (final m in memberSnapshot.data ?? []) m['membership_id'] as String: m['display_name'] as String};
                if (tasks.isEmpty) return _EmptyState(text: tr('لا توجد مهام مسجلة.', 'No tasks have been recorded.'));

                final now = DateTime.now();
                final today = DateTime(now.year, now.month, now.day);
                final overdueCount = tasks.where((t) => _matchesFor(t, 'overdue', today)).length;
                final soonCount = tasks.where((t) => _matchesFor(t, 'soon', today)).length;
                final progressCount = tasks.where((t) => t['status'] == 'in_progress').length;
                final completedCount = tasks.where((t) => t['status'] == 'completed').length;
                final reviewCount = tasks.where((t) => t['status'] == 'ready_for_review').length;
                final visibleTasks = tasks.where((task) => widget.selectedTaskId != null
                  ? task['id'] == widget.selectedTaskId
                  : _matchesFilter(task, today)
                ).toList();

                final groupedTasks = <String, List<Map<String, dynamic>>>{};
                for (final task in visibleTasks) {
                  final memberId = task['assignee_membership_id'] as String? ?? '';
                  groupedTasks.putIfAbsent(memberId, () => []).add(task);
                }
                final groups = groupedTasks.entries.toList()
                  ..sort((a, b) => (members[a.key] ?? '').compareTo(members[b.key] ?? ''));

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        _metric(tr('متأخرة', 'Overdue'), overdueCount, Icons.warning_amber_rounded, Colors.red),
                        _metric(tr('خلال 7 أيام', 'Due in 7 days'), soonCount, Icons.event_available_outlined, Colors.orange),
                      ],
                    ),
                    Row(
                      children: [
                        _metric(tr('جاري التنفيذ', 'In progress'), progressCount, Icons.pending_actions_outlined, Colors.blue),
                        _metric(tr('مكتملة', 'Completed'), completedCount, Icons.task_alt, Colors.green),
                      ],
                    ),
                    Row(
                      children: [
                        _metric(tr('بانتظار المراجعة', 'Awaiting review'), reviewCount, Icons.fact_check_outlined, Colors.deepPurple),
                        const Expanded(child: SizedBox()),
                      ],
                    ),
                    if (widget.selectedTaskId != null) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(child: Text(
                              tr('عرض المهمة المحددة من ملف العميل', 'Showing the task selected from the client profile'),
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            )),
                            TextButton.icon(
                              onPressed: widget.onClearTaskFilter,
                              icon: const Icon(Icons.clear),
                              label: Text(tr('عرض كل المهام', 'Show all tasks')),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (widget.showAllServiceAreas) ...[
                      const SizedBox(height: 8),
                      Text(tr('القسم', 'Service area'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final item in [
                            ('all', tr('كل الأقسام', 'All areas')),
                            ('accounting', tr('المحاسبة', 'Accounting')),
                            ('audit', tr('المراجعة', 'Audit')),
                            ('tax', tr('الضرائب', 'Tax')),
                            ('corporate', tr('تأسيس الشركات', 'Corporate')),
                          ])
                            Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: ChoiceChip(label: Text(item.$2), selected: _serviceAreaFilter == item.$1, onSelected: (_) => setState(() => _serviceAreaFilter = item.$1))),
                        ]),
                      ),
                    ],
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final item in [
                            ('all', tr('كل المهام', 'All tasks')),
                            ('overdue', tr('المتأخرة', 'Overdue')),
                            ('soon', tr('المستحقة قريبًا', 'Due soon')),
                            ('in_progress', tr('جاري التنفيذ', 'In progress')),
                            ('review', tr('بانتظار المراجعة', 'Awaiting review')),
                            ('completed', tr('المكتملة', 'Completed')),
                          ])
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: ChoiceChip(
                                label: Text(item.$2),
                                selected: _filter == item.$1,
                                onSelected: (_) => setState(() => _filter = item.$1),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (visibleTasks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(child: Text(tr('لا توجد مهام ضمن هذا التصنيف.', 'No tasks match this filter.'))),
                      ),
                    for (final group in groups)
                      Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          children: [
                            ListTile(
                              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                              title: Text(members[group.key] ?? tr('عضو غير معروف', 'Unknown member'), style: const TextStyle(fontWeight: FontWeight.w800)),
                              subtitle: Text(group.value.length.toString() + ' ' + tr('مهمة', 'tasks')),
                            ),
                            for (final task in group.value) ...[
                              const Divider(height: 1),
                              ListTile(
                                onTap: task['tax_filing_period_id'] != null
                                    ? () => widget.onOpenFiling(task['tax_filing_period_id'] as String)
                                    : null,
                                selected: widget.selectedTaskId == task['id'],
                                title: Text(task['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text([
                                    clients[task['client_id']] ?? '',
                                    if (widget.showAllServiceAreas) tr('القسم: ', 'Area: ') + _serviceAreaLabel(task['service_area'] as String? ?? 'tax'),
                                    if (task['engagement_title'] != null)
                                      tr('ملف العمل: ', 'Engagement: ') + (task['engagement_title'] as String),
                                    if (task['reviewer_membership_id'] != null)
                                      tr('المراجع: ', 'Reviewer: ') + (members[task['reviewer_membership_id']] ?? ''),
                                    if (task['due_at'] != null)
                                      tr('الاستحقاق: ', 'Due: ') + (task['due_at'] as String).substring(0, 10),
                                    if (task['tax_filing_period_id'] != null) tr('مرتبطة بمتابعة إقرار', 'Linked to filing workflow'),
                                    if (task['client_tax_obligation_id'] != null) tr('تم إنشاؤها تلقائيًا من التزام العميل', 'Automatically created from client obligation'),
                                  ].where((s) => s.isNotEmpty).join(' • ')),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.canManage)
                                      IconButton(
                                        tooltip: tr('تعديل وإعادة إسناد', 'Edit and reassign'),
                                        onPressed: task['tax_filing_period_id'] == null ? () => widget.onEdit(task) : null,
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                    if (task['status'] == 'ready_for_review' &&
                                        task['tax_filing_period_id'] == null &&
                                        (widget.canManage || task['reviewer_membership_id'] == widget.currentMembershipId))
                                      IconButton(
                                        tooltip: tr('مراجعة واعتماد المهمة', 'Review and approve task'),
                                        onPressed: () => widget.onReview(task),
                                        icon: const Icon(Icons.fact_check_outlined),
                                      ),
                                    PopupMenuButton<String>(
                                      enabled: task['tax_filing_period_id'] == null &&
                                          (widget.canManage ||
                                              task['assignee_membership_id'] == widget.currentMembershipId ||
                                              task['reviewer_membership_id'] == widget.currentMembershipId),
                                      tooltip: tr('تغيير الحالة', 'Change status'),
                                      onSelected: (status) => widget.onStatusChanged(task['id'] as String, status),
                                      itemBuilder: (_) => [
                                        PopupMenuItem(value: 'todo', child: Text(tr('لم تبدأ', 'To do'))),
                                        PopupMenuItem(value: 'in_progress', child: Text(tr('جاري التنفيذ', 'In progress'))),
                                        PopupMenuItem(value: 'ready_for_review', child: Text(tr('جاهزة للمراجعة', 'Ready for review'))),
                                        PopupMenuItem(value: 'blocked', child: Text(tr('متوقفة', 'Blocked'))),
                                        if (widget.canManage || task['reviewer_membership_id'] == null)
                                          PopupMenuItem(value: 'completed', child: Text(tr('مكتملة', 'Completed'))),
                                      ],
                                      child: Chip(label: Text(_statusLabel(task['status'] as String))),
                                    ),
                                  ],
                                ),
                              ),
                              if ((task['review_events'] as List? ?? []).isNotEmpty)
                                ExpansionTile(
                                  dense: true,
                                  tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                                  title: Text(tr('سجل المراجعة', 'Review history')),
                                  children: [
                                    for (final event in (task['review_events'] as List).cast<Map<String, dynamic>>())
                                      ListTile(
                                        dense: true,
                                        leading: Icon(switch (event['action']) {
                                          'approved' => Icons.verified_outlined,
                                          'returned' => Icons.undo,
                                          _ => Icons.send_outlined,
                                        }),
                                        title: Text(switch (event['action']) {
                                          'approved' => tr('تم اعتماد المهمة', 'Task approved'),
                                          'returned' => tr('تم إرجاع المهمة', 'Task returned'),
                                          _ => tr('تم إرسال المهمة للمراجعة', 'Submitted for review'),
                                        }),
                                        subtitle: Text([
                                          members[event['actor_membership_id']] ?? tr('عضو بالفريق', 'Team member'),
                                          (event['created_at'] as String? ?? '').replaceFirst('T', ' ').split('.').first,
                                          if ((event['comment'] as String? ?? '').trim().isNotEmpty) event['comment'] as String,
                                        ].join(' • ')),
                                      ),
                                  ],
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

  String _serviceAreaLabel(String area) => switch (area) {
    'accounting' => tr('المحاسبة', 'Accounting'),
    'audit' => tr('المراجعة', 'Audit'),
    'tax' => tr('الضرائب', 'Tax'),
    'corporate' => tr('تأسيس وتعديلات الشركات', 'Corporate formation & amendments'),
    _ => area,
  };

  bool _matchesFor(Map<String, dynamic> task, String filter, DateTime today) {
    final status = task['status'] as String? ?? 'todo';
    final dueAt = DateTime.tryParse(task['due_at'] as String? ?? '');
    final dueDay = dueAt == null ? null : DateTime(dueAt.year, dueAt.month, dueAt.day);
    final isOpen = status != 'completed';
    if (filter == 'overdue') return isOpen && dueDay != null && dueDay.isBefore(today);
    if (filter == 'soon') return isOpen && dueDay != null && !dueDay.isBefore(today) && !dueDay.isAfter(today.add(const Duration(days: 7)));
    return false;
  }
}

class _ClientDraft {
  const _ClientDraft({required this.name, required this.legalName, required this.type, required this.taxId, required this.phone, required this.email, required this.notes, required this.legalForm, required this.investmentAuthority, required this.commercialRegister, required this.address, required this.activity, required this.responsibleMembershipIds});
  final String name, legalName, type, taxId, phone, email, notes, legalForm, investmentAuthority, commercialRegister, address, activity;
  final List<String> responsibleMembershipIds;
}

class _ClientDialog extends StatefulWidget {
  const _ClientDialog({required this.locale, required this.members, required this.currentMembershipId, this.client});
  final String locale;
  final List<Map<String, dynamic>> members;
  final String currentMembershipId;
  final Map<String, dynamic>? client;
  @override
  State<_ClientDialog> createState() => _ClientDialogState();
}

class _ClientDialogState extends State<_ClientDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _legalName, _tax, _phone, _email, _notes, _commercialRegister, _address, _activity;
  late String _type, _legalForm, _authority;
  late final Set<String> _responsibles;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  static const _forms = ['منشأة فردية', 'شركة تضامن', 'شركة توصية بسيطة', 'شركة شخص واحد', 'شركة ذات مسئولية محدودة', 'شركة مساهمة'];
  static const _authorities = ['الإسكندرية', 'القاهرة', '6 أكتوبر'];

  @override
  void initState() {
    super.initState();
    final c = widget.client;
    final address = c?['address'];
    _name = TextEditingController(text: c?['display_name'] as String? ?? '');
    _legalName = TextEditingController(text: c?['legal_name'] as String? ?? '');
    _tax = TextEditingController(text: c?['tax_registration_number'] as String? ?? '');
    _phone = TextEditingController(text: c?['phone'] as String? ?? '');
    _email = TextEditingController(text: c?['email'] as String? ?? '');
    _notes = TextEditingController(text: c?['notes'] as String? ?? '');
    _commercialRegister = TextEditingController(text: c?['commercial_register_number'] as String? ?? '');
    _address = TextEditingController(text: address is Map ? address['line1']?.toString() ?? '' : '');
    _activity = TextEditingController(text: c?['business_activity'] as String? ?? '');
    _type = c?['client_type'] as String? ?? 'company';
    _legalForm = c?['legal_form'] as String? ?? '';
    _authority = c?['investment_authority'] as String? ?? '';
    _responsibles = Set<String>.from((c?['responsible_membership_ids'] as List?)?.cast<String>() ?? [widget.currentMembershipId]);
  }

  @override
  void dispose() { _name.dispose(); _legalName.dispose(); _tax.dispose(); _phone.dispose(); _email.dispose(); _notes.dispose(); _commercialRegister.dispose(); _address.dispose(); _activity.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr(widget.client == null ? 'إضافة عميل جديد' : 'تعديل بيانات العميل', widget.client == null ? 'Add client' : 'Edit client')),
    content: SizedBox(width: 560, child: Form(key: _form, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextFormField(controller: _name, decoration: InputDecoration(labelText: tr('اسم العميل / المنشأة', 'Client / entity name')), validator: (v) => v == null || v.trim().isEmpty ? tr('هذا الحقل مطلوب', 'Required') : null),
      const SizedBox(height: 10),
      TextFormField(controller: _legalName, decoration: InputDecoration(labelText: tr('الاسم القانوني (إن وجد)', 'Registered legal name (optional)'))),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: _type, decoration: InputDecoration(labelText: tr('صفة العميل', 'Client category')), items: [DropdownMenuItem(value: 'company', child: Text(tr('منشأة / شركة', 'Business entity'))), DropdownMenuItem(value: 'individual', child: Text(tr('فرد', 'Individual')))], onChanged: (v) => setState(() => _type = v ?? 'company')),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: _forms.contains(_legalForm) ? _legalForm : null, decoration: InputDecoration(labelText: tr('نوع الكيان القانوني', 'Legal entity type')), items: _forms.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _legalForm = v ?? '')),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: _authorities.contains(_authority) ? _authority : null, decoration: InputDecoration(labelText: tr('هيئة الاستثمار', 'Investment authority')), items: _authorities.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _authority = v ?? '')),
      const SizedBox(height: 10),
      TextFormField(controller: _commercialRegister, decoration: InputDecoration(labelText: tr('رقم السجل التجاري', 'Commercial registration number'))),
      const SizedBox(height: 10),
      TextFormField(controller: _tax, decoration: InputDecoration(labelText: tr('رقم التسجيل الضريبي (اختياري)', 'Tax registration number (optional)'))),
      const SizedBox(height: 10),
      TextFormField(controller: _address, decoration: InputDecoration(labelText: tr('العنوان', 'Address'))),
      const SizedBox(height: 10),
      TextFormField(controller: _activity, maxLines: 2, decoration: InputDecoration(labelText: tr('النشاط', 'Business activity'))),
      const SizedBox(height: 10),
      TextFormField(controller: _phone, decoration: InputDecoration(labelText: tr('الهاتف (اختياري)', 'Phone (optional)'))),
      const SizedBox(height: 10),
      TextFormField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: tr('البريد الإلكتروني (اختياري)', 'Email (optional)'))),
      const SizedBox(height: 10),
      TextFormField(controller: _notes, maxLines: 2, decoration: InputDecoration(labelText: tr('ملاحظات', 'Notes'))),
      const Divider(height: 24),
      Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('المسؤولون عن العميل (يمكن اختيار أكثر من شخص)', 'Responsible members (select multiple)'), style: const TextStyle(fontWeight: FontWeight.w800))),
      for (final member in widget.members) CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: _responsibles.contains(member['membership_id']), title: Text(member['display_name'] as String), onChanged: (v) => setState(() { final id = member['membership_id'] as String; if (v == true) { _responsibles.add(id); } else { _responsibles.remove(id); } })),
    ])))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: () { if (!_form.currentState!.validate()) return; Navigator.pop(context, _ClientDraft(
        name: _name.text.trim(), legalName: _legalName.text.trim(), type: _type, taxId: _tax.text.trim(), phone: _phone.text.trim(), email: _email.text.trim(), notes: _notes.text.trim(),
        legalForm: _legalForm, investmentAuthority: _authority, commercialRegister: _commercialRegister.text.trim(), address: _address.text.trim(), activity: _activity.text.trim(), responsibleMembershipIds: _responsibles.toList(),
      )); }, child: Text(tr('حفظ', 'Save'))),
    ],
  );
}


class _TaskDraft {
  const _TaskDraft(this.title, this.clientId, this.assigneeId, this.reviewerId, this.dueAt, this.priority, this.serviceArea);
  final String title;
  final String clientId;
  final String assigneeId;
  final String? reviewerId;
  final DateTime? dueAt;
  final String priority;
  final String serviceArea;
}

class _TaskDialog extends StatefulWidget {
  const _TaskDialog({
    required this.locale,
    required this.clients,
    required this.members,
    required this.currentMembershipId,
    this.task,
    this.allowServiceArea = false,
  });
  final String locale;
  final List<Map<String, dynamic>> clients;
  final List<Map<String, dynamic>> members;
  final String currentMembershipId;
  final Map<String, dynamic>? task;
  final bool allowServiceArea;
  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _title;
  late String _clientId;
  late String _assignee;
  String? _reviewer;
  DateTime? _dueAt;
  late String _priority;
  late String _serviceArea;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _title = TextEditingController(text: task?['title'] as String? ?? '');
    _clientId = task?['client_id'] as String? ?? widget.clients.first['id'] as String;
    _assignee = task?['assignee_membership_id'] as String? ?? widget.currentMembershipId;
    _reviewer = task?['reviewer_membership_id'] as String?;
    _dueAt = DateTime.tryParse(task?['due_at'] as String? ?? '');
    _priority = task?['priority'] as String? ?? 'normal';
    _serviceArea = task?['service_area'] as String? ?? 'tax';
    if (!widget.members.any((m) => m['membership_id'] == _assignee)) {
      _assignee = widget.members.first['membership_id'] as String;
    }
    if (_reviewer != null &&
        !widget.members.any((m) => m['membership_id'] == _reviewer)) {
      _reviewer = null;
    }
  }

  @override
  void dispose() { _title.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr(widget.task == null ? 'إضافة مهمة' : 'تعديل المهمة', widget.task == null ? 'Add task' : 'Edit task')),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(controller: _title, decoration: InputDecoration(labelText: tr('عنوان المهمة', 'Task title')), validator: (v) => (v == null || v.trim().isEmpty) ? tr('هذا الحقل مطلوب', 'Required') : null),
            if (widget.allowServiceArea) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _serviceArea,
                decoration: InputDecoration(labelText: tr('القسم المسؤول عن المهمة', 'Task service area')),
                items: [
                  DropdownMenuItem(value: 'accounting', child: Text(tr('المحاسبة', 'Accounting'))),
                  DropdownMenuItem(value: 'audit', child: Text(tr('المراجعة', 'Audit'))),
                  DropdownMenuItem(value: 'tax', child: Text(tr('الضرائب', 'Tax'))),
                  DropdownMenuItem(value: 'corporate', child: Text(tr('تأسيس وتعديلات الشركات', 'Corporate formation & amendments'))),
                ],
                onChanged: (v) => setState(() => _serviceArea = v ?? 'tax'),
              ),
            ],
            const SizedBox(height: 10),
            if (widget.task == null)
              DropdownButtonFormField<String>(
                initialValue: _clientId,
                decoration: InputDecoration(labelText: tr('العميل', 'Client')),
                items: widget.clients.map((c) => DropdownMenuItem(value: c['id'] as String, child: Text(c['display_name'] as String))).toList(),
                onChanged: (v) => setState(() => _clientId = v ?? _clientId),
              )
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: InputDecorator(
                  decoration: InputDecoration(labelText: tr('العميل', 'Client')),
                  child: Text(widget.clients.firstWhere(
                    (c) => c['id'] == _clientId,
                    orElse: () => {'display_name': tr('عميل غير معروف', 'Unknown client')},
                  )['display_name'] as String),
                ),
              ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('task-assignee-$_assignee'),
              isExpanded: true,
              initialValue: _assignee,
              decoration: InputDecoration(labelText: tr('المسؤول عن التنفيذ', 'Assignee')),
              items: widget.members
                  .where((m) => (m['membership_id'] as String?)?.isNotEmpty == true)
                  .map((m) => DropdownMenuItem<String>(
                        value: m['membership_id'] as String,
                        child: Text((m['display_name'] as String?)?.trim().isNotEmpty == true
                            ? m['display_name'] as String
                            : tr('عضو بالفريق', 'Team member')),
                      ))
                  .toList(),
              onChanged: (v) => setState(() {
                if (v == null) return;
                _assignee = v;
                if (_reviewer == _assignee) _reviewer = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('task-reviewer-$_assignee-${_reviewer ?? 'none'}'),
              isExpanded: true,
              initialValue: _reviewer ?? '__none__',
              decoration: InputDecoration(labelText: tr('المراجع (اختياري)', 'Reviewer (optional)')),
              items: [
                DropdownMenuItem<String>(
                  value: '__none__',
                  child: Text(tr('بدون مراجع', 'No reviewer')),
                ),
                ...widget.members
                    .where((m) => (m['membership_id'] as String?)?.isNotEmpty == true &&
                        m['membership_id'] != _assignee)
                    .map((m) => DropdownMenuItem<String>(
                          value: m['membership_id'] as String,
                          child: Text((m['display_name'] as String?)?.trim().isNotEmpty == true
                              ? m['display_name'] as String
                              : tr('عضو بالفريق', 'Team member')),
                        )),
              ],
              onChanged: (v) => setState(() {
                _reviewer = v == null || v == '__none__' ? null : v;
              }),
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
          Navigator.pop(context, _TaskDraft(_title.text.trim(), _clientId, _assignee, _reviewer, _dueAt, _priority, _serviceArea));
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
