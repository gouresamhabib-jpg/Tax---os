import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_environment.dart';

class TaxImportReviewPanel extends StatefulWidget {
  const TaxImportReviewPanel({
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
  State<TaxImportReviewPanel> createState() => _TaxImportReviewPanelState();
}

class _TaxImportReviewPanelState extends State<TaxImportReviewPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  List<Map<String, dynamic>> _sources = [];
  List<Map<String, dynamic>> _candidates = [];
  List<Map<String, dynamic>> _types = [];
  List<Map<String, dynamic>> _domains = [];
  bool _loading = true;
  String? _error;
  String _filter = 'pending';
  bool _scanning = false;
  bool _extracting = false;

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  String _functionError(dynamic response) {
    final data = response.data;
    if (data is Map) {
      return (data['error'] ?? data['message'] ?? data).toString();
    }
    return data?.toString() ?? 'HTTP ${response.status}';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final results = await Future.wait([
        _db.from('tax_import_sources').select('id, source_name, base_url, is_active, last_scanned_at, last_scan_status, source_category, trust_level, adapter_type, allowed_hosts, review_required, max_pages_per_scan').eq('firm_id', widget.firmId).order('created_at'),
        _db.from('tax_import_candidates').select('id, source_id, title, source_url, discovered_from_url, detected_document_type, content_type, status, discovered_at, review_notes, imported_document_id').eq('firm_id', widget.firmId).order('discovered_at', ascending: false),
        _db.from('tax_knowledge_tax_types').select('id, name_ar, name_en').eq('firm_id', widget.firmId).eq('is_active', true).order('sort_order'),
        _db.from('tax_knowledge_domains').select('id, parent_id, name_ar, name_en, sort_order').eq('firm_id', widget.firmId).eq('is_active', true).order('sort_order'),
      ]);
      if (!mounted) return;
      setState(() {
        _sources = List<Map<String, dynamic>>.from(results[0]);
        _candidates = List<Map<String, dynamic>>.from(results[1]);
        _types = List<Map<String, dynamic>>.from(results[2]);
        _domains = List<Map<String, dynamic>>.from(results[3]);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }


  Future<void> _addSource() async {
    final draft = await showDialog<_ImportSourceDraft>(
      context: context,
      builder: (_) => _ImportSourceDialog(locale: widget.locale),
    );
    if (draft == null) return;
    try {
      await _db.from('tax_import_sources').insert({
        'firm_id': widget.firmId,
        'source_name': draft.name,
        'base_url': draft.url,
        'source_kind': 'registered_source',
        'source_category': draft.category,
        'trust_level': draft.trustLevel,
        'adapter_type': draft.adapterType,
        'allowed_hosts': draft.allowedHosts,
        'review_required': true,
        'is_active': true,
      });
      await _load();
      _message(tr('تمت إضافة الموقع. يمكنك فحصه الآن.','Website added. You can scan it now.'));
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  Future<void> _editSource(Map<String, dynamic> source) async {
    final draft = await showDialog<_ImportSourceDraft>(
      context: context,
      builder: (_) => _ImportSourceDialog(locale: widget.locale, source: source),
    );
    if (draft == null) return;
    try {
      await _db.from('tax_import_sources').update({
        'source_name': draft.name,
        'base_url': draft.url,
        'source_category': draft.category,
        'trust_level': draft.trustLevel,
        'adapter_type': draft.adapterType,
        'allowed_hosts': draft.allowedHosts,
        'review_required': true,
      }).eq('firm_id', widget.firmId).eq('id', source['id']);
      await _load();
      _message(tr('تم تعديل بيانات الموقع.','Website details updated.'));
    } catch (e) { _message(e.toString(), error: true); }
  }


  Future<void> _deleteSource(Map<String, dynamic> source) async {
    try {
      final linked = await _db.from('tax_import_candidates')
          .select('id')
          .eq('firm_id', widget.firmId)
          .eq('source_id', source['id']);
      if (!mounted) return;
      final count = (linked as List).length;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('حذف المصدر الرسمي؟', 'Delete official source?')),
          content: Text(count == 0
              ? tr(
                  'سيتم حذف هذا المصدر من قائمة المواقع الرسمية. هل تريد المتابعة؟',
                  'This official website will be removed from the registered sources. Continue?',
                )
              : tr(
                  'سيتم حذف هذا المصدر وكذلك ${count} من سجلات الاكتشاف المرتبطة به. المستندات القانونية المحفوظة في المكتبة وملفاتها لن تُحذف. هل تريد المتابعة؟',
                  'This source and its ${count} linked discovery records will be deleted. Legal documents already saved in the library and their files will not be deleted. Continue?',
                )),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('إلغاء', 'Cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('حذف المصدر', 'Delete source')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await _db.from('tax_import_sources')
          .delete()
          .eq('firm_id', widget.firmId)
          .eq('id', source['id']);
      await _load();
      _message(tr('تم حذف المصدر.', 'Source deleted.'));
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  Future<void> _editCandidate(Map<String, dynamic> candidate) async {
    final draft = await showDialog<_CandidateDraft>(
      context: context,
      builder: (_) => _CandidateEditDialog(locale: widget.locale, candidate: candidate),
    );
    if (draft == null) return;
    try {
      await _db.from('tax_import_candidates').update({
        'title': draft.title,
        'source_url': draft.url,
        'detected_document_type': draft.type,
        'published_at': draft.publishedAt?.toIso8601String().substring(0, 10),
      }).eq('firm_id', widget.firmId).eq('id', candidate['id']);
      await _load();
      _message(tr('تم تعديل بيانات المستند المكتشف.','Discovered document updated.'));
    } catch (e) { _message(e.toString(), error: true); }
  }

  Future<void> _scan(Map<String, dynamic> source) async {
    setState(() => _scanning = true);
    try {
      final response = await Supabase.instance.client.functions.invoke(
        'tax-source-discovery',
        body: {'firm_id': widget.firmId, 'source_id': source['id']},
      );
      if (response.status < 200 || response.status >= 300) {
        throw Exception(_functionError(response));
      }
      final data = Map<String, dynamic>.from(response.data as Map);
      await _load();
      if (!mounted) return;
      _message(tr(
        'انتهى الفحص: ${data['discovered'] ?? 0} مرشحًا، جديد منها ${data['inserted'] ?? 0}.',
        'Scan complete: ${data['discovered'] ?? 0} candidates, ${data['inserted'] ?? 0} newly added.',
      ));
    } catch (e) {
      _message(e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _extractText(Map<String, dynamic> candidate) async {
    final documentId = candidate['imported_document_id']?.toString();
    if (documentId == null || documentId.isEmpty) return;
    await _extractDocument(documentId);
  }

  Future<void> _extractDocument(String documentId) async {
    if (mounted) setState(() => _extracting = true);
    try {
      var done = false;
      var batches = 0;
      Map<String, dynamic> result = {};
      while (!done && batches < 260) {
        final response = await Supabase.instance.client.functions.invoke(
          'tax-document-extract',
          body: {'firm_id': widget.firmId, 'document_id': documentId},
        );
        if (response.status < 200 || response.status >= 300) {
          throw Exception(response.data?.toString() ?? 'HTTP ${response.status}');
        }
        result = Map<String, dynamic>.from(response.data as Map);
        done = result['done'] == true;
        batches++;
      }
      if (!done) {
        throw Exception(tr(
          'تم إيقاف المعالجة بعد عدد كبير من الدفعات. اضغط استخراج النص مرة أخرى لاستكمالها.',
          'Processing paused after many batches. Select Extract text again to resume.',
        ));
      }
      await _load();
      if (!mounted) return;
      if (result['requires_ocr'] == true) {
        _message(tr(
          'اكتملت مراجعة صفحات الملف، لكن لم يُعثر على نص قابل للاستخراج؛ يحتاج الملف إلى OCR.',
          'All pages were checked, but no selectable text was found. OCR is required.',
        ));
      } else {
        _message(tr(
          'تم استخراج النص بنجاح: ${result['extracted_characters'] ?? 0} حرف من ${result['total_pages'] ?? 0} صفحة.',
          'Text extracted: ${result['extracted_characters'] ?? 0} characters from ${result['total_pages'] ?? 0} pages.',
        ));
      }
    } catch (e) {
      _message(e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  Future<void> _viewExtractedText(Map<String, dynamic> candidate) async {
    try {
      final documentId = candidate['imported_document_id'];
      if (documentId == null) return;
      final document = await _db.from('tax_knowledge_documents')
          .select('title, extracted_text, summary, storage_path')
          .eq('firm_id', widget.firmId).eq('id', documentId).single();
      if (!mounted) return;
      final textValue = document['extracted_text']?.toString();
      final summary = document['summary']?.toString();
      final storagePath = document['storage_path']?.toString();
      String? signedUrl;
      if (storagePath != null && storagePath.isNotEmpty) {
        final signed = await Supabase.instance.client.storage
            .from('tax-legal-sources').createSignedUrl(storagePath, 600);
        signedUrl = signed;
      }
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: Text(document['title']?.toString() ?? tr('المستند','Document')),
        content: SizedBox(
          width: 700,
          child: SingleChildScrollView(child: SelectableText(
            (textValue?.isNotEmpty == true)
                ? textValue!
                : (summary ?? tr('لم يتم استخراج نص قابل للبحث. قد يحتاج الملف إلى OCR.','No searchable text was extracted. OCR may be required.')),
          )),
        ),
        actions: [
          if (signedUrl != null)
            TextButton.icon(
              onPressed: () => launchUrl(Uri.parse(signedUrl!), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new),
              label: Text(tr('فتح الملف الأصلي','Open original file')),
            ),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إغلاق','Close'))),
        ],
      ));
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  Future<void> _review(Map<String, dynamic> candidate, {required bool approve}) async {
    if (!approve) {
      final note = TextEditingController();
      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(tr('استبعاد المستند','Reject candidate')),
        content: TextField(controller: note, maxLines: 2, decoration: InputDecoration(labelText: tr('سبب الاستبعاد (اختياري)','Reason (optional)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('إلغاء','Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('استبعاد','Reject'))),
        ],
      ));
      if (confirmed != true) return;
      await _db.from('tax_import_candidates').update({
        'status': 'rejected', 'review_notes': note.text.trim().isEmpty ? null : note.text.trim(),
        'reviewed_by_membership_id': widget.membershipId, 'reviewed_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('firm_id', widget.firmId).eq('id', candidate['id']);
      await _load();
      return;
    }

    final selectedTypes = <String>{};
    final selectedDomains = <String>{};
    final acceptedSelection = await showDialog<Map<String, Set<String>>>(context: context, builder: (context) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: Text(tr('مراجعة واعتماد المصدر','Review and approve source')),
        content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(candidate['title']?.toString() ?? ''),
            const SizedBox(height: 8),
            SelectableText(candidate['source_url']?.toString() ?? ''),
            const SizedBox(height: 12),
            Text(tr('تصنيف نوع الضريبة (يمكن اختيار أكثر من نوع)','Tax categories (select multiple)'), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            ..._types.map((type) {
              final id = type['id'] as String;
              final name = ar ? type['name_ar'] as String : type['name_en'] as String;
              return CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: selectedTypes.contains(id),
                title: Text(name),
                onChanged: (checked) => refresh(() {
                  if (checked == true) {
                    selectedTypes.add(id);
                  } else {
                    selectedTypes.remove(id);
                  }
                }),
              );
            }),
            const SizedBox(height: 12),
            Text(tr('مجال البحث (اختياري)','Research domain (optional)'), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            ..._domains.where((domain) => domain['parent_id'] == null).map((parent) {
              final parentId = parent['id'] as String;
              final parentName = ar ? parent['name_ar'] as String : parent['name_en'] as String;
              final children = _domains.where((d) => d['parent_id'] == parentId);
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero, dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: selectedDomains.contains(parentId),
                  title: Text(parentName, style: const TextStyle(fontWeight: FontWeight.w700)),
                  onChanged: (checked) => refresh(() {
                    if (checked == true) selectedDomains.add(parentId); else selectedDomains.remove(parentId);
                  }),
                ),
                Padding(padding: const EdgeInsetsDirectional.only(start: 24), child: Wrap(
                  spacing: 8, runSpacing: 4,
                  children: children.map((child) {
                    final id = child['id'] as String;
                    return FilterChip(
                      label: Text(ar ? child['name_ar'] as String : child['name_en'] as String),
                      selected: selectedDomains.contains(id),
                      onSelected: (checked) => refresh(() {
                        if (checked) selectedDomains.add(id); else selectedDomains.remove(id);
                      }),
                    );
                  }).toList(),
                )),
              ]);
            }),
            const SizedBox(height: 8),
            Text(tr('سيُضاف سجل المصدر إلى المكتبة بحالة «غير موثق» إلى أن تتم مراجعة نص المستند وتاريخ سريانه.','The source record will be added as “unverified” until its text and effective date are reviewed.'), style: Theme.of(context).textTheme.bodySmall),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
          FilledButton(
            onPressed: selectedTypes.isEmpty ? null : () => Navigator.pop(context, {
              'tax_type_ids': Set<String>.from(selectedTypes),
              'domain_ids': Set<String>.from(selectedDomains),
            }),
            child: Text(tr('اعتماد وإضافة','Approve & add')),
          ),
        ],
      ),
    ));
    if (acceptedSelection == null) return;
    final acceptedTypes = acceptedSelection['tax_type_ids'] ?? <String>{};
    final acceptedDomains = acceptedSelection['domain_ids'] ?? <String>{};
    if (acceptedTypes.isEmpty) return;

    try {
      var response = await Supabase.instance.client.functions.invoke(
        'tax-source-import',
        body: {
          'firm_id': widget.firmId,
          'candidate_id': candidate['id'],
          'tax_type_ids': acceptedTypes.toList(),
          'domain_ids': acceptedDomains.toList(),
        },
      );
      if (response.status < 200 || response.status >= 300) {
        throw Exception(response.data?.toString() ?? 'HTTP ${response.status}');
      }
      var result = Map<String, dynamic>.from(response.data as Map);

      // If the official URL is a directory/landing page, let the reviewer
      // choose the actual law/PDF before importing it.
      if (result['requires_document_selection'] == true) {
        final documents = List<Map<String, dynamic>>.from(
          (result['documents'] as List? ?? const []).map(
            (item) => Map<String, dynamic>.from(item as Map),
          ),
        );
        final selected = await showDialog<Map<String, dynamic>>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(tr('اختر المستند القانوني المطلوب', 'Choose the legal document')),
            content: SizedBox(
              width: 560,
              child: documents.isEmpty
                  ? Text(tr('لم يتم العثور على مستندات قابلة للاختيار.', 'No selectable documents were found.'))
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: documents.map((item) => ListTile(
                          leading: const Icon(Icons.picture_as_pdf_outlined),
                          title: Text(item['title']?.toString() ?? tr('مستند رسمي', 'Official document')),
                          subtitle: Text(item['url']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                          onTap: () => Navigator.pop(dialogContext, item),
                        )).toList(),
                      ),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(tr('إلغاء', 'Cancel')),
              ),
            ],
          ),
        );
        if (selected == null) return;
        response = await Supabase.instance.client.functions.invoke(
          'tax-source-import',
          body: {
            'firm_id': widget.firmId,
            'candidate_id': candidate['id'],
            'tax_type_ids': acceptedTypes.toList(),
            'domain_ids': acceptedDomains.toList(),
            'selected_document_url': selected['url'],
            'selected_document_title': selected['title'],
          },
        );
        if (response.status < 200 || response.status >= 300) {
          throw Exception(response.data?.toString() ?? 'HTTP ${response.status}');
        }
        result = Map<String, dynamic>.from(response.data as Map);
        if (result['requires_document_selection'] == true) {
          throw Exception(tr(
            'الرابط المختار ما زال يعرض صفحة تحتوي على مستندات أخرى. اختر رابط ملف PDF مباشر.',
            'The selected link still points to a page containing more documents. Select a direct PDF link.',
          ));
        }
      }
      await _load();
      if (!mounted) return;
      final documentId = result['document_id']?.toString();
      if (documentId == null || documentId.isEmpty) {
        throw Exception(tr('تم الاستيراد لكن لم يرجع النظام رقم المستند.','Import completed without a document ID.'));
      }
      // Import stores the original PDF first; extract its text in bounded two-page
      // requests immediately afterwards so large PDFs do not exhaust one Edge call.
      await _extractDocument(documentId);

      // Automatically analyze every newly approved/imported legal source after
      // extraction completes. Import remains successful if the AI provider is unavailable.
      try {
        final analysisResponse = await Supabase.instance.client.functions.invoke(
          'tax-ai-document-analyze',
          body: {'firm_id': widget.firmId, 'document_id': documentId},
        );
        if (analysisResponse.status < 200 || analysisResponse.status >= 300) {
          final details = analysisResponse.data;
          throw Exception(details is Map
              ? (details['provider_message'] ?? details['error'] ?? details).toString()
              : details.toString());
        }
        _message(tr(
          'تم اعتماد المستند واستخراج نصه وتحليله بالذكاء الاصطناعي بنجاح.',
          'Source approved, text extracted, and AI analysis completed.',
        ));
      } catch (analysisError) {
        _message(tr(
          'تم استيراد المستند، لكن تعذر التحليل التلقائي: $analysisError',
          'Document imported, but automatic AI analysis failed: $analysisError',
        ), error: true);
      }
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value), backgroundColor: error ? Theme.of(context).colorScheme.error : null));
  }

  String _status(String value) => switch (value) {
    'pending' => tr('بانتظار المراجعة','Pending review'),
    'importing' => tr('جارٍ الاستيراد','Import in progress'),
    'approved' => tr('معتمد','Approved'),
    'rejected' => tr('مستبعد','Rejected'),
    'imported' => tr('أضيف للمكتبة','Added to library'),
    _ => value,
  };

  String _documentType(String value) => switch (value) {
    'law' => tr('قانون','Law'),
    'executive_regulation' => tr('لائحة تنفيذية','Executive regulation'),
    'ministerial_decree' => tr('قرار وزاري','Ministerial decree'),
    'executive_instruction' => tr('تعليمات تنفيذية','Executive instruction'),
    'circular' => tr('منشور','Circular'),
    'periodical_book' => tr('كتاب دوري','Periodical book'),
    'official_guidance' => tr('دليل / إرشادات','Official guidance'),
    _ => tr('أخرى','Other'),
  };

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Column(children: [
      Text(tr('تعذر تحميل قائمة الاستيراد','Could not load import queue')),
      TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: Text(tr('إعادة المحاولة','Retry'))),
    ]));
    final rows = _candidates.where((row) => _filter == 'all' || row['status'] == _filter).toList();
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('مصادر الاستيراد والمراجعة','Source import & review'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(tr('اكتشاف المستندات من المواقع الرسمية، ثم مراجعتها واعتمادها يدويًا قبل إضافتها للمكتبة.','Discover documents from official sites, then manually review and approve them before adding them to the library.')),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text(tr('مصادر المعرفة القانونية','Legal knowledge sources'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
          if (widget.canManage) FilledButton.tonalIcon(
            onPressed: _addSource,
            icon: const Icon(Icons.add_link),
            label: Text(tr('إضافة موقع','Add website')),
          ),
        ]),
        const SizedBox(height: 8),
        for (final source in _sources)
          Card(child: ListTile(
            leading: const Icon(Icons.public),
            title: Text(source['source_name'].toString()),
            subtitle: Text('${source['base_url']}\n${tr('الفئة: ','Category: ')}${source['source_category'] ?? 'official'} • ${tr('الموثوقية: ','Trust: ')}${source['trust_level'] ?? 'unverified'} • ${tr('الموصل: ','Adapter: ')}${source['adapter_type'] ?? 'html'}\n${tr('آخر فحص: ','Last scan: ')}${source['last_scanned_at'] ?? tr('لم يتم بعد','Not scanned yet')}'),
            isThreeLine: true,
            trailing: widget.canManage ? Wrap(children: [
              IconButton(tooltip: tr('تعديل المصدر','Edit source'), onPressed: () => _editSource(source), icon: const Icon(Icons.edit_outlined)),
              IconButton(tooltip: tr('حذف المصدر','Delete source'), onPressed: () => _deleteSource(source), icon: const Icon(Icons.delete_outline, color: Colors.red)),
              IconButton(tooltip: tr('فحص الآن','Scan now'), onPressed: _scanning || source['is_active'] != true || !['html', 'pdf_repository'].contains(source['adapter_type'] ?? 'html') ? null : () => _scan(source),
                icon: _scanning ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync)),
            ]) : null,
          )),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(tr('المستندات المكتشفة','Discovered documents'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
          DropdownButton<String>(value: _filter, items: [
            DropdownMenuItem(value: 'pending', child: Text(tr('بانتظار المراجعة','Pending'))),
            DropdownMenuItem(value: 'imported', child: Text(tr('تمت إضافتها','Imported'))),
            DropdownMenuItem(value: 'rejected', child: Text(tr('مستبعدة','Rejected'))),
            DropdownMenuItem(value: 'all', child: Text(tr('الكل','All'))),
          ], onChanged: (value) => setState(() => _filter = value ?? 'pending')),
        ]),
        Expanded(child: rows.isEmpty
          ? Center(child: Text(tr('لا توجد مستندات في هذه القائمة. اضغط «فحص الآن» لاكتشاف المستندات.','No candidates in this list. Select Scan now to discover documents.')))
          : ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final item = rows[index];
              final pending = item['status'] == 'pending';
              return ListTile(
                leading: Icon(item['content_type'] == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.article_outlined),
                title: Text(item['title'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${_documentType(item['detected_document_type'].toString())} • ${_status(item['status'].toString())}\n${item['source_url']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                isThreeLine: true,
                onTap: () => launchUrl(Uri.parse(item['source_url'].toString()), mode: LaunchMode.externalApplication),
                trailing: widget.canManage ? Wrap(children: [
                  if (item['status'] != 'imported')
                    IconButton(tooltip: tr('تعديل بيانات المستند','Edit candidate'), onPressed: () => _editCandidate(item), icon: const Icon(Icons.edit_outlined)),
                  if (pending) IconButton(tooltip: tr('اعتماد','Approve'), onPressed: () => _review(item, approve: true), icon: const Icon(Icons.check_circle_outline, color: Colors.green)),
                  if (pending) IconButton(tooltip: tr('استبعاد','Reject'), onPressed: () => _review(item, approve: false), icon: const Icon(Icons.remove_circle_outline)),
                  if (item['status'] == 'imported') ...[
                    IconButton(
                      tooltip: tr('استخراج النص من الملف','Extract text from PDF'),
                      onPressed: _extracting ? null : () => _extractText(item),
                      icon: _extracting
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.text_snippet_outlined),
                    ),
                    IconButton(tooltip: tr('عرض النص والملف المحفوظ','View extracted text and stored file'), onPressed: () => _viewExtractedText(item), icon: const Icon(Icons.description_outlined)),
                  ],
                ]) : item['status'] == 'imported' ? IconButton(
                  tooltip: tr('عرض النص والملف المحفوظ','View extracted text and stored file'),
                  onPressed: () => _viewExtractedText(item),
                  icon: const Icon(Icons.description_outlined),
                ) : null,
              );
            },
          )),
      ]),
    );
  }
}


