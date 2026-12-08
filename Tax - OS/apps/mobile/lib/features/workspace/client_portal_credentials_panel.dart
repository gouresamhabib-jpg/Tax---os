import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_environment.dart';

class ClientPortalCredentialsPanel extends StatefulWidget {
  const ClientPortalCredentialsPanel({
    required this.locale,
    required this.firmId,
    required this.clientId,
    required this.membershipId,
    required this.canView,
    required this.canManage,
    super.key,
  });

  final String locale;
  final String firmId;
  final String clientId;
  final String membershipId;
  final bool canView;
  final bool canManage;

  @override
  State<ClientPortalCredentialsPanel> createState() =>
      _ClientPortalCredentialsPanelState();
}

class _ClientPortalCredentialsPanelState
    extends State<ClientPortalCredentialsPanel> {
  bool _loading = false;

  bool get _ar => widget.locale == 'ar';
  String _tr(String ar, String en) => _ar ? ar : en;

  Future<void> _openCredentials() async {
    setState(() => _loading = true);
    try {
      final db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
      final result = await db.rpc(
        'get_client_portal_credentials',
        params: {
          'p_firm_id': widget.firmId,
          'p_client_id': widget.clientId,
        },
      );
      if (!mounted) return;
      final initial = result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{};
      final credentials = await showDialog<Map<String, String>>(
        context: context,
        builder: (_) => _PortalCredentialsDialog(
          locale: widget.locale,
          initial: initial,
          readOnly: !widget.canManage,
        ),
      );
      if (credentials == null || !widget.canManage) return;

      await db.rpc(
        'save_client_portal_credentials',
        params: {
          'p_firm_id': widget.firmId,
          'p_client_id': widget.clientId,
          'p_credentials': credentials,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr(
            'تم حفظ بيانات الدخول بصورة مشفرة.',
            'Portal credentials saved in encrypted form.',
          )),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString()),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canView) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.lock_outline),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _tr(
                      'بيانات الدخول للبوابات الإلكترونية',
                      'Electronic portal credentials',
                    ),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _openCredentials,
                  icon: _loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.manage_accounts_outlined),
                  label: Text(
                    widget.canManage
                        ? _tr('إدارة البيانات', 'Manage')
                        : _tr('عرض البيانات', 'View credentials'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _tr(
                widget.canManage
                    ? 'تُعرض كلمات المرور مخفية افتراضيًا. المالك والمديرون يمكنهم العرض والتعديل.'
                    : 'يمكنك عرض بيانات دخول هذا العميل بصفتك مسؤولًا معيّنًا عليه. العرض فقط دون تعديل.',
                widget.canManage
                    ? 'Passwords are hidden by default. Owners and managers can view and edit them.'
                    : 'You can view these credentials because you are assigned to this client. View-only access.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _PortalCredentialsDialog extends StatefulWidget {
  const _PortalCredentialsDialog({
    required this.locale,
    required this.initial,
    required this.readOnly,
  });

  final String locale;
  final Map<String, dynamic> initial;
  final bool readOnly;

  @override
  State<_PortalCredentialsDialog> createState() =>
      _PortalCredentialsDialogState();
}

class _PortalCredentialsDialogState extends State<_PortalCredentialsDialog> {
  late final TextEditingController _invoiceEmail;
  late final TextEditingController _invoicePassword;
  late final TextEditingController _oldUsername;
  late final TextEditingController _oldPassword;
  late final TextEditingController _newUsername;
  late final TextEditingController _newPassword;
  final Set<String> _visible = {};

  bool get _ar => widget.locale == 'ar';
  String _tr(String ar, String en) => _ar ? ar : en;

  @override
  void initState() {
    super.initState();
    String value(String key) => widget.initial[key]?.toString() ?? '';
    _invoiceEmail = TextEditingController(text: value('invoice_email'));
    _invoicePassword = TextEditingController(text: value('invoice_password'));
    _oldUsername = TextEditingController(text: value('old_username'));
    _oldPassword = TextEditingController(text: value('old_password'));
    _newUsername = TextEditingController(text: value('new_username'));
    _newPassword = TextEditingController(text: value('new_password'));
  }

  @override
  void dispose() {
    _invoiceEmail.dispose();
    _invoicePassword.dispose();
    _oldUsername.dispose();
    _oldPassword.dispose();
    _newUsername.dispose();
    _newPassword.dispose();
    super.dispose();
  }

  Widget _field(
    String key,
    TextEditingController controller,
    String arLabel,
    String enLabel, {
    bool secret = false,
    TextInputType? keyboardType,
  }) {
    final visible = _visible.contains(key);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: secret && !visible,
        readOnly: widget.readOnly,
        keyboardType: keyboardType,
        autocorrect: false,
        enableSuggestions: !secret,
        decoration: InputDecoration(
          labelText: _tr(arLabel, enLabel),
          border: const OutlineInputBorder(),
          suffixIcon: secret
              ? IconButton(
                  tooltip: visible
                      ? _tr('إخفاء كلمة المرور', 'Hide password')
                      : _tr('إظهار كلمة المرور', 'Show password'),
                  onPressed: () => setState(() {
                    if (visible) {
                      _visible.remove(key);
                    } else {
                      _visible.add(key);
                    }
                  }),
                  icon: Icon(
                    visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  ),
                )
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_tr(
          'بيانات دخول البوابات الإلكترونية',
          'Electronic portal credentials',
        )),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _tr('منظومة الفاتورة الإلكترونية', 'E-Invoice portal'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                _field(
                  'invoice_email',
                  _invoiceEmail,
                  'البريد الإلكتروني',
                  'Email',
                  keyboardType: TextInputType.emailAddress,
                ),
                _field(
                  'invoice_password',
                  _invoicePassword,
                  'كلمة المرور',
                  'Password',
                  secret: true,
                ),
                const Divider(height: 24),
                Text(
                  _tr('بوابة الضرائب القديمة', 'Old tax portal'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                _field('old_username', _oldUsername, 'اسم المستخدم', 'Username'),
                _field(
                  'old_password',
                  _oldPassword,
                  'كلمة المرور',
                  'Password',
                  secret: true,
                ),
                const Divider(height: 24),
                Text(
                  _tr('بوابة الضرائب الجديدة', 'New tax portal'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                _field('new_username', _newUsername, 'اسم المستخدم', 'Username'),
                _field(
                  'new_password',
                  _newPassword,
                  'كلمة المرور',
                  'Password',
                  secret: true,
                ),
                const SizedBox(height: 4),
                Text(
                  _tr(
                    'يتم حفظ البيانات مشفرة. لا تشارك شاشة البيانات أثناء إظهار كلمات المرور.',
                    'Credentials are encrypted at rest. Avoid screen sharing while passwords are visible.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_tr('إغلاق', 'Close')),
          ),
          if (!widget.readOnly)
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, {
                'invoice_email': _invoiceEmail.text.trim(),
                'invoice_password': _invoicePassword.text,
                'old_username': _oldUsername.text.trim(),
                'old_password': _oldPassword.text,
                'new_username': _newUsername.text.trim(),
                'new_password': _newPassword.text,
              }),
              icon: const Icon(Icons.lock_outline),
              label: Text(_tr('حفظ مشفر', 'Save encrypted')),
            ),
        ],
      );
}
