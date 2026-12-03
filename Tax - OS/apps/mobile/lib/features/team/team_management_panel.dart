import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class TeamManagementPanel extends StatefulWidget {
  const TeamManagementPanel({
    required this.locale,
    required this.firmId,
    required this.role,
    required this.membersFuture,
    super.key,
  });

  final String locale;
  final String firmId;
  final String role;
  final Future<List<Map<String, dynamic>>> membersFuture;

  @override
  State<TeamManagementPanel> createState() => _TeamManagementPanelState();
}

class _TeamManagementPanelState extends State<TeamManagementPanel> {
  late Future<List<Map<String, dynamic>>> _teamFuture;
  bool _busy = false;

  bool get _isArabic => widget.locale == 'ar';
  bool get _canManage => const {'owner', 'admin'}.contains(widget.role);
  bool get _canViewAll => const {'owner', 'admin', 'manager'}.contains(widget.role);
  String tr(String ar, String en) => _isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _teamFuture = _loadTeam();
  }

  Future<List<Map<String, dynamic>>> _loadTeam() async {
    if (!_canViewAll) return widget.membersFuture;
    final result = await Supabase.instance.client.functions.invoke(
      'team-management',
      body: {'action': 'list_team', 'firm_id': widget.firmId},
    );
    final data = result.data;
    if (result.status >= 400 || data is! Map || data['error'] != null) {
      throw Exception(data is Map ? data['error'] : 'Could not load office team');
    }
    return List<Map<String, dynamic>>.from(data['members'] as List);
  }

  void _refresh() {
    setState(() => _teamFuture = _loadTeam());
  }

  Future<void> _invoke(Map<String, dynamic> body) async {
    final result = await Supabase.instance.client.functions.invoke(
      'team-management',
      body: body,
    );
    final data = result.data;
    if (result.status >= 400 || (data is Map && data['error'] != null)) {
      throw Exception(data is Map ? data['error'] : 'Request failed');
    }
  }

  Future<void> _invite() async {
    final draft = await showDialog<_InviteDraft>(
      context: context,
      builder: (_) => _InviteDialog(
        locale: widget.locale,
        allowAdmin: widget.role == 'owner',
      ),
    );
    if (draft == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await Supabase.instance.client.functions.invoke(
        'team-management',
        body: {
          'action': 'invite',
          'firm_id': widget.firmId,
          'email': draft.email,
          'role': draft.role,
        },
      );
      final data = result.data;
      if (result.status >= 400 || (data is Map && data['error'] != null)) {
        throw Exception(data is Map ? data['error'] : 'Invitation failed');
      }
      if (!mounted) return;
      _refresh();
      final sent = data is Map && data['notification_sent'] == true;
      _message(
        sent
            ? tr('تم إرسال دعوة الانضمام بالبريد الإلكتروني.', 'The invitation email was sent.')
            : tr('الحساب موجود بالفعل؛ تمت إضافة الدعوة، وسيتم تفعيلها عند دخول العضو.', 'The account already exists. The pending office invitation will activate when the member signs in.'),
      );
    } catch (error) {
      if (mounted) _message(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _memberAction(Map<String, dynamic> member, String action) async {
    final memberId = member['membership_id'] as String;
    String? role;
    if (action == 'update_role') {
      role = await showDialog<String>(
        context: context,
        builder: (_) => _RoleDialog(
          locale: widget.locale,
          currentRole: member['role'] as String,
          allowAdmin: widget.role == 'owner',
        ),
      );
      if (role == null || !mounted) return;
    } else if (action == 'revoke' || action == 'cancel_invite') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('تأكيد الإجراء', 'Confirm action')),
          content: Text(
            action == 'cancel_invite'
                ? tr('هل تريد إلغاء الدعوة المعلقة؟', 'Cancel this pending invitation?')
                : tr('سيتم إيقاف وصول هذا العضو إلى المكتب. هل تريد المتابعة؟', 'This member will lose access to the office. Continue?'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('إلغاء', 'Back')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('تأكيد', 'Confirm')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      await _invoke({
        'action': action,
        'firm_id': widget.firmId,
        'membership_id': memberId,
        if (role != null) 'role': role,
      });
      if (!mounted) return;
      _refresh();
      _message(tr('تم تحديث صلاحيات العضو.', 'Team access was updated.'));
    } catch (error) {
      if (mounted) _message(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(value),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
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
                        tr('فريق المكتب', 'Office team'),
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tr('إدارة أعضاء المكتب والدعوات وحالة الوصول والصلاحيات.', 'Manage office members, invitations, access status and roles.'),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.black54),
                      ),
                    ],
                  ),
                ),
                if (_canManage)
                  FilledButton.icon(
                    onPressed: _busy ? null : _invite,
                    icon: const Icon(Icons.person_add_alt_1),
                    label: Text(tr('دعوة عضو', 'Invite member')),
                  ),
                IconButton(
                  tooltip: tr('تحديث', 'Refresh'),
                  onPressed: _busy ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (!_canManage)
              _Notice(
                text: tr('يمكنك عرض أعضاء المكتب النشطين. إدارة الدعوات والصلاحيات متاحة لمالك المكتب والمدير فقط.', 'You can view active office members. Invitations and access changes are restricted to the owner and admins.'),
              ),
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _teamFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
                }
                if (snapshot.hasError) {
                  return _TeamMessage(text: snapshot.error.toString(), isError: true);
                }
                final members = snapshot.data ?? [];
                if (members.isEmpty) {
                  return _TeamMessage(text: tr('لا يوجد أعضاء لعرضهم حتى الآن.', 'No office members to display yet.'));
                }
                final active = members.where((m) => m['status'] == 'active').length;
                final pending = members.where((m) => m['status'] == 'invited').length;
                final suspended = members.where((m) => m['status'] == 'suspended').length;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _Count(label: tr('نشط', 'Active'), value: active, icon: Icons.groups_outlined),
                        if (_canViewAll) _Count(label: tr('دعوات معلقة', 'Pending'), value: pending, icon: Icons.mail_outline),
                        if (_canViewAll) _Count(label: tr('موقوف', 'Suspended'), value: suspended, icon: Icons.pause_circle_outline),
                      ],
                    ),
                    const SizedBox(height: 16),
                    ...members.map(_memberCard),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );

  Widget _memberCard(Map<String, dynamic> member) {
    final memberRole = member['role'] as String;
    final status = member['status'] as String;
    final isOwner = memberRole == 'owner';
    final isAdmin = memberRole == 'admin';
    final canEditThisMember = _canManage &&
        !isOwner &&
        member['user_id'] != Supabase.instance.client.auth.currentUser?.id &&
        (!isAdmin || widget.role == 'owner') &&
        status != 'revoked';
    final name = (member['display_name'] as String?)?.trim();
    final email = (member['email'] as String?) ?? '';
    final displayName = (name == null || name.isEmpty) ? email : name;

    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        leading: CircleAvatar(
          child: Text(displayName.isEmpty ? '?' : displayName.characters.first.toUpperCase()),
        ),
        title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (email.isNotEmpty) Text(email),
              Chip(label: Text(_roleLabel(memberRole)), visualDensity: VisualDensity.compact),
              Chip(label: Text(_statusLabel(status)), visualDensity: VisualDensity.compact),
            ],
          ),
        ),
        isThreeLine: true,
        trailing: canEditThisMember
            ? PopupMenuButton<String>(
                onSelected: (action) => _memberAction(member, action),
                itemBuilder: (_) => [
                  if (status != 'revoked')
                    PopupMenuItem(value: 'update_role', child: Text(tr('تغيير الدور', 'Change role'))),
                  if (status == 'active')
                    PopupMenuItem(value: 'suspend', child: Text(tr('إيقاف مؤقت', 'Suspend'))),
                  if (status == 'suspended')
                    PopupMenuItem(value: 'reactivate', child: Text(tr('إعادة تفعيل', 'Reactivate'))),
                  if (status == 'invited')
                    PopupMenuItem(value: 'cancel_invite', child: Text(tr('إلغاء الدعوة', 'Cancel invitation'))),
                  if (status != 'revoked' && status != 'invited')
                    PopupMenuItem(value: 'revoke', child: Text(tr('إلغاء العضوية', 'Revoke access'))),
                ],
              )
            : const Icon(Icons.verified_user_outlined),
      ),
    );
  }

  String _roleLabel(String role) => switch (role) {
    'owner' => tr('مالك المكتب', 'Owner'),
    'admin' => tr('مدير المكتب', 'Admin'),
    'manager' => tr('مدير فريق', 'Team manager'),
    'accountant' => tr('محاسب', 'Accountant'),
    'reviewer' => tr('مراجع', 'Reviewer'),
    'staff' => tr('موظف', 'Staff'),
    'read_only' => tr('عرض فقط', 'Read only'),
    _ => role,
  };

  String _statusLabel(String status) => switch (status) {
    'active' => tr('نشط', 'Active'),
    'invited' => tr('بانتظار قبول الدعوة', 'Invitation pending'),
    'suspended' => tr('موقوف', 'Suspended'),
    'revoked' => tr('ملغاة العضوية', 'Revoked'),
    _ => status,
  };
}