class _CandidateDraft {
  const _CandidateDraft({required this.title, required this.url, required this.type, required this.publishedAt});
  final String title, url, type;
  final DateTime? publishedAt;
}

class _CandidateEditDialog extends StatefulWidget {
  const _CandidateEditDialog({required this.locale, required this.candidate});
  final String locale;
  final Map<String, dynamic> candidate;
  @override
  State<_CandidateEditDialog> createState() => _CandidateEditDialogState();
}
class _CandidateEditDialogState extends State<_CandidateEditDialog> {
  late final _title = TextEditingController(text: widget.candidate['title']?.toString() ?? '');
  late final _url = TextEditingController(text: widget.candidate['source_url']?.toString() ?? '');
  late String _type = widget.candidate['detected_document_type']?.toString() ?? 'other';
  DateTime? _published;
  @override
  void initState() {
    super.initState();
    _published = DateTime.tryParse(widget.candidate['published_at']?.toString() ?? '');
  }
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  @override
  void dispose() { _title.dispose(); _url.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('تعديل المستند المكتشف','Edit discovered document')),
    content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _title, decoration: InputDecoration(labelText: tr('عنوان المستند','Document title'))),
      const SizedBox(height: 10),
      TextField(controller: _url, keyboardType: TextInputType.url, decoration: InputDecoration(labelText: tr('رابط المستند','Document URL'))),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: _type,
        decoration: InputDecoration(labelText: tr('نوع المستند','Document type')),
        items: const ['law','executive_regulation','ministerial_decree','executive_instruction','circular','periodical_book','official_guidance','court_ruling','other']
          .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
        onChanged: (v) => setState(() => _type = v ?? 'other'),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: () async {
          final d = await showDatePicker(context: context, initialDate: _published ?? DateTime.now(), firstDate: DateTime(1900), lastDate: DateTime(2200));
          if (d != null) setState(() => _published = d);
        },
        icon: const Icon(Icons.event),
        label: Text(_published == null ? tr('تاريخ الإصدار (اختياري)','Publication date (optional)') : _published!.toIso8601String().substring(0,10)),
      ),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
      FilledButton(onPressed: () {
        final title = _title.text.trim(); final raw = _url.text.trim(); final uri = Uri.tryParse(raw);
        if (title.isEmpty || uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
        Navigator.pop(context, _CandidateDraft(title: title, url: raw, type: _type, publishedAt: _published));
      }, child: Text(tr('حفظ التعديلات','Save changes'))),
    ],
  );
}

