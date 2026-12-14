import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_environment.dart';

class TaxAppealCasesPanel extends StatefulWidget {
  const TaxAppealCasesPanel({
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
  State<TaxAppealCasesPanel> createState() => _TaxAppealCasesPanelState();
}

class _TaxAppealCasesPanelState extends State<TaxAppealCasesPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<List<Map<String, dynamic>>> _future = _load();
  final _search = TextEditingController();
  String _typeFilter = 'all';
  String _outcomeFilter = 'all';
  String _subjectFilter = 'all';

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await _db.from('tax_appeal_cases').select()
        .eq('firm_id', widget.firmId)
        .order('case_date', ascending: false, nullsFirst: false)
        .order('created_at', ascending: false)
        .limit(500);
    return List<Map<String, dynamic>>.from(rows);
  }

  void _refresh() {
    setState(() => _future = _load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit([Map<String, dynamic>? row]) async {
    final draft = await showDialog<_AppealCaseDraft>(
      context: context,
      builder: (_) => _AppealCaseEditor(locale: widget.locale, initial: row),
    );
    if (draft == null) return;
    try {
      final values = {
        'title': draft.title,
        'tax_type': draft.taxType,
        'tax_year': draft.taxYear,
        'dispute_subject': _nullable(draft.disputeSubject),
        'decision_authority': _nullable(draft.decisionAuthority),
        'tax_office': _nullable(draft.taxOffice),
        'reference_number': _nullable(draft.referenceNumber),
        'case_date': draft.caseDate == null ? null : _date(draft.caseDate!),
        'facts': _nullable(draft.facts),
        'legal_basis': _nullable(draft.legalBasis),
        'legal_articles': _nullable(draft.legalArticles),
        'committee_decision': _nullable(draft.committeeDecision),
        'outcome': draft.outcome,
        'appeal_memo': _nullable(draft.appealMemo),
        'keywords': draft.keywords,
        'updated_by_membership_id': widget.membershipId,
      };
      if (row == null) {
        await _db.from('tax_appeal_cases').insert({
          ...values,
          'firm_id': widget.firmId,
          'created_by_membership_id': widget.membershipId,
        });
      } else {
        await _db.from('tax_appeal_cases').update(values)
            .eq('firm_id', widget.firmId).eq('id', row['id']);
      }
      _refresh();
      _message(tr('تم حفظ الحالة في مكتبة السوابق.', 'Case saved to the precedent library.'));
    } on PostgrestException catch (e) {
      _message(e.message, error: true);
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  Future<void> _showCaseDetails(Map<String, dynamic> row) async {
    try {
      final documents = await _db.from('tax_appeal_case_documents')
          .select('id,file_name,storage_path,content_type,file_size,created_at')
          .eq('firm_id', widget.firmId).eq('case_id', row['id'])
          .order('created_at', ascending: false);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => _AppealCaseDetails(
          locale: widget.locale, row: row,
          documents: List<Map<String, dynamic>>.from(documents),
          onEdit: () { Navigator.pop(context); _edit(row); },
          onUpload: () { Navigator.pop(context); _uploadCaseDocument(row); },
          onOpen: _openCaseDocument,
        ),
      );
    } catch (e) { _message(e.toString(), error: true); }
  }

  Future<void> _uploadCaseDocument(Map<String, dynamic> row) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'xlsx', 'xls', 'doc', 'docx'],
      allowMultiple: false, withData: true,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) { _message(tr('تعذر قراءة الملف المختار.', 'Could not read the selected file.'), error: true); return; }
    if (bytes.length > 20 * 1024 * 1024) { _message(tr('الحد الأقصى لحجم الملف 20 ميجابايت.', 'Maximum file size is 20 MB.'), error: true); return; }
    final safeName = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final documentId = _newUuid();
    final caseId = row['id'].toString();
    final objectPath = 'appeals/' + widget.firmId + '/' + caseId + '/' + documentId + '/' + safeName;
    final mime = _appealMimeType(file.extension);
    try {
      await _db.from('tax_appeal_case_documents').insert({
        'id': documentId, 'firm_id': widget.firmId, 'case_id': caseId,
        'file_name': safeName, 'storage_path': objectPath, 'content_type': mime,
        'file_size': bytes.length, 'uploaded_by_membership_id': widget.membershipId,
      });
      await Supabase.instance.client.storage.from('taxos-client-documents').uploadBinary(
        objectPath, bytes, fileOptions: FileOptions(contentType: mime, upsert: false),
      );
      _message(tr('تم إرفاق المستند بالحالة.', 'Document attached to the case.'));
      if (mounted) await _showCaseDetails(row);
    } catch (e) {
      try { await _db.from('tax_appeal_case_documents').delete().eq('firm_id', widget.firmId).eq('id', documentId); } catch (_) {}
      _message(e.toString(), error: true);
    }
  }

