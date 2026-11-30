import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_environment.dart';

class ClientDocumentsPanel extends StatefulWidget {
  const ClientDocumentsPanel({
    required this.locale,
    required this.firmId,
    required this.membershipId,
    required this.canManage,
    required this.clientsFuture,
    super.key,
  });

  final String locale;
  final String firmId;
  final String membershipId;
  final bool canManage;
  final Future<List<Map<String, dynamic>>> clientsFuture;

  @override
  State<ClientDocumentsPanel> createState() => _ClientDocumentsPanelState();
}

class _ClientDocumentsPanelState extends State<ClientDocumentsPanel> {
  static const _bucket = 'taxos-client-documents';
  static const _maxBytes = 20 * 1024 * 1024;
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<List<Map<String, dynamic>>> _documentsFuture;
  String? _clientFilter;

  bool get _ar => widget.locale == 'ar';
  String tr(String ar, String en) => _ar ? ar : en;

  @override
  void initState() {
    super.initState();
    _loadDocuments();
  }

  void _loadDocuments() {
    _documentsFuture = _db
        .from('client_documents')
        .select(
          'id, client_id, filing_period_id, category, title, original_file_name, '
          'storage_path, mime_type, file_size_bytes, document_date, expires_on, created_at',
        )
        .eq('firm_id', widget.firmId)
        .isFilter('archived_at', null)
        .order('created_at', ascending: false);
  }

  void _refresh() {
    setState(_loadDocuments);
  }

