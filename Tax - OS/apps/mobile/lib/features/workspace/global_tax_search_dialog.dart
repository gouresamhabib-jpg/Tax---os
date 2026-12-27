import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_environment.dart';

class GlobalTaxSearchDialog extends StatefulWidget {
  const GlobalTaxSearchDialog({
    required this.locale,
    required this.firmId,
    super.key,
  });

  final String locale;
  final String firmId;

  @override
  State<GlobalTaxSearchDialog> createState() => _GlobalTaxSearchDialogState();
}

class _GlobalTaxSearchDialogState extends State<GlobalTaxSearchDialog> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  final _controller = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _results = [];
  bool _loading = false;
  String? _error;
  int _requestId = 0;

  bool get _ar => widget.locale == 'ar';
  String tr(String ar, String en) => _ar ? ar : en;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final requestId = ++_requestId;
    if (value.trim().isEmpty) {
      setState(() {
        _results = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _search(value.trim(), requestId);
    });
  }

  Future<void> _search(String query, int requestId) async {
    try {
      final response = await _db.rpc('search_tax_knowledge', params: {
        'p_firm_id': widget.firmId,
        'p_query': query,
        'p_limit': 50,
        'p_offset': 0,
      });
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _results = List<Map<String, dynamic>>.from(response as List);
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _openResult(Map<String, dynamic> result) async {
    final kind = result['source_kind']?.toString() ?? 'document';
    final sourceId = result['source_id']?.toString();
    final parentId = result['parent_id']?.toString();
    try {
      if (kind == 'appeal') {
        final record = await _db.from('tax_appeal_cases').select(
          'id, title, tax_type, tax_year, dispute_subject, decision_authority, tax_office, reference_number, case_date, facts, legal_basis, legal_articles, committee_decision, outcome, appeal_memo, keywords',
        ).eq('firm_id', widget.firmId).eq('id', sourceId ?? '').single();
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(record['title']?.toString() ?? tr('حالة طعن','Appeal case')),
            content: SizedBox(
              width: 620,
              child: SingleChildScrollView(
                child: SelectableText([
                  if (record['reference_number'] != null) '${tr('رقم المرجع','Reference')}: ${record['reference_number']}',
                  if (record['tax_type'] != null) '${tr('نوع الضريبة','Tax type')}: ${record['tax_type']}',
                  if (record['tax_year'] != null) '${tr('السنة الضريبية','Tax year')}: ${record['tax_year']}',
                  if (record['dispute_subject'] != null) '\n${tr('موضوع النزاع','Dispute subject')}:\n${record['dispute_subject']}',
                  if (record['facts'] != null) '\n${tr('الوقائع','Facts')}:\n${record['facts']}',
                  if (record['legal_basis'] != null) '\n${tr('الأساس القانوني','Legal basis')}:\n${record['legal_basis']}',
                  if (record['legal_articles'] != null) '\n${tr('المواد القانونية','Legal articles')}:\n${record['legal_articles']}',
                  if (record['committee_decision'] != null) '\n${tr('قرار اللجنة','Committee decision')}:\n${record['committee_decision']}',
                  if (record['outcome'] != null) '\n${tr('النتيجة','Outcome')}:\n${record['outcome']}',
                ].join('\n')),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إغلاق','Close'))),
            ],
          ),
        );
        return;
      }

      final documentId = kind == 'article' ? parentId : sourceId;
      final document = await _db.from('tax_knowledge_documents').select(
        'id, title, document_type, document_number, document_year, issuing_authority, source_url, summary, extracted_text, verification_status',
      ).eq('firm_id', widget.firmId).eq('id', documentId ?? '').single();
      if (!mounted) return;
      final extracted = document['extracted_text']?.toString() ?? '';
      final summary = document['summary']?.toString() ?? '';
      final sourceUrl = document['source_url']?.toString() ?? '';
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(document['title']?.toString() ?? tr('المصدر','Source')),
          content: SizedBox(
            width: 680,
            child: SingleChildScrollView(
              child: SelectableText([
                if (document['document_number'] != null) '${tr('رقم المستند','Document no.')}: ${document['document_number']}',
                if (document['document_year'] != null) '${tr('السنة','Year')}: ${document['document_year']}',
                if (document['issuing_authority'] != null) '${tr('جهة الإصدار','Issuing authority')}: ${document['issuing_authority']}',
                if (summary.isNotEmpty) '\n${tr('الملخص','Summary')}:\n$summary',
                if (extracted.isNotEmpty) '\n${tr('النص المستخرج','Extracted text')}:\n${extracted.substring(0, extracted.length > 12000 ? 12000 : extracted.length)}',
              ].join('\n')),
            ),
          ),
          actions: [
            if (sourceUrl.startsWith('https://'))
              TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(sourceUrl), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new),
                label: Text(tr('فتح المصدر الأصلي','Open original source')),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إغلاق','Close'))),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('تعذر فتح المرجع: $error','Could not open reference: $error'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 760,
      height: 650,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('البحث الشامل في TaxOS','TaxOS global search'),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _onChanged,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr('ابحث في النصوص والمواد والطعون...','Search laws, articles and appeal cases...'),
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (value) {
                _debounce?.cancel();
                _search(value.trim(), ++_requestId);
              },
            ),
            const SizedBox(height: 12),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(tr('تعذر تنفيذ البحث: $_error','Search failed: $_error')),
              ),
            if (!_loading && _error == null && _controller.text.trim().isNotEmpty && _results.isEmpty)
              Expanded(child: Center(child: Text(tr('لا توجد نتائج مطابقة.','No matching results.')))),
            if (_controller.text.trim().isEmpty)
              Expanded(child: Center(child: Text(tr('اكتب كلمة أو عبارة للبحث في كل المصادر والطعون.','Enter a word or phrase to search all sources and appeal cases.')))),
            if (_results.isNotEmpty)
              Expanded(
                child: ListView.separated(
                  itemCount: _results.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = _results[index];
                    final kind = item['source_kind']?.toString() ?? 'document';
                    final title = item['title']?.toString() ?? tr('بدون عنوان','Untitled');
                    final reference = item['reference_text']?.toString() ?? '';
                    final snippet = item['snippet']?.toString() ?? '';
                    final typeLabel = kind == 'appeal'
                        ? tr('طعن سابق','Appeal precedent')
                        : kind == 'article'
                            ? tr('مادة قانونية','Legal article')
                            : tr('مستند تشريعي','Legal document');
                    return ListTile(
                      leading: Icon(kind == 'appeal' ? Icons.gavel_outlined : Icons.menu_book_outlined),
                      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text([typeLabel, if (reference.isNotEmpty) reference, if (snippet.isNotEmpty) snippet].join(' • '), maxLines: 3, overflow: TextOverflow.ellipsis),
                      onTap: () => _openResult(item),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