  Future<void> _openCaseDocument(String path) async {
    try {
      final url = await Supabase.instance.client.storage.from('taxos-client-documents').createSignedUrl(path, 60);
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) { _message(e.toString(), error: true); }
  }

  String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' + hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' + hex.substring(20);
  }

  String _appealMimeType(String? extension) => switch (extension?.toLowerCase()) {
    'pdf' => 'application/pdf', 'png' => 'image/png', 'jpg' || 'jpeg' => 'image/jpeg',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'xls' => 'application/vnd.ms-excel',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'doc' => 'application/msword', _ => 'application/octet-stream',
  };
  String? _nullable(String value) => value.trim().isEmpty ? null : value.trim();
  String _date(DateTime value) => value.toIso8601String().substring(0, 10);

  String _outcome(String? value) => switch (value) {
    'accepted' => tr('مقبول', 'Accepted'),
    'partially_accepted' => tr('مقبول جزئيًا', 'Partially accepted'),
    'rejected' => tr('مرفوض', 'Rejected'),
    'settled' => tr('تمت التسوية', 'Settled'),
    'pending' => tr('منظور', 'Pending'),
    'other' => tr('أخرى', 'Other'),
    _ => tr('غير محدد', 'Not specified'),
  };

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(value),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('تعذر تحميل مكتبة الحالات.', 'Could not load case library.')),
          TextButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: Text(tr('إعادة المحاولة', 'Retry'))),
        ]));
      }
      final all = snapshot.data ?? [];
      final query = _search.text.trim().toLowerCase();
      final rows = all.where((row) {
        final matchesType = _typeFilter == 'all' || row['tax_type'] == _typeFilter;
        final matchesOutcome = _outcomeFilter == 'all' || row['outcome'] == _outcomeFilter;
        final matchesSubject = _subjectFilter == 'all' || row['dispute_subject'] == _subjectFilter;
        final haystack = [
          row['title'], row['tax_type'], row['tax_year'], row['dispute_subject'],
          row['decision_authority'], row['tax_office'], row['reference_number'],
          row['facts'], row['legal_basis'], row['legal_articles'],
          row['committee_decision'], row['appeal_memo'],
          ...(row['keywords'] as List? ?? []),
        ].whereType<Object>().join(' ').toLowerCase();
        return matchesType && matchesOutcome && matchesSubject && (query.isEmpty || haystack.contains(query));
      }).toList();
      final types = all.map((x) => x['tax_type'] as String).toSet().toList()..sort();
      final subjects = all.map((x) => x['dispute_subject']?.toString() ?? '').where((x) => x.isNotEmpty).toSet().toList()..sort();
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('مكتبة حالات الطعون الضريبية', 'Tax appeal precedent library'),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(tr('احفظ الوقائع والأساس القانوني وقرارات اللجان للاستفادة منها في الحالات المشابهة وصياغة المذكرات.',
                  'Save facts, legal grounds and committee decisions to support similar cases and appeal memo drafting.')),
            ])),
            FilledButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: Text(tr('إضافة حالة', 'Add case'))),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: tr('ابحث في الوقائع أو المواد أو الكلمات المفتاحية...', 'Search facts, articles or keywords...'),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(icon: const Icon(Icons.clear), onPressed: () { _search.clear(); setState(() {}); }),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            DropdownButton<String>(
              value: _typeFilter,
              items: [
                DropdownMenuItem(value: 'all', child: Text(tr('كل أنواع الضرائب', 'All tax types'))),
                ...types.map((v) => DropdownMenuItem(value: v, child: Text(v))),
              ],
              onChanged: (v) => setState(() => _typeFilter = v ?? 'all'),
            ),
            DropdownButton<String>(
              value: _outcomeFilter,
              items: [
                DropdownMenuItem(value: 'all', child: Text(tr('كل النتائج', 'All outcomes'))),
                for (final v in ['accepted','partially_accepted','rejected','settled','pending','other'])
                  DropdownMenuItem(value: v, child: Text(_outcome(v))),
              ],
              onChanged: (v) => setState(() => _outcomeFilter = v ?? 'all'),
            ),
            DropdownButton<String>(
              value: _subjectFilter,
              items: [
                DropdownMenuItem(value: 'all', child: Text(tr('كل موضوعات النزاع', 'All dispute subjects'))),
                ...subjects.map((v) => DropdownMenuItem(value: v, child: Text(v))),
              ],
              onChanged: (v) => setState(() => _subjectFilter = v ?? 'all'),
            ),
            Chip(label: Text('${tr('الحالات', 'Cases')}: ${rows.length} / ${all.length}')),
          ]),
          const SizedBox(height: 8),
          Expanded(child: rows.isEmpty
            ? Center(child: Text(all.isEmpty
                ? tr('المكتبة فارغة. أضف أول حالة طعن للاستفادة منها لاحقًا.', 'The library is empty. Add the first appeal case to build your reference collection.')
                : tr('لا توجد حالات مطابقة للبحث.', 'No cases match your search.')))
            : ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final keywords = (row['keywords'] as List? ?? []).join(' • ');
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    leading: const CircleAvatar(child: Icon(Icons.gavel_outlined)),
                    title: Text(row['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([
                      row['tax_type'] as String,
                      if ((row['dispute_subject'] ?? '').toString().isNotEmpty) row['dispute_subject'],
                      if (row['tax_year'] != null) '${tr('سنة', 'Year')} ${row['tax_year']}',
                      if ((row['tax_office'] ?? '').toString().isNotEmpty) row['tax_office'],
                      _outcome(row['outcome'] as String?),
                      if ((row['case_date'] ?? '').toString().isNotEmpty) row['case_date'],
                      if (keywords.isNotEmpty) keywords,
                    ].join(' • '), maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: IconButton(icon: const Icon(Icons.edit_outlined), tooltip: tr('تعديل', 'Edit'), onPressed: () => _edit(row)),
                    onTap: () => _showCaseDetails(row),
                  );
                },
              )),
        ]),
      );
    },
  );
}