  @override
  Widget build(BuildContext context) {
    return _PanelFrame(
      title: tr('مستندات العملاء', 'Client documents'),
      subtitle: tr(
        'أرشيف مركزي آمن لمستندات العملاء، مرتبط بفترات الإقرارات عند الحاجة.',
        'A secure office archive for client documents, optionally linked to filing periods.',
      ),
      action: FilledButton.icon(
        onPressed: _uploadDocument,
        icon: const Icon(Icons.upload_file_outlined),
        label: Text(tr('رفع مستند', 'Upload document')),
      ),
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: widget.clientsFuture,
        builder: (context, clientSnapshot) {
          if (clientSnapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (clientSnapshot.hasError) {
            return _DocumentError(text: clientSnapshot.error.toString());
          }
          final clients = clientSnapshot.data ?? [];
          final clientNames = {
            for (final client in clients)
              client['id'] as String: client['display_name'] as String,
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String?>(
                value: _clientFilter,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('تصفية حسب العميل', 'Filter by client'),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(tr('كل العملاء', 'All clients')),
                  ),
                  ...clients.map(
                    (client) => DropdownMenuItem<String?>(
                      value: client['id'] as String,
                      child: Text(client['display_name'] as String),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _clientFilter = value),
              ),
              const SizedBox(height: 16),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _documentsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snapshot.hasError) {
                    return _DocumentError(text: snapshot.error.toString());
                  }
                  final documents = (snapshot.data ?? []).where((document) {
                    return _clientFilter == null ||
                        document['client_id'] == _clientFilter;
                  }).toList();
                  if (documents.isEmpty) {
                    return _DocumentEmpty(
                      text: tr(
                        'لا توجد مستندات بعد. ارفع أول مستند للعميل.',
                        'No documents yet. Upload the first client document.',
                      ),
                    );
                  }
                  return Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < documents.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _documentTile(
                            documents[i],
                            clientNames[documents[i]['client_id']] ??
                                tr('عميل مؤرشف', 'Archived client'),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _documentTile(Map<String, dynamic> document, String clientName) {
    final expiry = DateTime.tryParse(document['expires_on'] as String? ?? '');
    final today = DateUtils.dateOnly(DateTime.now());
    final expired = expiry != null && DateUtils.dateOnly(expiry).isBefore(today);
    final expiringSoon = expiry != null &&
        !expired &&
        DateUtils.dateOnly(expiry).difference(today).inDays <= 30;
    final category = _categoryLabel(document['category'] as String);
    final size = _formatBytes((document['file_size_bytes'] as num).toInt());
    final periodId = document['filing_period_id'] as String?;
    return ListTile(
      leading: const CircleAvatar(child: Icon(Icons.description_outlined)),
      title: Text(
        document['title'] as String,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(clientName),
            Text(category),
            Text(size),
            if (periodId != null)
              Text(tr('مرتبط بإقرار', 'Linked to filing')),
            if (expiry != null)
              Text(
                expired
                    ? tr('منتهي الصلاحية', 'Expired')
                    : expiringSoon
                        ? tr('ينتهي قريبًا', 'Expiring soon')
                        : tr('ينتهي: ', 'Expires: ') +
                            _formatDate(expiry),
                style: TextStyle(
                  color: expired || expiringSoon
                      ? Theme.of(context).colorScheme.error
                      : null,
                  fontWeight: expired || expiringSoon
                      ? FontWeight.w700
                      : FontWeight.normal,
                ),
              ),
          ],
        ),
      ),
      trailing: Wrap(
        spacing: 0,
        children: [
          IconButton(
            tooltip: tr('فتح المستند', 'Open document'),
            onPressed: document['storage_path'] == null
                ? null
                : () => _openDocument(document['storage_path'] as String),
            icon: const Icon(Icons.open_in_new),
          ),
          IconButton(
            tooltip: tr('أرشفة', 'Archive'),
            onPressed: () => _archiveDocument(document['id'] as String),
            icon: const Icon(Icons.archive_outlined),
          ),
        ],
      ),
    );
  }

  Future<void> _uploadDocument() async {
    final clients = await widget.clientsFuture;
    if (!mounted) return;
    if (clients.isEmpty) {
      _message(tr('أضف عميلًا أولاً قبل رفع المستندات.', 'Add a client before uploading documents.'), error: true);
      return;
    }

    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'pdf', 'png', 'jpg', 'jpeg', 'xlsx', 'xls', 'doc', 'docx',
      ],
      allowMultiple: false,
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      _message(tr('تعذر قراءة الملف المختار.', 'Could not read the selected file.'), error: true);
      return;
    }
    if (bytes.length > _maxBytes) {
      _message(tr('الحد الأقصى لحجم الملف 20 ميجابايت.', 'Maximum file size is 20 MB.'), error: true);
      return;
    }

    final draft = await showDialog<_DocumentDraft>(
      context: context,
      builder: (_) => _DocumentDialog(
        locale: widget.locale,
        firmId: widget.firmId,
        clients: clients,
        defaultTitle: file.name,
      ),
    );
    if (draft == null || !mounted) return;

    String? documentId;
    String? objectPath;
    try {
      final row = await _db
          .from('client_documents')
          .insert({
            'firm_id': widget.firmId,
            'client_id': draft.clientId,
            'filing_period_id': draft.filingPeriodId,
            'category': draft.category,
            'title': draft.title.trim(),
            'original_file_name': file.name,
            'mime_type': _mimeType(file.extension),
            'file_size_bytes': bytes.length,
            'document_date': draft.documentDate == null
                ? null
                : _dateOnly(draft.documentDate!),
            'expires_on': draft.expiresOn == null
                ? null
                : _dateOnly(draft.expiresOn!),
            'uploaded_by_membership_id': widget.membershipId,
          })
          .select('id')
          .single();
      documentId = row['id'] as String;
      final safeName = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      objectPath =
          '${widget.firmId}/${draft.clientId}/$documentId/$safeName';

      await Supabase.instance.client.storage.from(_bucket).uploadBinary(
            objectPath,
            bytes,
            fileOptions: FileOptions(
              contentType: _mimeType(file.extension),
              upsert: false,
            ),
          );

      await _db.from('client_documents').update({
        'storage_path': objectPath,
      }).eq('firm_id', widget.firmId).eq('id', documentId);

      if (!mounted) return;
      _refresh();
      _message(tr('تم رفع المستند وحفظه بأمان.', 'Document uploaded securely.'));
    } catch (error) {
      if (documentId != null) {
        try {
          await _db.from('client_documents').update({
            'archived_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('firm_id', widget.firmId).eq('id', documentId);
        } catch (_) {
          // Keep the original upload error visible to the user.
        }
      }
      if (objectPath != null) {
        try {
          await Supabase.instance.client.storage.from(_bucket).remove([objectPath]);
        } catch (_) {
          // The object may not have been created.
        }
      }
      if (mounted) _message(_friendlyError(error), error: true);
    }
  }

  Future<void> _openDocument(String path) async {
    try {
      final url = await Supabase.instance.client.storage
          .from(_bucket)
          .createSignedUrl(path, 60);
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (error) {
      if (mounted) _message(_friendlyError(error), error: true);
    }
  }

  Future<void> _archiveDocument(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('أرشفة المستند', 'Archive document')),
        content: Text(tr(
          'سيتم إخفاء المستند من القائمة ومنع فتحه من خلال النظام. لن يتم حذف الملف نهائيًا.',
          'The document will be hidden and access through the app revoked. The file will not be permanently deleted.',
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('أرشفة', 'Archive')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _db.from('client_documents').update({
        'archived_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('firm_id', widget.firmId).eq('id', id);
      if (mounted) {
        _refresh();
        _message(tr('تمت أرشفة المستند.', 'Document archived.'));
      }
    } catch (error) {
      if (mounted) _message(_friendlyError(error), error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(value),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('Bucket not found') ||
        text.contains('The resource was not found')) {
      return tr(
        'مساحة تخزين المستندات لم يتم إعدادها بعد. راجع تعليمات إعداد TaxOS.',
        'The document storage bucket is not configured yet. Follow the TaxOS setup guide.',
      );
    }
    return text;
  }

  String _categoryLabel(String code) => switch (code) {
        'tax_return' => tr('إقرار ضريبي', 'Tax return'),
        'tax_invoice' => tr('فاتورة ضريبية', 'Tax invoice'),
        'financial_statement' => tr('قوائم مالية', 'Financial statements'),
        'bank_statement' => tr('كشف حساب بنكي', 'Bank statement'),
        'payroll' => tr('مرتبات', 'Payroll'),
        'contract' => tr('عقد', 'Contract'),
        'license' => tr('ترخيص', 'License'),
        'tax_notice' => tr('إخطار ضريبي', 'Tax notice'),
        'correspondence' => tr('مراسلات', 'Correspondence'),
        _ => tr('أخرى', 'Other'),
      };

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _dateOnly(DateTime date) => _formatDate(date);

  String _mimeType(String? extension) => switch (extension?.toLowerCase()) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'xls' => 'application/vnd.ms-excel',
        'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'doc' => 'application/msword',
        _ => 'application/octet-stream',
      };
}

class _DocumentDraft {
  const _DocumentDraft({
    required this.clientId,
    required this.category,
    required this.title,
    this.filingPeriodId,
    this.documentDate,
    this.expiresOn,
  });

  final String clientId;
  final String category;
  final String title;
  final String? filingPeriodId;
  final DateTime? documentDate;
  final DateTime? expiresOn;
}

class _DocumentDialog extends StatefulWidget {
  const _DocumentDialog({
    required this.locale,
    required this.firmId,
    required this.clients,
    required this.defaultTitle,
  });

  final String locale;
  final String firmId;
  final List<Map<String, dynamic>> clients;
  final String defaultTitle;

  @override
  State<_DocumentDialog> createState() => _DocumentDialogState();
}

class _DocumentDialogState extends State<_DocumentDialog> {
  late final TextEditingController _titleController;
  late String _clientId;
  String _category = 'other';
  String? _filingPeriodId;
  DateTime? _documentDate;
  DateTime? _expiresOn;
  late Future<List<Map<String, dynamic>>> _periodsFuture;

  bool get _ar => widget.locale == 'ar';
  String tr(String ar, String en) => _ar ? ar : en;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.defaultTitle);
    _clientId = widget.clients.first['id'] as String;
    _loadPeriods();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _loadPeriods() {
    _periodsFuture = Supabase.instance.client
        .schema(AppEnvironment.supabaseSchema)
        .from('tax_filing_periods')
        .select('id, period_start, period_end')
        .eq('firm_id', widget.firmId)
        .eq('client_id', _clientId)
        .order('period_start', ascending: false);
    _filingPeriodId = null;
  }

  String _dateLabel(DateTime? value) => value == null
      ? tr('غير محدد', 'Not set')
      : '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<void> _chooseDate({required bool expiry}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (expiry ? _expiresOn : _documentDate) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (expiry) {
        _expiresOn = picked;
      } else {
        _documentDate = picked;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('بيانات المستند', 'Document details')),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: _clientId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('العميل', 'Client')),
                  items: widget.clients
                      .map((client) => DropdownMenuItem(
                            value: client['id'] as String,
                            child: Text(client['display_name'] as String),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _clientId = value;
                      _loadPeriods();
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _titleController,
                  decoration: InputDecoration(labelText: tr('اسم المستند', 'Document title')),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _category,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('التصنيف', 'Category')),
                  items: [
                    DropdownMenuItem(value: 'tax_return', child: Text(tr('إقرار ضريبي', 'Tax return'))),
                    DropdownMenuItem(value: 'tax_invoice', child: Text(tr('فاتورة ضريبية', 'Tax invoice'))),
                    DropdownMenuItem(value: 'financial_statement', child: Text(tr('قوائم مالية', 'Financial statements'))),
                    DropdownMenuItem(value: 'bank_statement', child: Text(tr('كشف حساب بنكي', 'Bank statement'))),
                    DropdownMenuItem(value: 'payroll', child: Text(tr('مرتبات', 'Payroll'))),
                    DropdownMenuItem(value: 'contract', child: Text(tr('عقد', 'Contract'))),
                    DropdownMenuItem(value: 'license', child: Text(tr('ترخيص', 'License'))),
                    DropdownMenuItem(value: 'tax_notice', child: Text(tr('إخطار ضريبي', 'Tax notice'))),
                    DropdownMenuItem(value: 'correspondence', child: Text(tr('مراسلات', 'Correspondence'))),
                    DropdownMenuItem(value: 'other', child: Text(tr('أخرى', 'Other'))),
                  ],
                  onChanged: (value) => setState(() => _category = value ?? 'other'),
                ),
                const SizedBox(height: 12),
                FutureBuilder<List<Map<String, dynamic>>>(
                  future: _periodsFuture,
                  builder: (context, snapshot) {
                    final periods = snapshot.data ?? [];
                    return DropdownButtonFormField<String?>(
                      value: _filingPeriodId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('فترة الإقرار (اختياري)', 'Filing period (optional)')),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(tr('بدون ربط', 'Not linked')),
                        ),
                        ...periods.map((period) {
                          final start = period['period_start'] as String;
                          final end = period['period_end'] as String;
                          return DropdownMenuItem<String?>(
                            value: period['id'] as String,
                            child: Text('$start — $end'),
                          );
                        }),
                      ],
                      onChanged: (value) => setState(() => _filingPeriodId = value),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _chooseDate(expiry: false),
                        child: Text(tr('تاريخ المستند: ', 'Document date: ') + _dateLabel(_documentDate)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _chooseDate(expiry: true),
                        child: Text(tr('تاريخ الانتهاء: ', 'Expiry date: ') + _dateLabel(_expiresOn)),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('مسح التاريخ', 'Clear date'),
                      onPressed: () => setState(() => _expiresOn = null),
                      icon: const Icon(Icons.clear),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: _titleController.text.trim().isEmpty
                ? null
                : () => Navigator.pop(
                      context,
                      _DocumentDraft(
                        clientId: _clientId,
                        category: _category,
                        title: _titleController.text,
                        filingPeriodId: _filingPeriodId,
                        documentDate: _documentDate,
                        expiresOn: _expiresOn,
                      ),
                    ),
            child: Text(tr('حفظ ورفع', 'Save and upload')),
          ),
        ],
      );
}

class _DocumentEmpty extends StatelessWidget {
  const _DocumentEmpty({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Center(child: Text(text, textAlign: TextAlign.center)),
        ),
      );
}

class _DocumentError extends StatelessWidget {
  const _DocumentError({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      );
}

class _PanelFrame extends StatelessWidget {
  const _PanelFrame({
    required this.title,
    required this.subtitle,
    required this.child,
    this.action,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: Theme.of(context).textTheme.headlineSmall),
                          const SizedBox(height: 6),
                          Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
                        ],
                      ),
                    ),
                    if (action != null) action!,
                  ],
                ),
                const SizedBox(height: 20),
                child,
              ],
            ),
          ),
        ),
      );
}
