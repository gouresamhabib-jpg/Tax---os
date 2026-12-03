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
          'id, client_id, filing_period_id, category, title, description, original_file_name, '
          'storage_path, mime_type, file_size_bytes, document_date, expires_on, financial_period_start, financial_period_end, uploaded_by_membership_id, created_at',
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
                initialValue: _clientFilter,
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
    final financialStart = DateTime.tryParse(document['financial_period_start'] as String? ?? '');
    final financialEnd = DateTime.tryParse(document['financial_period_end'] as String? ?? '');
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
            if (financialStart != null || financialEnd != null)
              Text('${tr('الفترة المالية: ', 'Financial period: ')}${financialStart == null ? '—' : _formatDate(financialStart)} – ${financialEnd == null ? '—' : _formatDate(financialEnd)}'),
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
          if (widget.canManage || document['uploaded_by_membership_id'] == widget.membershipId)
            IconButton(
              tooltip: tr('تعديل البيانات', 'Edit details'),
              onPressed: () => _editDocument(document),
              icon: const Icon(Icons.edit_outlined),
            ),
          IconButton(
            tooltip: tr('فتح المستند', 'Open document'),
            onPressed: document['storage_path'] == null
                ? null
                : () => _openDocument(document['storage_path'] as String),
            icon: const Icon(Icons.open_in_new),
          ),
          if (widget.canManage || document['uploaded_by_membership_id'] == widget.membershipId)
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

    final picked = await FilePicker.pickFiles(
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
      if (mounted) _message(_friendlyError(error), error: true);
    }
  }

  Future<void> _editDocument(Map<String, dynamic> document) async {
    final clients = await widget.clientsFuture;
    if (!mounted) return;
    final draft = await showDialog<_DocumentEditDraft>(
      context: context,
      builder: (_) => _DocumentEditDialog(
        locale: widget.locale,
        clients: clients,
        document: document,
        firmId: widget.firmId,
      ),
    );
    if (draft == null || !mounted) return;
    try {
      await _db.from('client_documents').update({
        'client_id': draft.clientId,
        'filing_period_id': draft.filingPeriodId,
        'title': draft.title,
        'description': draft.description,
        'category': draft.category,
        'document_date': draft.documentDate == null ? null : _dateOnly(draft.documentDate!),
        'expires_on': draft.expiresOn == null ? null : _dateOnly(draft.expiresOn!),
        'financial_period_start': draft.financialPeriodStart == null ? null : _dateOnly(draft.financialPeriodStart!),
        'financial_period_end': draft.financialPeriodEnd == null ? null : _dateOnly(draft.financialPeriodEnd!),
      }).eq('firm_id', widget.firmId).eq('id', document['id']);
      if (mounted) {
        _refresh();
        _message(tr('تم تحديث بيانات المستند.', 'Document details updated.'));
      }
    } catch (error) {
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
                  initialValue: _clientId,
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
                  initialValue: _category,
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
                      initialValue: _filingPeriodId,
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


class _DocumentEditDraft {
  const _DocumentEditDraft({
    required this.clientId,
    required this.title,
    required this.description,
    required this.category,
    required this.filingPeriodId,
    required this.documentDate,
    required this.expiresOn,
    required this.financialPeriodStart,
    required this.financialPeriodEnd,
  });
  final String clientId;
  final String title;
  final String description;
  final String category;
  final String? filingPeriodId;
  final DateTime? documentDate;
  final DateTime? expiresOn;
  final DateTime? financialPeriodStart;
  final DateTime? financialPeriodEnd;
}

class _DocumentEditDialog extends StatefulWidget {
  const _DocumentEditDialog({
    required this.locale,
    required this.clients,
    required this.document,
    required this.firmId,
  });
  final String locale;
  final List<Map<String, dynamic>> clients;
  final Map<String, dynamic> document;
  final String firmId;

  @override
  State<_DocumentEditDialog> createState() => _DocumentEditDialogState();
}

class _DocumentEditDialogState extends State<_DocumentEditDialog> {
  late final TextEditingController _title;
  late final TextEditingController _description;
  late String _clientId;
  late String _category;
  String? _filingPeriodId;
  DateTime? _documentDate, _expiresOn, _financialStart, _financialEnd;
  late Future<List<Map<String, dynamic>>> _periods;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    final d = widget.document;
    _title = TextEditingController(text: d['title'] as String? ?? '');
    _description = TextEditingController(text: d['description'] as String? ?? '');
    _clientId = d['client_id'] as String;
    _category = d['category'] as String? ?? 'other';
    _filingPeriodId = d['filing_period_id'] as String?;
    _documentDate = DateTime.tryParse(d['document_date'] as String? ?? '');
    _expiresOn = DateTime.tryParse(d['expires_on'] as String? ?? '');
    _financialStart = DateTime.tryParse(d['financial_period_start'] as String? ?? '');
    _financialEnd = DateTime.tryParse(d['financial_period_end'] as String? ?? '');
    _loadPeriods();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  void _loadPeriods() {
    _periods = Supabase.instance.client
        .schema(AppEnvironment.supabaseSchema)
        .from('tax_filing_periods')
        .select('id, period_start, period_end')
        .eq('firm_id', widget.firmId)
        .eq('client_id', _clientId)
        .order('period_start', ascending: false);
  }

  String _dateText(DateTime? d) => d == null ? tr('غير محدد', 'Not set') :
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<DateTime?> _pick(DateTime? current) => showDatePicker(
    context: context,
    initialDate: current ?? DateTime.now(),
    firstDate: DateTime(1990),
    lastDate: DateTime(2100),
  );

  Widget _dateButton(String label, DateTime? value, ValueChanged<DateTime?> change) =>
    Row(children: [
      Expanded(child: OutlinedButton(
        onPressed: () async { final v = await _pick(value); if (v != null) setState(() => change(v)); },
        child: Text('$label: ${_dateText(value)}'),
      )),
      IconButton(tooltip: tr('مسح', 'Clear'), onPressed: value == null ? null : () => setState(() => change(null)), icon: const Icon(Icons.clear)),
    ]);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('تعديل بيانات المستند', 'Edit document details')),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(
          initialValue: _clientId, isExpanded: true,
          decoration: InputDecoration(labelText: tr('العميل', 'Client')),
          items: widget.clients.map((c) => DropdownMenuItem(value: c['id'] as String, child: Text(c['display_name'] as String))).toList(),
          onChanged: (v) { if (v == null) return; setState(() { _clientId = v; _filingPeriodId = null; _loadPeriods(); }); },
        ),
        const SizedBox(height: 10),
        TextField(controller: _title, decoration: InputDecoration(labelText: tr('اسم المستند', 'Document title'))),
        const SizedBox(height: 10),
        TextField(controller: _description, maxLines: 3, decoration: InputDecoration(labelText: tr('الوصف / ملاحظات', 'Description / notes'))),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _category, isExpanded: true,
          decoration: InputDecoration(labelText: tr('التصنيف', 'Category')),
          items: [
            ('tax_return', 'إقرار ضريبي', 'Tax return'), ('tax_invoice', 'فاتورة ضريبية', 'Tax invoice'),
            ('financial_statement', 'قوائم مالية', 'Financial statements'), ('bank_statement', 'كشف حساب بنكي', 'Bank statement'),
            ('payroll', 'مرتبات', 'Payroll'), ('contract', 'عقد', 'Contract'), ('license', 'ترخيص', 'License'),
            ('tax_notice', 'إخطار ضريبي', 'Tax notice'), ('correspondence', 'مراسلات', 'Correspondence'), ('other', 'أخرى', 'Other')
          ].map((x) => DropdownMenuItem(value: x.$1, child: Text(tr(x.$2, x.$3)))).toList(),
          onChanged: (v) => setState(() => _category = v ?? 'other'),
        ),
        const SizedBox(height: 10),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: _periods,
          builder: (context, snap) {
            final rows = snap.data ?? [];
            final valid = rows.any((r) => r['id'] == _filingPeriodId);
            return DropdownButtonFormField<String?>(
              initialValue: valid ? _filingPeriodId : null, isExpanded: true,
              decoration: InputDecoration(labelText: tr('فترة الإقرار المرتبطة', 'Linked filing period')),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('بدون ربط', 'Not linked'))),
                ...rows.map((r) => DropdownMenuItem<String?>(value: r['id'] as String, child: Text('${r['period_start']} — ${r['period_end']}'))),
              ],
              onChanged: (v) => setState(() => _filingPeriodId = v),
            );
          },
        ),
        const Divider(height: 24),
        _dateButton(tr('تاريخ المستند', 'Document date'), _documentDate, (v) => _documentDate = v),
        _dateButton(tr('تاريخ الانتهاء', 'Expiry date'), _expiresOn, (v) => _expiresOn = v),
        const Divider(height: 24),
        Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('الفترة المالية', 'Financial period'), style: Theme.of(context).textTheme.titleSmall)),
        _dateButton(tr('من', 'From'), _financialStart, (v) => _financialStart = v),
        _dateButton(tr('إلى', 'To'), _financialEnd, (v) => _financialEnd = v),
      ])),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء', 'Cancel'))),
      FilledButton(onPressed: () {
        if (_title.text.trim().isEmpty) return;
        if ((_financialStart == null) != (_financialEnd == null)) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('يجب تحديد تاريخ بداية ونهاية الفترة المالية معًا، أو تركهما فارغين.', 'Enter both financial period dates, or leave both empty.'))));
          return;
        }
        if (_financialStart != null && _financialEnd != null && _financialStart!.isAfter(_financialEnd!)) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('بداية الفترة المالية يجب ألا تتجاوز نهايتها.', 'Financial period start must be on or before its end.'))));
          return;
        }
        if (_documentDate != null && _expiresOn != null && _expiresOn!.isBefore(_documentDate!)) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('تاريخ الانتهاء لا يمكن أن يسبق تاريخ المستند.', 'Expiry date cannot be before the document date.'))));
          return;
        }
        Navigator.pop(context, _DocumentEditDraft(
          clientId: _clientId, title: _title.text.trim(), description: _description.text.trim(),
          category: _category, filingPeriodId: _filingPeriodId, documentDate: _documentDate,
          expiresOn: _expiresOn, financialPeriodStart: _financialStart, financialPeriodEnd: _financialEnd,
        ));
      }, child: Text(tr('حفظ التعديلات', 'Save changes'))),
    ],
  );
}