class _AppealCaseDraft {
  const _AppealCaseDraft({
    required this.title, required this.taxType, required this.taxYear,
    required this.disputeSubject, required this.decisionAuthority, required this.taxOffice,
    required this.referenceNumber, required this.caseDate, required this.facts,
    required this.legalBasis, required this.legalArticles, required this.committeeDecision,
    required this.outcome, required this.appealMemo, required this.keywords,
  });
  final String title, taxType, disputeSubject, decisionAuthority, taxOffice, referenceNumber, facts, legalBasis,
      legalArticles, committeeDecision, appealMemo;
  final DateTime? caseDate;
  final int? taxYear;
  final String? outcome;
  final List<String> keywords;
}

class _AppealCaseEditor extends StatefulWidget {
  const _AppealCaseEditor({required this.locale, this.initial});
  final String locale;
  final Map<String, dynamic>? initial;
  @override
  State<_AppealCaseEditor> createState() => _AppealCaseEditorState();
}

class _AppealCaseEditorState extends State<_AppealCaseEditor> {
  late final Map<String, TextEditingController> _c = {
    for (final key in ['title','tax_type','dispute_subject','decision_authority','tax_office','reference_number','facts','legal_basis','legal_articles','committee_decision','appeal_memo','keywords'])
      key: TextEditingController(text: key == 'keywords'
        ? ((widget.initial?['keywords'] as List?) ?? []).join(', ')
        : (widget.initial?[key] ?? '').toString()),
  };
  late DateTime? _caseDate = DateTime.tryParse(widget.initial?['case_date']?.toString() ?? '');
  late int? _taxYear = int.tryParse(widget.initial?['tax_year']?.toString() ?? '');
  late String? _outcome = widget.initial?['outcome'] as String?;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void dispose() { for (final controller in _c.values) { controller.dispose(); } super.dispose(); }