class _InviteDraft {
  const _InviteDraft(this.email, this.role);
  final String email;
  final String role;
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog({required this.locale, required this.allowAdmin});
  final String locale;
  final bool allowAdmin;

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  final _email = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  String _role = 'accountant';

  String tr(String ar, String en) => widget.locale == 'ar' ? ar : en;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('دعوة عضو جديد', 'Invite a team member')),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: tr('البريد الإلكتروني', 'Email address')),
              validator: (value) {
                final email = value?.trim() ?? '';
                return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)
                    ? null
                    : tr('أدخل بريدًا إلكترونيًا صحيحًا.', 'Enter a valid email address.');
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: InputDecoration(labelText: tr('الصلاحية', 'Role')),
              items: [
                if (widget.allowAdmin) DropdownMenuItem(value: 'admin', child: Text(tr('مدير المكتب', 'Admin'))),
                DropdownMenuItem(value: 'manager', child: Text(tr('مدير فريق', 'Team manager'))),
                DropdownMenuItem(value: 'accountant', child: Text(tr('محاسب', 'Accountant'))),
                DropdownMenuItem(value: 'reviewer', child: Text(tr('مراجع', 'Reviewer'))),
                DropdownMenuItem(value: 'staff', child: Text(tr('موظف', 'Staff'))),
                DropdownMenuItem(value: 'read_only', child: Text(tr('عرض فقط', 'Read only'))),
              ],
              onChanged: (value) => setState(() => _role = value ?? 'accountant'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(
        onPressed: () {
          if (_formKey.currentState?.validate() != true) return;
          Navigator.pop(context, _InviteDraft(_email.text.trim(), _role));
        },
        child: Text(tr('إرسال الدعوة', 'Send invitation')),
      ),
    ],
  );
}