class _ImportSourceDraft {
  const _ImportSourceDraft({required this.name, required this.url, required this.category, required this.trustLevel, required this.adapterType, required this.allowedHosts});
  final String name;
  final String url;
  final String category;
  final String trustLevel;
  final String adapterType;
  final List<String> allowedHosts;
}

class _ImportSourceDialog extends StatefulWidget {
  const _ImportSourceDialog({required this.locale, this.source});
  final String locale;
  final Map<String, dynamic>? source;
  @override
  State<_ImportSourceDialog> createState() => _ImportSourceDialogState();
}

class _ImportSourceDialogState extends State<_ImportSourceDialog> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _allowedHosts = TextEditingController();
  String _category = 'official';
  String _trustLevel = 'primary';
  String _adapterType = 'html';
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  @override
  void initState() {
    super.initState();
    _name.text = widget.source?['source_name']?.toString() ?? '';
    _url.text = widget.source?['base_url']?.toString() ?? '';
    final hosts = widget.source?['allowed_hosts'];
    _allowedHosts.text = hosts is List ? hosts.join(', ') : (Uri.tryParse(_url.text)?.host ?? '');
    _category = widget.source?['source_category']?.toString() ?? 'official';
    _trustLevel = widget.source?['trust_level']?.toString() ?? 'primary';
    _adapterType = widget.source?['adapter_type']?.toString() ?? 'html';
  }
  @override
  void dispose() { _name.dispose(); _url.dispose(); _allowedHosts.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.source == null ? tr('إضافة مصدر قانوني','Add a legal source') : tr('تعديل المصدر القانوني','Edit legal source')),
    content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _name, decoration: InputDecoration(
        labelText: tr('اسم الجهة / الموقع *','Agency / website name *'),
        border: const OutlineInputBorder(),
      )),
      const SizedBox(height: 12),
      TextField(controller: _url, keyboardType: TextInputType.url, decoration: InputDecoration(
        labelText: tr('الرابط الأساسي *','Base URL *'),
        hintText: 'https://example.com/legal',
        helperText: tr('استخدم HTTPS. سيتم فحص النطاقات المدرجة صراحةً فقط.','Use HTTPS. Only explicitly allowlisted hostnames will be scanned.'),
        border: const OutlineInputBorder(),
      )),
      const SizedBox(height: 12),
      TextField(controller: _allowedHosts, decoration: InputDecoration(labelText: tr('النطاقات المسموح بها (افصل بينها بفاصلة) *','Allowed hostnames (comma-separated) *'), helperText: tr('أضف النطاق الأساسي وأي نطاقات تحويل أو ملفات تابعة تثق بها.','Include the base hostname and any trusted redirect or file hosts.'), border: const OutlineInputBorder())),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(initialValue: _category, decoration: InputDecoration(labelText: tr('فئة المصدر','Source category')), items: const ['official','judicial','professional','academic','internal'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _category = v ?? 'official')),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(initialValue: _trustLevel, decoration: InputDecoration(labelText: tr('مستوى الموثوقية','Trust level')), items: const ['primary','official_secondary','professional','academic','unverified'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _trustLevel = v ?? 'unverified')),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(initialValue: _adapterType, decoration: InputDecoration(labelText: tr('نوع الموصل','Connector type')), items: const ['html','pdf_repository','sitemap','rss','manual','search_api'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) => setState(() => _adapterType = v ?? 'html')),
      const SizedBox(height: 8),
      Text(tr('الموصلات HTML وPDF Repository متاحة للفحص الحالي. بقية الموصلات تُسجل الآن وتُفعّل عند استكمال محركاتها.','HTML and PDF Repository are supported by the current scanner. Other adapters can be registered now and will be enabled when their connectors are implemented.'), style: Theme.of(context).textTheme.bodySmall),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
      FilledButton(onPressed: () {
        final name = _name.text.trim();
        var raw = _url.text.trim();
        if (name.isEmpty || raw.isEmpty) return;
        if (!raw.startsWith('https://')) raw = 'https://$raw';
        final uri = Uri.tryParse(raw);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return;
        final hosts = _allowedHosts.text.split(',').map((v) => v.trim().toLowerCase()).where((v) => v.isNotEmpty).toSet();
        hosts.add(uri.host.toLowerCase());
        final validHost = RegExp(r'^[a-z0-9.-]+$');
        if (hosts.any((h) => !validHost.hasMatch(h) || h.startsWith('.') || h.endsWith('.') || h.contains('..') || h.contains(':'))) return;
        Navigator.pop(context, _ImportSourceDraft(name: name, url: uri.replace(fragment: '').toString(), category: _category, trustLevel: _trustLevel, adapterType: _adapterType, allowedHosts: hosts.toList()));
      }, child: Text(tr('حفظ','Save'))),
    ],
  );
}