  Future<void> _pickDate() async {
    final value = await showDatePicker(context: context, initialDate: _caseDate ?? DateTime.now(),
      firstDate: DateTime(1950), lastDate: DateTime(2100));
    if (value != null) setState(() => _caseDate = value);
  }

  Widget _field(String key, String label, {int lines = 1}) =>
    Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(
      controller: _c[key], maxLines: lines,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    ));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr(widget.initial == null ? 'إضافة حالة طعن' : 'تعديل حالة الطعن',
      widget.initial == null ? 'Add appeal case' : 'Edit appeal case')),
    content: SizedBox(width: 620, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      _field('title', tr('عنوان الحالة *', 'Case title *')),
      _field('tax_type', tr('نوع الضريبة * (قيمة مضافة، دخل...)', 'Tax type * (VAT, income tax...)')),
      _field('dispute_subject', tr('موضوع النزاع (تسجيل، خصم، تقدير...)', 'Dispute subject (registration, deduction, assessment...)')),
      _field('decision_authority', tr('جهة الفصل (لجنة داخلية، لجنة طعن، محكمة...)', 'Decision authority (internal committee, appeal committee, court...)')),
      TextFormField(
        initialValue: _taxYear?.toString() ?? '',
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: tr('السنة الضريبية', 'Tax year'), border: const OutlineInputBorder()),
        onChanged: (value) => _taxYear = int.tryParse(value.trim()),
      ),
      const SizedBox(height: 10),
      _field('tax_office', tr('المأمورية / اللجنة', 'Tax office / committee')),
      _field('reference_number', tr('رقم الدعوى أو الطعن', 'Case / appeal reference')),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(
        onPressed: _pickDate, icon: const Icon(Icons.calendar_month),
        label: Text(_caseDate == null ? tr('تاريخ الحالة', 'Case date') : _caseDate!.toIso8601String().substring(0, 10)),
      )),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: _outcome,
        decoration: InputDecoration(labelText: tr('نتيجة الطعن', 'Case outcome'), border: const OutlineInputBorder()),
        items: [
          DropdownMenuItem(value: null, child: Text(tr('غير محدد', 'Not specified'))),
          for (final v in ['accepted','partially_accepted','rejected','settled','pending','other'])
            DropdownMenuItem(value: v, child: Text(switch(v) {
              'accepted' => tr('مقبول','Accepted'), 'partially_accepted' => tr('مقبول جزئيًا','Partially accepted'),
              'rejected' => tr('مرفوض','Rejected'), 'settled' => tr('تمت التسوية','Settled'),
              'pending' => tr('منظور','Pending'), _ => tr('أخرى','Other'),
            })),
        ],
        onChanged: (v) => setState(() => _outcome = v),
      ),
      const SizedBox(height: 12),
      _field('facts', tr('وقائع الحالة', 'Case facts'), lines: 4),
      _field('legal_basis', tr('الأساس القانوني وأوجه الدفاع', 'Legal basis and arguments'), lines: 4),
      _field('legal_articles', tr('المواد القانونية', 'Legal articles')),
      _field('committee_decision', tr('قرار اللجنة وأسبابه', 'Committee decision and reasoning'), lines: 4),
      _field('appeal_memo', tr('نص أو مسودة مذكرة الطعن', 'Appeal memorandum / draft'), lines: 5),
      _field('keywords', tr('كلمات مفتاحية (افصل بينها بفاصلة)', 'Keywords (comma-separated)')),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
      FilledButton(onPressed: () {
        final title = _c['title']!.text.trim();
        final type = _c['tax_type']!.text.trim();
        if (title.isEmpty || type.isEmpty) return;
        Navigator.pop(context, _AppealCaseDraft(
          title: title, taxType: type, taxYear: _taxYear,
          disputeSubject: _c['dispute_subject']!.text,
          decisionAuthority: _c['decision_authority']!.text,
          taxOffice: _c['tax_office']!.text,
          referenceNumber: _c['reference_number']!.text, caseDate: _caseDate,
          facts: _c['facts']!.text, legalBasis: _c['legal_basis']!.text,
          legalArticles: _c['legal_articles']!.text, committeeDecision: _c['committee_decision']!.text,
          outcome: _outcome, appealMemo: _c['appeal_memo']!.text,
          keywords: _c['keywords']!.text.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toSet().toList(),
        ));
      }, child: Text(tr('حفظ الحالة','Save case'))),
    ],
  );
}

