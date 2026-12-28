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
          firmId: widget.firmId, membershipId: widget.membershipId,
          canManage: widget.canManage,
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
    required this.firmId, required this.membershipId, required this.canManage,
    required this.onEdit, required this.onUpload, required this.onOpen,
  });
  final String locale;
  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> documents;
  final String firmId, membershipId;
  final bool canManage;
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
        ],
        const Divider(height: 26),
        _AppealCaseKnowledgeSources(locale: locale, firmId: firmId,
          membershipId: membershipId, caseId: row['id'].toString(), canManage: canManage),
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


class _AppealCaseKnowledgeSources extends StatefulWidget {
  const _AppealCaseKnowledgeSources({required this.locale,required this.firmId,required this.membershipId,required this.caseId,required this.canManage});
  final String locale,firmId,membershipId,caseId;
  final bool canManage;
  @override State<_AppealCaseKnowledgeSources> createState()=>_AppealCaseKnowledgeSourcesState();
}
class _AppealCaseKnowledgeSourcesState extends State<_AppealCaseKnowledgeSources>{
  late final _db=Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<List<Map<String,dynamic>>> _future=_load();
  bool get ar=>widget.locale=='ar';
  String tr(String a,String e)=>ar?a:e;
  static const rels={'legal_basis':'أساس قانوني','interpretation':'تفسير','procedure':'إجراء','similar_reference':'سابقة مؤيدة','contrary_reference':'سابقة مخالفة'};
  String relEn(String k)=>switch(k){'legal_basis'=>'Legal basis','interpretation'=>'Interpretation','procedure'=>'Procedure','similar_reference'=>'Supporting precedent','contrary_reference'=>'Contrary precedent',_=>k};
  Future<List<Map<String,dynamic>>> _load() async{
    final rows=await _db.from('tax_appeal_case_knowledge_links').select().eq('firm_id',widget.firmId).eq('appeal_case_id',widget.caseId).order('created_at',ascending:false);
    final out=<Map<String,dynamic>>[];
    for(final l in List<Map<String,dynamic>>.from(rows)){
      Map<String,dynamic>? d,a;
      if(l['knowledge_document_id']!=null){
        final x=await _db.from('tax_knowledge_documents').select('id,title,document_number,document_year,legal_status,source_url').eq('firm_id',widget.firmId).eq('id',l['knowledge_document_id']).maybeSingle();
        if(x!=null)d=Map<String,dynamic>.from(x);
      }
      if(l['knowledge_article_id']!=null){
        final x=await _db.from('tax_knowledge_articles').select('id,document_id,article_number,article_title,article_text').eq('firm_id',widget.firmId).eq('id',l['knowledge_article_id']).maybeSingle();
        if(x!=null){a=Map<String,dynamic>.from(x);final p=await _db.from('tax_knowledge_documents').select('id,title,document_number,document_year,legal_status,source_url').eq('firm_id',widget.firmId).eq('id',a['document_id']).maybeSingle();if(p!=null)d=Map<String,dynamic>.from(p);}
      }
      out.add({'link':l,'doc':d,'article':a});
    }return out;
  }
  void refresh()=>setState(()=>_future=_load());
  String docLabel(Map d)=>[d['title']??'',if(d['document_number']!=null)'No. '+d['document_number'].toString(),if(d['document_year']!=null)d['document_year'].toString()].join(' — ');
  Future<void> add() async{
    try{
      final raw=await _db.from('tax_knowledge_documents').select('id,title,document_type,document_number,document_year,legal_status,source_url,verification_status').eq('firm_id',widget.firmId).in('verification_status',['verified_copy','official_source']).order('title').limit(500);
      final docs=List<Map<String,dynamic>>.from(raw).where((d){final type=(d['document_type']??'').toString().toLowerCase();final title=(d['title']??'').toString().toLowerCase();final url=(d['source_url']??'').toString().toLowerCase();final invoiceOrReceipt=type.contains('invoice')||type.contains('receipt')||title.contains('الفاتورة الإلكترونية')||title.contains('الفاتوره الالكترونيه')||title.contains('الإيصال الإلكتروني')||title.contains('الايصال الالكتروني')||title.contains('e-invoice')||title.contains('e-receipt')||url.contains('e-invoice')||url.contains('e-receipt');return !invoiceOrReceipt;}).toList();
      final arRaw=await _db.from('tax_knowledge_articles').select('id,document_id,article_number,article_title,article_text').eq('firm_id',widget.firmId).limit(1000);
      final arts=List<Map<String,dynamic>>.from(arRaw).where((a)=>docs.any((d)=>d['id'].toString()==a['document_id'].toString())).toList();
      if(!mounted)return;
      if(docs.isEmpty){msg(tr('لا توجد مصادر قانونية معتمدة متاحة. اعتمد المستند أولًا من مركز الأبحاث.','No verified legal sources are available. Verify a document in Research Center first.'),true);return;}
      final opts=<Map<String,dynamic>>[...docs.map((d)=>{'key':'doc:'+d['id'].toString(),'label':docLabel(d),'doc':d}),...arts.map((a){final d=docs.firstWhere((x)=>x['id'].toString()==a['document_id'].toString());return {'key':'article:'+a['id'].toString(),'label':docLabel(d)+' — '+tr('مادة','Article')+' '+a['article_number'].toString(),'doc':d,'article':a};})];
      var chosen=opts.first['key'] as String;var rel='legal_basis';final notes=TextEditingController();
      final result=await showDialog<Map<String,String>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,sd)=>AlertDialog(
        title:Text(tr('ربط مصدر قانوني بالحالة','Link legal source')),
        content:SizedBox(width:540,child:Column(mainAxisSize:MainAxisSize.min,children:[
          DropdownButtonFormField<String>(initialValue:chosen,isExpanded:true,decoration:InputDecoration(labelText:tr('المصدر','Source')),items:opts.map((o)=>DropdownMenuItem(value:o['key'] as String,child:Text(o['label'] as String,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v){if(v!=null)sd(()=>chosen=v);}),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(initialValue:rel,decoration:InputDecoration(labelText:tr('طبيعة الارتباط','Relationship')),items:rels.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(ar?e.value:relEn(e.key)))).toList(),onChanged:(v){if(v!=null)sd(()=>rel=v);}),
          const SizedBox(height:10),TextField(controller:notes,maxLines:2,decoration:InputDecoration(labelText:tr('ملاحظات','Notes'),border:const OutlineInputBorder())),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(tr('إلغاء','Cancel'))),FilledButton(onPressed:()=>Navigator.pop(ctx,{'key':chosen,'rel':rel,'notes':notes.text.trim()}),child:Text(tr('ربط','Link')))]
      )));
      notes.dispose();if(result==null)return;
      final o=opts.firstWhere((x)=>x['key']==result['key']);final isArt=chosen.startsWith('article:');
      await _db.from('tax_appeal_case_knowledge_links').insert({'firm_id':widget.firmId,'appeal_case_id':widget.caseId,'knowledge_document_id':isArt?null:(o['doc'] as Map)['id'],'knowledge_article_id':isArt?(o['article'] as Map)['id']:null,'relation_type':result['rel'],'notes':(result['notes']??'').isEmpty?null:result['notes'],'created_by_membership_id':widget.membershipId});
      refresh();msg(tr('تم ربط المصدر القانوني.','Legal source linked.'),false);
    }on PostgrestException catch(e){msg(e.message,true);}catch(e){msg(e.toString(),true);}
  }
  Future<void> remove(String id) async{
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(tr('إزالة الربط؟','Remove link?')),content:Text(tr('سيتم إزالة الارتباط فقط دون حذف المصدر.','Only the link is removed; the source is preserved.')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:Text(tr('إلغاء','Cancel'))),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(tr('إزالة','Remove')))]));
    if(yes!=true)return;try{await _db.from('tax_appeal_case_knowledge_links').delete().eq('firm_id',widget.firmId).eq('appeal_case_id',widget.caseId).eq('id',id);refresh();}catch(e){msg(e.toString(),true);}
  }
  Future<void> showSource(Map<String,dynamic> item) async{
    final d=item['doc'] as Map<String,dynamic>?;final a=item['article'] as Map<String,dynamic>?;if(d==null&&a==null)return;
    final body=[if(d!=null)docLabel(d),if(d?['legal_status']!=null)tr('الحالة القانونية: ','Legal status: ')+d!['legal_status'].toString(),if(a?['article_text']!=null)a!['article_text'].toString()].join('\n\n');
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(a==null?(d?['title']??'').toString():tr('المادة ','Article ')+a['article_number'].toString()),content:SizedBox(width:600,child:SingleChildScrollView(child:SelectableText(body))),actions:[if((d?['source_url']??'').toString().isNotEmpty)TextButton.icon(onPressed:()=>launchUrl(Uri.parse(d!['source_url'].toString()),mode:LaunchMode.externalApplication),icon:const Icon(Icons.open_in_new),label:Text(tr('فتح المصدر الأصلي','Open original source'))),TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(tr('إغلاق','Close')))]));
  }
  void msg(String s,bool error){if(!mounted)return;ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s),backgroundColor:error?Theme.of(context).colorScheme.error:null));}
  @override Widget build(BuildContext context)=>FutureBuilder<List<Map<String,dynamic>>>(future:_future,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return const LinearProgressIndicator();if(s.hasError)return Text(tr('تعذر تحميل المصادر المرتبطة.','Could not load linked sources.'));
    final items=s.data??[];return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(tr('المصادر القانونية المرتبطة','Linked legal sources'),style:const TextStyle(fontWeight:FontWeight.bold))),if(widget.canManage)TextButton.icon(onPressed:add,icon:const Icon(Icons.add_link),label:Text(tr('ربط مصدر','Link source')))]),
      if(items.isEmpty)Text(tr('لا توجد مصادر مرتبطة بهذه الحالة.','No legal sources linked to this case.')),
      for(final item in items)Builder(builder:(context){
        final l=item['link'] as Map<String,dynamic>;final d=item['doc'] as Map<String,dynamic>?;final a=item['article'] as Map<String,dynamic>?;
        final title=a==null?(d?['title']??tr('مصدر غير متاح','Unavailable source')).toString():tr('المادة ','Article ')+a['article_number'].toString()+' — '+(a['article_title']??d?['title']??'').toString();
        final r=rels[l['relation_type']]??l['relation_type'].toString();
        return ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:const Icon(Icons.menu_book_outlined),title:Text(title),subtitle:Text((ar?r:relEn(l['relation_type'].toString()))+((l['notes']??'').toString().isEmpty?'':' • '+l['notes'].toString())),onTap:()=>showSource(item),trailing:widget.canManage?IconButton(tooltip:tr('إزالة الربط','Remove link'),onPressed:()=>remove(l['id'].toString()),icon:const Icon(Icons.link_off)):null);
      }),
    ]);
  });
}