class _RoleDialog extends StatefulWidget {
  const _RoleDialog({required this.locale, required this.currentRole, required this.allowAdmin});
  final String locale;
  final String currentRole;
  final bool allowAdmin;

  @override
  State<_RoleDialog> createState() => _RoleDialogState();
}

class _RoleDialogState extends State<_RoleDialog> {
  late String _role = widget.currentRole;
  String tr(String ar, String en) => widget.locale == 'ar' ? ar : en;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('تغيير صلاحية العضو', 'Change member role')),
    content: DropdownButtonFormField<String>(
      initialValue: _role,
      items: [
        if (widget.allowAdmin) DropdownMenuItem(value: 'admin', child: Text(tr('مدير المكتب', 'Admin'))),
        DropdownMenuItem(value: 'manager', child: Text(tr('مدير فريق', 'Team manager'))),
        DropdownMenuItem(value: 'accountant', child: Text(tr('محاسب', 'Accountant'))),
        DropdownMenuItem(value: 'reviewer', child: Text(tr('مراجع', 'Reviewer'))),
        DropdownMenuItem(value: 'staff', child: Text(tr('موظف', 'Staff'))),
        DropdownMenuItem(value: 'read_only', child: Text(tr('عرض فقط', 'Read only'))),
      ],
      onChanged: (value) => setState(() => _role = value ?? _role),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: () => Navigator.pop(context, _role), child: Text(tr('حفظ', 'Save'))),
    ],
  );
}

class _Count extends StatelessWidget {
  const _Count({required this.label, required this.value, required this.icon});
  final String label;
  final int value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: const Color(0xFF176B67)),
          const SizedBox(width: 8),
          Text('$value', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(width: 6),
          Text(label),
        ],
      ),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF5DF),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFF0E0B8)),
    ),
    child: Text(text, style: const TextStyle(color: Color(0xFF725318), fontSize: 13)),
  );
}

class _TeamMessage extends StatelessWidget {
  const _TeamMessage({required this.text, this.isError = false});
  final String text;
  final bool isError;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Text(
        text,
        style: isError ? TextStyle(color: Theme.of(context).colorScheme.error) : null,
      ),
    ),
  );
}