String _formatAttachmentSize(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024 * 1024) return (bytes / 1024).toStringAsFixed(1) + ' KB';
  return (bytes / (1024 * 1024)).toStringAsFixed(1) + ' MB';
}

class _AppealCaseDetails extends StatelessWidget {
  const _AppealCaseDetails({
    required this.locale, required this.row, required this.documents,
    required this.onEdit, required this.onUpload, required this.onOpen,
  });
  final String locale;
  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> documents;
  final VoidCallback onEdit;
  final VoidCallback onUpload;
  final ValueChanged<String> onOpen;
  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  Widget build(BuildContext context) {
    final fields = <String, String?>{
      tr('النوع','Tax type'): row['tax_type']?.toString(),
      tr('موضوع النزاع','Dispute subject'): row['dispute_subject']?.toString(),
      tr('السنة الضريبية','Tax year'): row['tax_year']?.toString(),
      tr('جهة الفصل','Decision authority'): row['decision_authority']?.toString(),
      tr('المأمورية / اللجنة','Tax office / committee'): row['tax_office']?.toString(),
      tr('رقم الطعن','Appeal reference'): row['reference_number']?.toString(),
      tr('الوقائع','Facts'): row['facts']?.toString(),
      tr('الأساس القانوني','Legal basis'): row['legal_basis']?.toString(),
      tr('المواد القانونية','Legal articles'): row['legal_articles']?.toString(),
      tr('قرار اللجنة','Committee decision'): row['committee_decision']?.toString(),
      tr('مذكرة الطعن','Appeal memorandum'): row['appeal_memo']?.toString(),
      tr('الكلمات المفتاحية','Keywords'): ((row['keywords'] as List?) ?? []).join(' • '),
    };
    return AlertDialog(
      title: Text(row['title']?.toString() ?? ''),
      content: SizedBox(width: 640, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
        children: [for (final entry in fields.entries) if ((entry.value ?? '').trim().isNotEmpty) ...[
          Text(entry.key, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 3), SelectableText(entry.value!), const SizedBox(height: 12),
        ]],
        const Divider(height: 26),
        Row(children: [
          Expanded(child: Text(tr('المستندات والمرفقات', 'Documents and attachments'),
            style: const TextStyle(fontWeight: FontWeight.bold))),
          TextButton.icon(onPressed: onUpload, icon: const Icon(Icons.upload_file),
            label: Text(tr('إرفاق مستند', 'Attach document'))),
        ]),
        if (documents.isEmpty) Text(tr('لا توجد مرفقات لهذه الحالة.', 'No attachments for this case.')),
        for (final document in documents)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(document['file_name']?.toString() ?? ''),
            subtitle: Text(_formatAttachmentSize(document['file_size'] as int?)),
            trailing: IconButton(
              tooltip: tr('فتح المستند', 'Open document'),
              onPressed: () => onOpen(document['storage_path'] as String),
              icon: const Icon(Icons.open_in_new),
            ),
          ),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إغلاق','Close'))),
        FilledButton.icon(onPressed: onEdit, icon: const Icon(Icons.edit), label: Text(tr('تعديل','Edit'))),
      ],
    );
  }
}
