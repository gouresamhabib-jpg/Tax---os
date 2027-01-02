import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'tax_appeal_cases_panel.dart';
import 'tax_agent_learning_panel.dart';
import 'tax_knowledge_article_candidates_panel.dart';

import '../../core/config/app_environment.dart';

class TaxKnowledgeCenterPanel extends StatefulWidget {
  const TaxKnowledgeCenterPanel({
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
  State<TaxKnowledgeCenterPanel> createState() => _TaxKnowledgeCenterPanelState();
}

class _TaxKnowledgeCenterPanelState extends State<TaxKnowledgeCenterPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  final _search = TextEditingController();
  final _textSearch = TextEditingController();
  Timer? _textSearchDebounce;
  List<Map<String, dynamic>> _textSearchResults = [];
  bool _textSearchLoading = false;
  String? _textSearchError;
  int _textSearchRequestId = 0;
  List<Map<String, dynamic>> _types = [];
  List<Map<String, dynamic>> _domains = [];
  List<Map<String, dynamic>> _domainLinks = [];
  List<Map<String, dynamic>> _documents = [];
  List<Map<String, dynamic>> _links = [];
  String? _selectedDomainId;
  List<Map<String, dynamic>> _articles = [];
  List<Map<String, dynamic>> _appealCases = [];
  List<Map<String, dynamic>> _serverSearchResults = [];
  Timer? _searchDebounce;
  bool _serverSearchReady = false;
  bool _serverSearchLoading = false;
  bool _serverSearchLoadingMore = false;
  bool _serverSearchHasMore = false;
  int _serverSearchOffset = 0;
  String? _serverSearchError;
  final _memoFacts = TextEditingController();
  final _memoIssue = TextEditingController();
  final _memoTaxType = TextEditingController();
  final _memoRelief = TextEditingController();
  String _memoPreview = '';
  String? _selectedTypeId;
  String _category = 'all';
  String _activeTool = 'all';
  bool _loading = true;
  bool _repairingText = false;
  String? _error;

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  static const _documentTypes = <String, String>{
    'law': 'قانون',
    'executive_regulation': 'لائحة تنفيذية',
    'ministerial_decree': 'قرار وزاري',
    'executive_instruction': 'تعليمات تنفيذية',
    'circular': 'منشور',
    'periodical_book': 'كتاب دوري',
    'official_guidance': 'إرشادات رسمية',
    'court_ruling': 'حكم قضائي',
    'other': 'أخرى',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _textSearchDebounce?.cancel();
    _search.dispose();
    _textSearch.dispose();
    _memoFacts.dispose();
    _memoIssue.dispose();
    _memoTaxType.dispose();
    _memoRelief.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    setState(() {
      _serverSearchResults = [];
      _serverSearchReady = false;
      _serverSearchError = null;
      _serverSearchLoading = value.trim().isNotEmpty;
      _serverSearchLoadingMore = false;
      _serverSearchHasMore = false;
      _serverSearchOffset = 0;
    });
    if (value.trim().isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 350), _runGlobalSearch);
  }

  static const int _searchPageSize = 100;

  void _onTextSearchChanged(String value) {
    _textSearchDebounce?.cancel();
    final requestId = ++_textSearchRequestId;
    setState(() {
      _textSearchResults = [];
      _textSearchError = null;
      _textSearchLoading = value.trim().isNotEmpty;
      if (value.trim().isNotEmpty) _activeTool = 'search';
    });
    if (value.trim().isEmpty) return;
    _textSearchDebounce = Timer(const Duration(milliseconds: 350), () {
      _runTextSearch(value.trim(), requestId);
    });
  }

  Future<void> _runTextSearch(String query, int requestId) async {
    try {
      final response = await _db.rpc('search_tax_knowledge', params: {
        'p_firm_id': widget.firmId,
        'p_query': query,
        'p_limit': 100,
        'p_offset': 0,
      });
      if (!mounted || requestId != _textSearchRequestId) return;
      setState(() {
        _textSearchResults = List<Map<String, dynamic>>.from(response as List);
        _textSearchLoading = false;
        _textSearchError = null;
      });
    } catch (error) {
      if (!mounted || requestId != _textSearchRequestId) return;
      setState(() {
        _textSearchLoading = false;
        _textSearchError = error.toString();
      });
    }
  }

  Widget _buildExistingSearchResultsCompact() {
    final results = _globalSearchResults;
    return SizedBox(
      height: 190,
      child: Column(children: [
        if (_serverSearchLoading) const LinearProgressIndicator(),
        Expanded(
          child: results.isEmpty
              ? Center(child: Text(tr('لا توجد مراجع مطابقة للبحث الأول.','No matching references for the first search.')))
              : ListView.separated(
                  itemCount: results.length > 8 ? 8 : results.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final result = results[index];
                    final isDocument = result['kind'] == 'document';
                    return ListTile(
                      dense: true,
                      leading: Icon(isDocument ? Icons.menu_book_outlined : Icons.gavel_outlined),
                      title: Text(result['title']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(result['snippet']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.open_in_new, size: 16),
                      onTap: () => _openGlobalSearchResult(result),
                    );
                  },
                ),
        ),
      ]),
    );
  }

  Widget _buildTextSearchResults() {
    if (_textSearchLoading) {
      return const Expanded(child: Center(child: CircularProgressIndicator()));
    }
    if (_textSearchError != null) {
      return Expanded(child: Center(child: Text(
        tr('تعذر البحث داخل النصوص: ${_textSearchError!}', 'Text search failed: ${_textSearchError!}'),
      )));
    }
    if (_textSearchResults.isEmpty) {
      return Expanded(child: Center(child: Text(tr('لا توجد فقرات مطابقة.','No matching passages found.'))));
    }
    return Expanded(
      child: ListView.separated(
        itemCount: _textSearchResults.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final row = _textSearchResults[index];
          final kind = row['source_kind']?.toString() ?? 'document';
          final result = <String, dynamic>{
            'kind': kind == 'appeal' ? 'appeal' : 'document',
            'sourceKind': kind,
            'sourceId': row['source_id'],
            'id': kind == 'article' ? row['parent_id'] : row['source_id'],
            'title': row['title'],
            'reference': row['reference_text'],
            'snippet': row['snippet'],
          };
          final type = kind == 'appeal'
              ? tr('سابقة / طعن','Appeal precedent')
              : kind == 'article'
                  ? tr('مادة قانونية','Legal article')
                  : tr('نص مستخرج من مستند','Extracted document text');
          final snippet = row['snippet']?.toString() ?? '';
          return Card(
            margin: const EdgeInsets.symmetric(vertical: 5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(type, style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 6),
                SelectableText(
                  snippet.isEmpty ? tr('لم يتم إرجاع مقتطف نصي لهذه النتيجة.','No text excerpt was returned for this result.') : snippet,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.6),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: Text(
                    [row['title'], row['reference_text']].where((x) => x != null && x.toString().trim().isNotEmpty).join(' • '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  )),
                  TextButton.icon(
                    onPressed: () => _openGlobalSearchResult(result),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text(tr('فتح المرجع','Open reference')),
                  ),
                ]),
              ]),
            ),
          );
        },
      ),
    );
  }


  List<Map<String, dynamic>> _mapGlobalSearchRows(List rows) {
    return rows.map((row) {
      final item = Map<String, dynamic>.from(row as Map);
      final kind = item['source_kind']?.toString() ?? 'document';
      return <String, dynamic>{
        'kind': kind == 'appeal' ? 'appeal' : 'document',
        'sourceKind': kind,
        'sourceId': item['source_id'],
        'id': kind == 'article' ? item['parent_id'] : item['source_id'],
        'title': item['title'],
        'reference': item['reference_text'],
        'snippet': item['snippet'],
      };
    }).toList();
  }

  Future<void> _runGlobalSearch() async {
    final query = _search.text.trim();
    if (query.isEmpty || !mounted) return;
    try {
      final response = await _db.rpc('search_tax_knowledge', params: {
        'p_firm_id': widget.firmId,
        'p_query': query,
        'p_limit': _searchPageSize,
        'p_offset': 0,
      });
      if (!mounted || query != _search.text.trim()) return;
      final rows = List<Map<String, dynamic>>.from(response as List);
      setState(() {
        _serverSearchResults = _mapGlobalSearchRows(rows);
        _serverSearchOffset = rows.length;
        _serverSearchHasMore = rows.length == _searchPageSize;
        _serverSearchReady = true;
        _serverSearchLoading = false;
        _serverSearchLoadingMore = false;
        _serverSearchError = null;
      });
    } catch (e) {
      if (!mounted || query != _search.text.trim()) return;
      setState(() {
        _serverSearchReady = false;
        _serverSearchLoading = false;
        _serverSearchLoadingMore = false;
        _serverSearchHasMore = false;
        _serverSearchError = e.toString();
      });
    }
  }

  Future<void> _loadMoreGlobalSearchResults() async {
    if (!_serverSearchHasMore || _serverSearchLoadingMore) return;
    final query = _search.text.trim();
    if (query.isEmpty || !mounted) return;
    setState(() => _serverSearchLoadingMore = true);
    try {
      final response = await _db.rpc('search_tax_knowledge', params: {
        'p_firm_id': widget.firmId,
        'p_query': query,
        'p_limit': _searchPageSize,
        'p_offset': _serverSearchOffset,
      });
      if (!mounted || query != _search.text.trim()) return;
      final rows = List<Map<String, dynamic>>.from(response as List);
      setState(() {
        _serverSearchResults = [..._serverSearchResults, ..._mapGlobalSearchRows(rows)];
        _serverSearchOffset += rows.length;
        _serverSearchHasMore = rows.length == _searchPageSize;
        _serverSearchLoadingMore = false;
        _serverSearchError = null;
      });
    } catch (e) {
      if (!mounted || query != _search.text.trim()) return;
      setState(() {
        _serverSearchLoadingMore = false;
        _serverSearchError = e.toString();
      });
    }
  }

  Future<void> _openGlobalSearchResult(Map<String, dynamic> result) async {
    try {
      if (result['kind'] == 'appeal') {
        final appealCase = result['case'] is Map
            ? Map<String, dynamic>.from(result['case'] as Map)
            : Map<String, dynamic>.from(await _db.from('tax_appeal_cases')
                .select('id, title, tax_type, tax_year, dispute_subject, decision_authority, tax_office, reference_number, case_date, facts, legal_basis, legal_articles, committee_decision, outcome, appeal_memo, keywords')
                .eq('firm_id', widget.firmId)
                .eq('id', result['sourceId'] ?? result['id'])
                .single());
        if (mounted) await _showAppealSearchResult(appealCase);
        return;
      }
      final document = result['document'] is Map
          ? Map<String, dynamic>.from(result['document'] as Map)
          : Map<String, dynamic>.from(await _db.from('tax_knowledge_documents')
              .select('*')
              .eq('firm_id', widget.firmId)
              .eq('id', result['id'])
              .single());
      if (mounted) await _showDocument(document);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('تعذر فتح المرجع: $e', 'Could not open reference: $e'))),
      );
    }
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final types = await _db.from('tax_knowledge_tax_types')
          .select('id, code, name_ar, name_en, sort_order')
          .eq('firm_id', widget.firmId)
          .eq('is_active', true)
          .order('sort_order');
      final domains = await _db.from('tax_knowledge_domains')
          .select('id, parent_id, code, name_ar, name_en, sort_order')
          .eq('firm_id', widget.firmId).eq('is_active', true).order('sort_order');
      final documents = await _db.from('tax_knowledge_documents')
          .select('id, document_type, title, document_number, document_year, issuing_authority, issued_at, effective_from, effective_to, legal_status, source_url, storage_path, summary, extracted_text, extraction_quality, verification_status, created_at')
          .eq('firm_id', widget.firmId)
          .order('document_year', ascending: false);
      final domainLinks = documents.isEmpty
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(await _db.from('tax_knowledge_document_domains')
              .select('document_id, domain_id').eq('firm_id', widget.firmId));
      final articles = await _db.from('tax_knowledge_articles')
          .select('id, document_id, article_number, article_title, article_text, effective_from, effective_to, version_label')
          .eq('firm_id', widget.firmId)
          .order('article_number');
      final links = documents.isEmpty
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(await _db.from('tax_knowledge_document_tax_types')
              .select('document_id, tax_type_id')
              .eq('firm_id', widget.firmId));
      final appealCases = List<Map<String, dynamic>>.from(await _db.from('tax_appeal_cases')
          .select('id, title, tax_type, tax_year, dispute_subject, decision_authority, tax_office, reference_number, case_date, facts, legal_basis, legal_articles, committee_decision, outcome, appeal_memo, keywords')
          .eq('firm_id', widget.firmId)
          .order('case_date', ascending: false, nullsFirst: false)
          .limit(1000));
      if (!mounted) return;
      setState(() {
        _types = List<Map<String, dynamic>>.from(types);
        _domains = List<Map<String, dynamic>>.from(domains);
        _domainLinks = domainLinks;
        _documents = List<Map<String, dynamic>>.from(documents);
        _links = links;
        _articles = List<Map<String, dynamic>>.from(articles);
        _appealCases = appealCases;
        _loading = false;
      });
      unawaited(_repairLowQualityDocuments(List<Map<String, dynamic>>.from(documents)));
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _repairLowQualityDocuments(List<Map<String, dynamic>> documents) async {
    if (!widget.canManage || _repairingText) return;
    final targets = documents
        .where((doc) => doc['extraction_quality'] == 'needs_repair')
        .toList()
      ..sort((a, b) {
        final aTitle = (a['title'] ?? '').toString();
        final bTitle = (b['title'] ?? '').toString();
        final aPriority = aTitle.contains('التصرفات العقارية') ? 0 : 1;
        final bPriority = bTitle.contains('التصرفات العقارية') ? 0 : 1;
        return aPriority.compareTo(bPriority);
      });
    final repairTargets = targets.take(3).toList();
    if (repairTargets.isEmpty) return;

    _repairingText = true;
    var repairedAny = false;
    try {
      for (final document in repairTargets) {
        var done = false;
        var batches = 0;
        Map<String, dynamic> extractionResult = {};
        while (!done && batches < 260) {
          final response = await Supabase.instance.client.functions.invoke(
            'tax-document-extract',
            body: {
              'firm_id': widget.firmId,
              'document_id': document['id'],
              'force_reprocess': true,
            },
          );
          if (response.status < 200 || response.status >= 300) {
            throw Exception(response.data?.toString() ?? 'HTTP ${response.status}');
          }
          extractionResult = Map<String, dynamic>.from(response.data as Map);
          done = extractionResult['done'] == true;
          batches++;
        }
        if (done && extractionResult['extraction_quality'] == 'repaired') {
          try {
            await Supabase.instance.client.functions.invoke(
              'tax-ai-document-analyze',
              body: {
                'firm_id': widget.firmId,
                'document_id': document['id'],
              },
            );
          } catch (_) {
            // Searchable source text remains repaired even if AI analysis is unavailable.
          }
        }
        repairedAny = repairedAny || done;
      }
      if (mounted && repairedAny) await _load();
    } catch (_) {
      // A failed repair never blocks normal Research Center use; the original
      // PDF remains available from its source link.
    } finally {
      _repairingText = false;
    }
  }

  List<Map<String, dynamic>> get _visibleDocuments {
    final q = _normalizeSearch(_search.text);
    return _documents.where((doc) {
      final linked = _links.where((x) => x['document_id'] == doc['id']).map((x) => x['tax_type_id']).toSet();
      final typeMatches = _selectedTypeId == null || linked.contains(_selectedTypeId);
      final categoryMatches = _category == 'all' || doc['document_type'] == _category;
      final selectedDomainRows = _domains.where((d) => d['id'] == _selectedDomainId).toList();
      final domainIds = selectedDomainRows.isEmpty ? <String>{} : <String>{
        _selectedDomainId!,
        ..._domains.where((d) => d['parent_id'] == _selectedDomainId).map((d) => d['id'].toString()),
      };
      final docDomainIds = _domainLinks.where((x) => x['document_id'] == doc['id']).map((x) => x['domain_id'].toString()).toSet();
      final domainMatches = _selectedDomainId == null || docDomainIds.intersection(domainIds).isNotEmpty;
      final linkedArticles = _articles.where((a) => a['document_id'] == doc['id']);
      final articleText = linkedArticles.map((a) => [a['article_number'], a['article_title'], a['article_text'], a['version_label']].whereType<Object>().join(' ')).join(' ');
      final haystack = _normalizeSearch([
        doc['title'], doc['document_number'], doc['document_year'], doc['issuing_authority'],
        doc['summary'], doc['extracted_text'], articleText,
      ].whereType<Object>().join(' '));
      final toolMatches = _activeTool != 'instructions' || const {'executive_instruction','circular','periodical_book','official_guidance'}.contains(doc['document_type']);
      final lawMatches = _activeTool != 'laws' || const {'law','executive_regulation','ministerial_decree'}.contains(doc['document_type']);
      final articleMatches = _activeTool != 'articles' || linkedArticles.isNotEmpty;
      return typeMatches && domainMatches && categoryMatches && toolMatches && lawMatches && articleMatches && (q.isEmpty || haystack.contains(q));
    }).toList();
  }

  String _normalizeSearch(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي')
      .replaceAll('ة', 'ه')
      .replaceAll(RegExp(r'[ًٌٍَُِّْـ]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _searchSnippet(String value) {
    final query = _search.text.trim().toLowerCase();
    final index = query.isEmpty ? -1 : value.toLowerCase().indexOf(query);
    final start = index < 0 ? 0 : (index - 120).clamp(0, value.length).toInt();
    final end = (start + 360).clamp(0, value.length).toInt();
    final excerpt = value.substring(start, end);
    return '${start > 0 ? '…' : ''}$excerpt${end < value.length ? '…' : ''}';
  }

  bool _isElectronicInvoiceDocument(Map<String, dynamic> doc) {
    final documentId = doc['id'];
    final linkedDomainIds = _domainLinks
        .where((link) => link['document_id'] == documentId)
        .map((link) => link['domain_id'])
        .toSet();
    final hasElectronicDomain = _domains.any((domain) =>
        linkedDomainIds.contains(domain['id']) &&
        const {'e_invoice', 'e_receipt', 'electronic_invoice_receipt'}
            .contains(domain['code']));
    final title = _normalizeSearch(doc['title']?.toString() ?? '');
    final explicitElectronicTitle = title.contains('الفاتوره الالكترونيه') ||
        title.contains('الايصال الالكتروني') ||
        title.contains('منظومه الفاتوره') ||
        title.contains('منظومه الايصال');
    return hasElectronicDomain || explicitElectronicTitle;
  }

  List<Map<String, dynamic>> get _globalSearchResults {
    if (_serverSearchReady) return _serverSearchResults;
    final query = _normalizeSearch(_search.text);
    if (query.isEmpty) return [];
    final results = <Map<String, dynamic>>[];
    for (final doc in _documents) {
      if (_isElectronicInvoiceDocument(doc)) continue;
      final linkedArticles = _articles.where((a) => a['document_id'] == doc['id']);
      final articleText = linkedArticles.map((a) => [
        a['article_number'], a['article_title'], a['article_text'], a['version_label'],
      ].whereType<Object>().join(' ')).join(' ');
      final searchable = _normalizeSearch([
        doc['title'], doc['document_number'], doc['document_year'], doc['issuing_authority'],
        doc['summary'], doc['extracted_text'], articleText,
      ].whereType<Object>().join(' '));
      if (searchable.contains(query)) {
        final sourceText = (doc['extracted_text'] ?? doc['summary'] ?? doc['title']).toString();
        results.add({
          'kind': 'document', 'id': doc['id'], 'title': doc['title'],
          'reference': [
            if ((doc['document_number'] ?? '').toString().isNotEmpty) 'رقم ${doc['document_number']}',
            if (doc['document_year'] != null) 'سنة ${doc['document_year']}',
            if ((doc['issuing_authority'] ?? '').toString().isNotEmpty) doc['issuing_authority'],
          ].join(' • '),
          'snippet': _searchSnippet(sourceText),
          'document': doc,
        });
      }
    }
    for (final appealCase in _appealCases) {
      final searchable = _normalizeSearch([
        appealCase['title'], appealCase['tax_type'], appealCase['tax_year'],
        appealCase['dispute_subject'], appealCase['decision_authority'],
        appealCase['tax_office'], appealCase['reference_number'], appealCase['case_date'],
        appealCase['facts'], appealCase['legal_basis'], appealCase['legal_articles'],
        appealCase['committee_decision'], appealCase['outcome'], appealCase['appeal_memo'],
        ...(appealCase['keywords'] as List? ?? const []),
      ].whereType<Object>().join(' '));
      if (searchable.contains(query)) {
        final sourceText = [
          appealCase['facts'], appealCase['legal_basis'], appealCase['legal_articles'],
          appealCase['committee_decision'], appealCase['appeal_memo'],
        ].whereType<Object>().join(' ');
        results.add({
          'kind': 'appeal', 'id': appealCase['id'], 'title': appealCase['title'],
          'reference': [
            appealCase['tax_type'], appealCase['dispute_subject'],
            if (appealCase['reference_number'] != null) 'مرجع ${appealCase['reference_number']}',
            if (appealCase['case_date'] != null) appealCase['case_date'],
            if (appealCase['outcome'] != null) appealCase['outcome'],
          ].whereType<Object>().join(' • '),
          'snippet': sourceText.isEmpty ? 'تطابق في بيانات الحالة أو الكلمات المفتاحية.' : _searchSnippet(sourceText),
          'case': appealCase,
        });
      }
    }
    return results;
  }

  Future<void> _showAppealSearchResult(Map<String, dynamic> appealCase) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(appealCase['title']?.toString() ?? ''),
        content: SizedBox(
          width: 680,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _detail(tr('نوع الضريبة','Tax type'), appealCase['tax_type']?.toString() ?? '—'),
              _detail(tr('موضوع النزاع','Dispute subject'), appealCase['dispute_subject']?.toString() ?? '—'),
              _detail(tr('رقم المرجع / الجهة','Reference / authority'),
                '${appealCase['reference_number'] ?? '—'} / ${appealCase['decision_authority'] ?? '—'}'),
              _detail(tr('الوقائع','Facts'), appealCase['facts']?.toString() ?? '—'),
              _detail(tr('الأساس القانوني','Legal basis'), appealCase['legal_basis']?.toString() ?? '—'),
              _detail(tr('المواد القانونية','Legal articles'), appealCase['legal_articles']?.toString() ?? '—'),
              _detail(tr('قرار اللجنة','Committee decision'), appealCase['committee_decision']?.toString() ?? '—'),
              _detail(tr('النتيجة','Outcome'), appealCase['outcome']?.toString() ?? '—'),
              _detail(tr('مذكرة الطعن','Appeal memo'), appealCase['appeal_memo']?.toString() ?? '—'),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إغلاق','Close')))],
      ),
    );
  }

  Widget _buildGlobalSearchResults() {
    final results = _globalSearchResults;
    return Expanded(
      child: Column(children: [
        if (_serverSearchLoading) const LinearProgressIndicator(),
        if (_serverSearchError != null)
          Padding(padding: const EdgeInsets.all(8), child: Text(
            tr('تعذر البحث المفهرس؛ نعرض النتائج المحلية المتاحة مؤقتاً.','Indexed search is unavailable; showing locally loaded results for now.'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          )),
        Expanded(child: results.isEmpty
        ? Center(child: Text(tr('لا توجد نتائج مطابقة في النصوص والمراجع المتاحة.','No matching text or references were found.')))
        : ListView.separated(
            itemCount: results.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final result = results[index];
              final isDocument = result['kind'] == 'document';
              return ListTile(
                isThreeLine: true,
                leading: CircleAvatar(child: Icon(isDocument ? Icons.menu_book_outlined : Icons.gavel_outlined)),
                title: Text(result['title']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if ((result['reference'] ?? '').toString().isNotEmpty)
                    Text(result['reference'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(result['snippet']?.toString() ?? '', maxLines: 3, overflow: TextOverflow.ellipsis),
                ]),
                trailing: Icon(isDocument ? Icons.open_in_new : Icons.chevron_left),
                onTap: () => _openGlobalSearchResult(result),
              );
            },
          )),
        if (_serverSearchReady && _serverSearchHasMore)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: TextButton.icon(
              onPressed: _serverSearchLoadingMore ? null : _loadMoreGlobalSearchResults,
              icon: _serverSearchLoadingMore
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.expand_more),
              label: Text(tr('تحميل نتائج إضافية','Load more results')),
            ),
          ),
      ]),
    );
  }

  Future<void> _addDocument() async {
    final draft = await showDialog<_KnowledgeDocumentDraft>(
      context: context,
      builder: (_) => _KnowledgeDocumentDialog(locale: widget.locale, types: _types),
    );
    if (draft == null) return;
    try {
      final documentId = _newUuid();
      String? storagePath;
      if (draft.file != null) {
        final bytes = draft.file!.bytes;
        if (bytes == null || bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
          throw Exception(tr('تعذر قراءة الملف أو أنه أكبر من 20 ميجابايت.','Could not read the file or it exceeds 20 MB.'));
        }
        storagePath = '${widget.firmId}/$documentId/original.pdf';
        await Supabase.instance.client.storage.from('tax-legal-sources').uploadBinary(
          storagePath, bytes,
          fileOptions: const FileOptions(contentType: 'application/pdf', upsert: false),
        );
      }
      final row = await _db.from('tax_knowledge_documents').insert({
        'id': documentId,
        'firm_id': widget.firmId,
        'document_type': draft.documentType,
        'title': draft.title,
        'document_number': _nil(draft.number),
        'document_year': draft.year,
        'issuing_authority': _nil(draft.authority),
        'issued_at': draft.issuedAt?.toIso8601String().substring(0, 10),
        'effective_from': draft.effectiveFrom?.toIso8601String().substring(0, 10),
        'effective_to': draft.effectiveTo?.toIso8601String().substring(0, 10),
        'legal_status': draft.status,
        'source_url': _nil(draft.sourceUrl),
        'storage_path': storagePath,
        'summary': _nil(draft.summary),
        'verification_status': draft.verificationStatus,
        'created_by_membership_id': widget.membershipId,
      }).select('id').single();
      await _db.from('tax_knowledge_document_tax_types').insert(
        draft.taxTypeIds.map((taxTypeId) => {
          'firm_id': widget.firmId,
          'document_id': row['id'],
          'tax_type_id': taxTypeId,
        }).toList(),
      );
      await _load();
      _message(tr('تمت إضافة المستند التشريعي.', 'Legal source added.'));
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  Future<void> _editDocument(Map<String, dynamic> document) async {
    final linkedTypes = _links.where((x) => x['document_id'] == document['id'])
        .map((x) => x['tax_type_id'].toString()).toList();
    final draft = await showDialog<_KnowledgeDocumentDraft>(
      context: context,
      builder: (_) => _KnowledgeDocumentDialog(
        locale: widget.locale, types: _types, document: document, selectedTaxTypeIds: linkedTypes,
      ),
    );
    if (draft == null) return;
    try {
      String? newStoragePath;
      if (draft.file != null) {
        final bytes = draft.file!.bytes;
        if (bytes == null || bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
          throw Exception(tr('تعذر قراءة الملف أو أنه أكبر من 20 ميجابايت.','Could not read the file or it exceeds 20 MB.'));
        }
        newStoragePath = '${widget.firmId}/${document['id']}/${_newUuid()}.pdf';
        await Supabase.instance.client.storage.from('tax-legal-sources').uploadBinary(
          newStoragePath, bytes,
          fileOptions: const FileOptions(contentType: 'application/pdf', upsert: false),
        );
      }
      final previousVerification = document['verification_status']?.toString() ?? 'unverified';
      final isVerifiedNow = const {'verified_copy', 'official_source'}.contains(draft.verificationStatus);
      final shouldAutoProcess = isVerifiedNow &&
          (previousVerification == 'unverified' || newStoragePath != null);
      final changes = <String, dynamic>{
        'document_type': draft.documentType,
        'title': draft.title,
        'document_number': _nil(draft.number),
        'document_year': draft.year,
        'issuing_authority': _nil(draft.authority),
        'issued_at': draft.issuedAt?.toIso8601String().substring(0, 10),
        'effective_from': draft.effectiveFrom?.toIso8601String().substring(0, 10),
        'effective_to': draft.effectiveTo?.toIso8601String().substring(0, 10),
        'legal_status': draft.status,
        'source_url': _nil(draft.sourceUrl),
        'summary': _nil(draft.summary),
        'verification_status': draft.verificationStatus,
        'updated_by_membership_id': widget.membershipId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      if (newStoragePath != null) {
        changes['storage_path'] = newStoragePath;
        changes['extracted_text'] = null;
        changes['extraction_quality'] = 'unknown';
      }
      final updatedDocument = await _db.from('tax_knowledge_documents').update(changes)
          .eq('firm_id', widget.firmId).eq('id', document['id'])
          .select('id').maybeSingle();
      if (updatedDocument == null) {
        throw Exception(tr('لم يتم حفظ اعتماد المصدر. تحقق من صلاحياتك ثم حاول مرة أخرى.',
            'The source approval was not saved. Check your permissions and try again.'));
      }
      if (shouldAutoProcess) {
        // Start processing immediately after the verification update succeeds.
        // Tax-type relinking is separate and must not block the approval pipeline.
        await _processApprovedDocument({
          ...document,
          'storage_path': newStoragePath ?? document['storage_path'],
          'extracted_text': newStoragePath != null ? null : document['extracted_text'],
          'extraction_quality': newStoragePath != null ? 'unknown' : document['extraction_quality'],
        });
      }
      await _db.from('tax_knowledge_document_tax_types').delete()
          .eq('firm_id', widget.firmId).eq('document_id', document['id']);
      await _db.from('tax_knowledge_document_tax_types').insert(
        draft.taxTypeIds.map((id) => {
          'firm_id': widget.firmId, 'document_id': document['id'], 'tax_type_id': id,
        }).toList(),
      );
      await _load();
      _message(tr('تم تحديث المصدر التشريعي.','Legal source updated.'));
    } catch (e) { _message(e.toString(), error: true); }
  }

  Future<void> _processApprovedDocument(Map<String, dynamic> document) async {
    final storagePath = document['storage_path']?.toString() ?? '';
    final isPdf = storagePath.toLowerCase().endsWith('.pdf');
    final currentText = document['extracted_text']?.toString().trim() ?? '';
    final needsRepair = document['extraction_quality'] == 'needs_repair';
    try {
      _message(tr('تم اعتماد المصدر. جارٍ استخراج النص وتحليل المستند تلقائيًا...',
          'Source approved. Extracting text and running AI analysis...'));
      if (isPdf && (currentText.isEmpty || needsRepair)) {
        if (needsRepair) {
          // Clear any stale pagination marker so a forced repair starts at page one.
          await _db.from('tax_knowledge_documents').update({'summary': null})
              .eq('firm_id', widget.firmId).eq('id', document['id']);
        }
        var done = false;
        var batches = 0;
        Map<String, dynamic> extractionResult = {};
        while (!done && batches < 260) {
          final response = await Supabase.instance.client.functions.invoke(
            'tax-document-extract',
            body: {
              'firm_id': widget.firmId,
              'document_id': document['id'],
              if (needsRepair && batches == 0) 'force_reprocess': true,
            },
          );
          if (response.status < 200 || response.status >= 300) {
            final data = response.data;
            throw Exception(data is Map ? (data['error'] ?? data).toString() : data.toString());
          }
          extractionResult = Map<String, dynamic>.from(response.data as Map);
          done = extractionResult['done'] == true;
          batches++;
        }
        if (!done) {
          throw Exception(tr('تجاوز استخراج النص الحد المسموح من الدفعات. أعد المحاولة لاحقًا.',
              'Text extraction exceeded the supported batch limit. Please retry later.'));
        }
      } else if (currentText.isEmpty) {
        throw Exception(tr('تم اعتماد المصدر، لكن لا يوجد PDF أو نص مستخرج يمكن تحليله.',
            'The source was approved, but there is no PDF or extracted text to analyze.'));
      }

      final analysis = await Supabase.instance.client.functions.invoke(
        'tax-ai-document-analyze',
        body: {'firm_id': widget.firmId, 'document_id': document['id']},
      );
      if (analysis.status < 200 || analysis.status >= 300) {
        final data = analysis.data;
        throw Exception(data is Map ? (data['error'] ?? data).toString() : data.toString());
      }
      final result = Map<String, dynamic>.from(analysis.data as Map);
      final count = (result['article_candidates_created'] as num?)?.toInt() ?? 0;
      await _load();
      _message(tr(
        'اكتمل الاستخراج والتحليل تلقائيًا. اقتراحات المواد الجديدة: $count. راجعها قبل اعتمادها.',
        'Automatic extraction and analysis completed. New article suggestions: $count. Review them before approval.',
      ));
    } catch (e) {
      _message(tr(
        'تم حفظ اعتماد المصدر، لكن تعذر إكمال الاستخراج أو التحليل تلقائيًا: $e',
        'Source approval was saved, but automatic extraction or analysis failed: $e',
      ), error: true);
    }
  }

  Future<void> _showDocument(Map<String, dynamic> document) async {
    bool analyzing = false;
    bool autoAnalysisStarted = false;
    Map<String, dynamic>? analysisResult;
    String? analysisError;
    try {
      final saved = await _db.from('tax_ai_document_analyses')
          .select('result,status')
          .eq('firm_id', widget.firmId)
          .eq('document_id', document['id'])
          .eq('status', 'completed')
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
      if (saved != null && saved['result'] is Map) {
        analysisResult = Map<String, dynamic>.from(saved['result'] as Map);
      }
    } catch (_) {
      // The automatic analysis below remains the source of truth if history cannot load.
    }
    Future<void> runAutomaticAnalysis(StateSetter refreshDialog) async {
      refreshDialog(() { analyzing = true; analysisError = null; });
      try {
        final response = await Supabase.instance.client.functions.invoke(
          'tax-ai-document-analyze',
          body: {'firm_id': widget.firmId, 'document_id': document['id']},
        );
        if (response.status < 200 || response.status >= 300) {
          final data = response.data;
          throw Exception(data is Map ? (data['error'] ?? data['provider_message'] ?? data).toString() : data.toString());
        }
        final data = Map<String, dynamic>.from(response.data as Map);
        refreshDialog(() {
          analyzing = false;
          analysisResult = Map<String, dynamic>.from(data['analysis'] as Map);
        });
      } catch (e) {
        refreshDialog(() { analyzing = false; analysisError = e.toString(); });
      }
    }
    final articles = await _db.from('tax_knowledge_articles')
        .select('id, article_number, article_title, article_text, effective_from, effective_to, version_label')
        .eq('firm_id', widget.firmId)
        .eq('document_id', document['id'])
        .order('article_number');
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refreshDialog) {
          if (widget.canManage && analysisResult == null && !autoAnalysisStarted) {
            autoAnalysisStarted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (dialogContext.mounted) runAutomaticAnalysis(refreshDialog);
            });
          }
          return AlertDialog(
          title: Text(document['title']?.toString() ?? ''),
          content: SizedBox(
            width: 680,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                _detail(tr('نوع المستند','Document type'), _documentTypes[document['document_type']] ?? document['document_type'].toString()),
                _detail(tr('رقم / سنة','Number / year'), '${document['document_number'] ?? '—'} / ${document['document_year'] ?? '—'}'),
                _detail(tr('جهة الإصدار','Issuing authority'), document['issuing_authority']?.toString() ?? '—'),
                _detail(tr('السريان','Effective period'), '${document['effective_from'] ?? '—'} → ${document['effective_to'] ?? 'مستمر'}'),
                _detail(tr('حالة التشريع','Legal status'), _status(document['legal_status'])),
                _detail(tr('توثيق المصدر','Source verification'), _verification(document['verification_status'])),
                _detail(tr('جودة النص المستخرج','Extracted text quality'), _extractionQuality(document['extraction_quality'])),
                if (document['extraction_quality'] == 'repair_failed' || document['extraction_quality'] == 'needs_repair')
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      tr('تنبيه: النص المستخرج غير موثوق للاستخدام القانوني. راجع ملف PDF الأصلي ولا تعتمد المادة قبل مطابقة النص حرفيًا.',
                         'Warning: extracted text is not reliable for legal use. Check the original PDF and do not approve an article until the text is verified.'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600),
                    ),
                  ),
                if ((document['source_url'] ?? '').toString().isNotEmpty)
                  SelectableText(document['source_url'].toString(), style: const TextStyle(color: Colors.blue)),
                if ((document['storage_path'] ?? '').toString().isNotEmpty)
                  Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(
                    onPressed: () async {
                      try {
                        final url = await Supabase.instance.client.storage.from('tax-legal-sources')
                            .createSignedUrl(document['storage_path'].toString(), 600);
                        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                      } catch (e) { _message(e.toString(), error: true); }
                    },
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: Text(tr('فتح الملف المرفق','Open attached PDF')),
                  )),
                if ((document['summary'] ?? '').toString().isNotEmpty) _detail(tr('ملخص','Summary'), document['summary'].toString()),
                if ((document['extracted_text'] ?? '').toString().trim().isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 12),
                    title: Text(tr('النص المستخرج من الملف','Extracted document text')),
                    subtitle: Text(tr(
                      '${(document['extracted_text'] as String).length} حرف — اضغط لعرض النص ونسخه',
                      '${(document['extracted_text'] as String).length} characters — expand to view and copy',
                    )),
                    children: [
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 420),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(document['extracted_text'].toString()),
                        ),
                      ),
                    ],
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      tr('لم يتم حفظ نص مستخرج لهذا المستند بعد.','No extracted text is saved for this document yet.'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (analyzing)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 8),
                    Text(tr('جارٍ إنشاء التحليل تلقائيًا...','Generating analysis automatically...')),
                  ])),
                if (analysisError != null)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(tr('تعذر إنشاء التحليل تلقائيًا: ','Automatic analysis failed: ') + analysisError!, style: const TextStyle(color: Colors.red))),
                if (analysisResult != null) ...[
                  const Divider(height: 24),
                  Text(tr('تحليل الذكاء الاصطناعي','AI analysis'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  SelectableText(const JsonEncoder.withIndent('  ').convert(analysisResult)),
                  const SizedBox(height: 8),
                  Text(tr('تنبيه: يلزم مراجعة بشرية قبل الاعتماد.','Review by a qualified person before relying on this analysis.'), style: Theme.of(context).textTheme.labelSmall),
                ],
                const Divider(height: 28),
                Row(children: [
                  Expanded(child: Text(tr('ربط حالات المثل والسوابق','Link similar cases & precedents'), style: const TextStyle(fontWeight: FontWeight.bold))),
                  OutlinedButton.icon(onPressed: () => _manageCaseLinks(document), icon: const Icon(Icons.link), label: Text(tr('إدارة الروابط','Manage links'))),
                ]),
                const Divider(height: 28),
                TaxKnowledgeArticleCandidatesPanel(
                  locale: widget.locale,
                  firmId: widget.firmId,
                  documentId: document['id'].toString(),
                  canManage: widget.canManage,
                  onReviewed: () async {
                    final refreshed = await _db.from('tax_knowledge_articles')
                        .select('id, article_number, article_title, article_text, effective_from, effective_to, version_label')
                        .eq('firm_id', widget.firmId)
                        .eq('document_id', document['id'])
                        .order('article_number');
                    refreshDialog(() {
                      articles
                        ..clear()
                        ..addAll(List<Map<String, dynamic>>.from(refreshed));
                    });
                  },
                ),
                const Divider(height: 28),
                Row(children: [
                  Expanded(child: Text(tr('مواد القانون المرتبطة','Linked legal articles'), style: const TextStyle(fontWeight: FontWeight.bold))),
                  TextButton.icon(
                    onPressed: () async {
                      final article = await showDialog<_KnowledgeArticleDraft>(
                        context: context,
                        builder: (_) => _KnowledgeArticleDialog(locale: widget.locale),
                      );
                      if (article == null) return;
                      try {
                        await _db.from('tax_knowledge_articles').insert({
                          'firm_id': widget.firmId,
                          'document_id': document['id'],
                          'article_number': article.number,
                          'article_title': _nil(article.title),
                          'article_text': _nil(article.text),
                          'effective_from': article.effectiveFrom?.toIso8601String().substring(0, 10),
                          'effective_to': article.effectiveTo?.toIso8601String().substring(0, 10),
                          'version_label': _nil(article.version),
                        });
                        final updated = await _db.from('tax_knowledge_articles')
                            .select('id, article_number, article_title, article_text, effective_from, effective_to, version_label')
                            .eq('firm_id', widget.firmId).eq('document_id', document['id']).order('article_number');
                        refreshDialog(() { articles
                          ..clear()
                          ..addAll(List<Map<String, dynamic>>.from(updated)); });
                      } catch (e) { _message(e.toString(), error: true); }
                    },
                    icon: const Icon(Icons.add), label: Text(tr('إضافة مادة','Add article')),
                  ),
                ]),
                if (articles.isEmpty) Text(tr('لم تتم إضافة مواد مستقلة لهذا المستند بعد.','No individual articles have been added yet.')),
                for (final article in articles) Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('${tr('المادة','Article')} ${article['article_number']} ${article['article_title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold))),
                        if (widget.canManage) IconButton(tooltip: tr('تعديل المادة','Edit article'), onPressed: () async {
                          await _editArticle(article);
                          final refreshed = await _db.from('tax_knowledge_articles')
                              .select('id, article_number, article_title, article_text, effective_from, effective_to, version_label')
                              .eq('firm_id', widget.firmId).eq('document_id', document['id']).order('article_number');
                          refreshDialog(() { articles..clear()..addAll(List<Map<String, dynamic>>.from(refreshed)); });
                        }, icon: const Icon(Icons.edit_outlined, size: 18)),
                      ]),
                      if ((article['version_label'] ?? '').toString().isNotEmpty) Text(article['version_label'].toString(), style: Theme.of(context).textTheme.labelSmall),
                      if ((article['article_text'] ?? '').toString().isNotEmpty) SelectableText(article['article_text'].toString()),
                      Text('${article['effective_from'] ?? '—'} → ${article['effective_to'] ?? 'مستمر'}', style: Theme.of(context).textTheme.labelSmall),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('إغلاق','Close'))),
          ],
        );
        },
      ),
    );
  }


  Future<void> _editArticle(Map<String, dynamic> article) async {
    final draft = await showDialog<_KnowledgeArticleDraft>(
      context: context,
      builder: (_) => _KnowledgeArticleDialog(locale: widget.locale, article: article),
    );
    if (draft == null) return;
    try {
      await _db.from('tax_knowledge_articles').update({
        'article_number': draft.number,
        'article_title': _nil(draft.title),
        'article_text': _nil(draft.text),
        'effective_from': draft.effectiveFrom?.toIso8601String().substring(0, 10),
        'effective_to': draft.effectiveTo?.toIso8601String().substring(0, 10),
        'version_label': _nil(draft.version),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('firm_id', widget.firmId).eq('id', article['id']);
      _message(tr('تم تعديل المادة القانونية.','Legal article updated.'));
      await _load();
    } catch (e) { _message(e.toString(), error: true); }
  }

  Future<void> _manageCaseLinks(Map<String, dynamic> document) async {
    try {
      final cases = List<Map<String, dynamic>>.from(await _db.from('tax_appeal_cases')
          .select('id, title, tax_type, case_date')
          .eq('firm_id', widget.firmId).order('case_date', ascending: false));
      final articles = List<Map<String, dynamic>>.from(await _db.from('tax_knowledge_articles')
          .select('id, article_number, article_title')
          .eq('firm_id', widget.firmId).eq('document_id', document['id']).order('article_number'));
      var linked = List<Map<String, dynamic>>.from(await _db.from('tax_appeal_case_knowledge_links')
          .select('id, appeal_case_id, knowledge_article_id, relation_type, notes')
          .eq('firm_id', widget.firmId).eq('knowledge_document_id', document['id']));
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) {
          String? caseId;
          String? articleId;
          String relation = 'legal_basis';
          final notes = TextEditingController();
          return AlertDialog(
            title: Text(tr('ربط السوابق بالمصدر التشريعي', 'Link precedents to this legal source')),
            content: SizedBox(width: 620, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('الروابط الحالية', 'Current links'), style: const TextStyle(fontWeight: FontWeight.bold)),
                if (linked.isEmpty) Text(tr('لا توجد سوابق مرتبطة بهذا المصدر.', 'No precedents linked to this source yet.')),
                for (final link in linked)
                  ListTile(dense: true, contentPadding: EdgeInsets.zero,
                    title: Text(cases.firstWhere((x) => x['id'] == link['appeal_case_id'], orElse: () => {'title': tr('حالة غير متاحة', 'Unavailable case')})['title'].toString()),
                    subtitle: Text(_relationLabel(link['relation_type']) + ((link['notes'] ?? '').toString().isEmpty ? '' : ' • ' + link['notes'].toString())),
                    trailing: widget.canManage ? IconButton(icon: const Icon(Icons.link_off), tooltip: tr('حذف الربط','Remove link'), onPressed: () async {
                      try {
                        await _db.from('tax_appeal_case_knowledge_links').delete().eq('id', link['id']).eq('firm_id', widget.firmId);
                        final rows = await _db.from('tax_appeal_case_knowledge_links').select('id, appeal_case_id, knowledge_article_id, relation_type, notes').eq('firm_id', widget.firmId).eq('knowledge_document_id', document['id']);
                        refresh(() => linked = List<Map<String, dynamic>>.from(rows));
                      } catch (e) { _message(e.toString(), error: true); }
                    }) : null),
                const Divider(),
                Text(tr('إضافة ربط جديد', 'Add a new link'), style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  decoration: InputDecoration(labelText: tr('حالة المثل / السابقة', 'Appeal precedent')),
                  items: cases.map((item) => DropdownMenuItem<String>(value: item['id'] as String, child: Text(item['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (value) => caseId = value),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  decoration: InputDecoration(labelText: tr('المادة المرتبطة (اختياري)', 'Related article (optional)')),
                  items: [DropdownMenuItem<String>(value: '__none__', child: Text(tr('المصدر بالكامل','Entire source'))), ...articles.map((a) => DropdownMenuItem<String>(value: a['id'] as String, child: Text(tr('المادة ','Article ') + a['article_number'].toString())))],
                  onChanged: (value) => articleId = value == '__none__' ? null : value),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: relation,
                  decoration: InputDecoration(labelText: tr('طبيعة الارتباط', 'Relationship')),
                  items: [
                    DropdownMenuItem(value: 'legal_basis', child: Text(tr('أساس قانوني','Legal basis'))),
                    DropdownMenuItem(value: 'interpretation', child: Text(tr('تفسير','Interpretation'))),
                    DropdownMenuItem(value: 'procedure', child: Text(tr('إجراء','Procedure'))),
                    DropdownMenuItem(value: 'similar_reference', child: Text(tr('حالة مماثلة','Similar reference'))),
                    DropdownMenuItem(value: 'contrary_reference', child: Text(tr('سابقة مخالفة','Contrary reference'))),
                  ],
                  onChanged: (value) => relation = value ?? 'legal_basis'),
                const SizedBox(height: 8),
                TextField(controller: notes, maxLines: 2, decoration: InputDecoration(labelText: tr('ملاحظات على الارتباط (اختياري)', 'Link notes (optional)'))),
              ]))),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('إغلاق','Close'))),
              FilledButton(onPressed: cases.isEmpty ? null : () async {
                if (caseId == null) { _message(tr('اختر حالة أولاً.','Select a precedent first.'), error: true); return; }
                try {
                  await _db.from('tax_appeal_case_knowledge_links').insert({
                    'firm_id': widget.firmId, 'appeal_case_id': caseId,
                    'knowledge_document_id': document['id'], 'knowledge_article_id': articleId,
                    'relation_type': relation, 'notes': _nil(notes.text),
                    'created_by_membership_id': widget.membershipId,
                  });
                  final rows = await _db.from('tax_appeal_case_knowledge_links').select('id, appeal_case_id, knowledge_article_id, relation_type, notes').eq('firm_id', widget.firmId).eq('knowledge_document_id', document['id']);
                  refresh(() => linked = List<Map<String, dynamic>>.from(rows));
                  notes.clear();
                  _message(tr('تم ربط السابقة بالمصدر.','Precedent linked to source.'));
                } catch (e) { _message(e.toString(), error: true); }
              }, child: Text(tr('حفظ الربط','Save link'))),
            ],
          );
        },
      ));
    } catch (e) { _message(e.toString(), error: true); }
  }

  Future<void> _manageImportSources() async {
    Future<List<Map<String, dynamic>>> loadSources() async => List<Map<String, dynamic>>.from(
      await _db.from('tax_import_sources')
          .select('id,source_name,base_url,source_category,trust_level,allowed_hosts,is_active,last_scanned_at,last_scan_status')
          .eq('firm_id', widget.firmId)
          .order('source_name'),
    );
    var sources = await loadSources();
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (dialogContext) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: Text(tr('مصادر الاستيراد والمراقبة','Import sources & monitoring')),
        content: SizedBox(width: 720, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, children: [
            Align(alignment: AlignmentDirectional.centerEnd, child: FilledButton.icon(
              onPressed: () async {
                final created = await _addImportSource();
                if (created) refresh(() {});
                sources = await loadSources();
                refresh(() {});
              },
              icon: const Icon(Icons.add_link),
              label: Text(tr('إضافة مصدر جديد','Add source')),
            )),
            const SizedBox(height: 10),
            if (sources.isEmpty) Text(tr('لا توجد مصادر مسجلة.','No registered sources.')),
            for (final source in sources) Card(
              child: ListTile(
                isThreeLine: true,
                title: Text(source['source_name']?.toString() ?? ''),
                subtitle: Text([
                  source['base_url']?.toString() ?? '',
                  '${source['source_category']} • ${source['trust_level']}',
                  '${tr('آخر فحص','Last scan')}: ${source['last_scanned_at'] ?? tr('لم يتم','Never')} • ${source['last_scan_status'] ?? '—'}',
                ].join('\n')),
                trailing: Wrap(children: [
                  IconButton(
                    tooltip: tr('فحص المصدر الآن','Scan source now'),
                    onPressed: source['is_active'] != true ? null : () async {
                      try {
                        final response = await Supabase.instance.client.functions.invoke(
                          'tax-source-discovery',
                          body: {'firm_id': widget.firmId, 'source_id': source['id']},
                        );
                        if (response.status < 200 || response.status >= 300) {
                          throw Exception(response.data?.toString() ?? 'Source scan failed');
                        }
                        final result = response.data;
                        _message(tr(
                          'اكتمل الفحص: ${result['discovered'] ?? 0} مرشح جديد و${result['duplicates'] ?? 0} مكرر.',
                          'Scan complete: ${result['discovered'] ?? 0} discovered, ${result['duplicates'] ?? 0} duplicates.',
                        ));
                        sources = await loadSources();
                        refresh(() {});
                      } catch (e) { _message(e.toString(), error: true); }
                    },
                    icon: const Icon(Icons.radar),
                  ),
                  IconButton(
                    tooltip: source['is_active'] == true ? tr('إيقاف المصدر','Disable source') : tr('تفعيل المصدر','Enable source'),
                    onPressed: () async {
                      try {
                        await _db.from('tax_import_sources').update({
                          'is_active': source['is_active'] != true,
                          'updated_at': DateTime.now().toUtc().toIso8601String(),
                        }).eq('firm_id', widget.firmId).eq('id', source['id']);
                        sources = await loadSources();
                        refresh(() {});
                      } catch (e) { _message(e.toString(), error: true); }
                    },
                    icon: Icon(source['is_active'] == true ? Icons.pause_circle_outline : Icons.play_circle_outline),
                  ),
                ]),
              ),
            ),
          ],
        ))),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('إغلاق','Close')))],
      ),
    ));
  }

  Future<bool> _addImportSource() async {
    final name = TextEditingController();
    final baseUrl = TextEditingController();
    final hosts = TextEditingController();
    final interval = TextEditingController(text: '360');
    String category = 'official';
    String trust = 'unverified';
    try {
      final draft = await showDialog<Map<String, dynamic>>(context: context, builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(tr('إضافة مصدر قانوني جديد','Add legal source')),
          content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: InputDecoration(labelText: tr('اسم المصدر *','Source name *'))),
            const SizedBox(height: 8),
            TextField(controller: baseUrl, decoration: InputDecoration(labelText: tr('رابط الموقع الأساسي HTTPS *','Base HTTPS URL *'), hintText: 'https://example.org/legal')),
            const SizedBox(height: 8),
            TextField(controller: hosts, decoration: InputDecoration(
              labelText: tr('النطاقات المسموح بها','Allowed hostnames'),
              hintText: 'example.org, www.example.org',
              helperText: tr('اكتب أسماء النطاقات فقط وافصل بينها بفاصلة. لا تضع روابط كاملة.','Enter hostnames only, comma-separated; do not enter full URLs.'),
            )),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: category,
              decoration: InputDecoration(labelText: tr('تصنيف المصدر','Source category')),
              items: [
                DropdownMenuItem(value: 'official', child: Text(tr('جهة رسمية','Official authority'))),
                DropdownMenuItem(value: 'judicial', child: Text(tr('قضائي','Judicial'))),
                DropdownMenuItem(value: 'professional', child: Text(tr('مهني','Professional'))),
                DropdownMenuItem(value: 'academic', child: Text(tr('أكاديمي / بحثي','Academic / research'))),
                DropdownMenuItem(value: 'internal', child: Text(tr('داخلي','Internal'))),
              ],
              onChanged: (v) => refresh(() => category = v ?? 'official'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: trust,
              decoration: InputDecoration(labelText: tr('مستوى الثقة الأولي','Initial trust level')),
              items: [
                DropdownMenuItem(value: 'primary', child: Text(tr('مصدر أولي','Primary source'))),
                DropdownMenuItem(value: 'official_secondary', child: Text(tr('مصدر رسمي ثانوي','Official secondary'))),
                DropdownMenuItem(value: 'professional', child: Text(tr('مرجع مهني','Professional reference'))),
                DropdownMenuItem(value: 'academic', child: Text(tr('بحث أكاديمي','Academic research'))),
                DropdownMenuItem(value: 'unverified', child: Text(tr('غير متحقق منه','Unverified'))),
              ],
              onChanged: (v) => refresh(() => trust = v ?? 'unverified'),
            ),
            const SizedBox(height: 8),
            TextField(controller: interval, keyboardType: TextInputType.number, decoration: InputDecoration(
              labelText: tr('الفاصل بين عمليات الفحص بالدقائق','Scan interval in minutes'),
            )),
            const SizedBox(height: 8),
            Text(tr(
              'سيتم فحص الموقع وفق النطاقات التي تحددها فقط. كل مستند جديد سيظل بانتظار المراجعة البشرية.',
              'Only the configured hostnames will be scanned. Every new document remains subject to human review.',
            )),
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('إلغاء','Cancel'))),
            FilledButton(onPressed: () {
              final n = name.text.trim();
              final rawUrl = baseUrl.text.trim();
              final parsed = Uri.tryParse(rawUrl);
              if (n.isEmpty || parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty) {
                _message(tr('أدخل اسمًا ورابط HTTPS صحيحًا.','Enter a name and valid HTTPS URL.'), error: true);
                return;
              }
              final allowed = hosts.text.split(',').map((x) => x.trim().toLowerCase()).where((x) => x.isNotEmpty).toSet();
              allowed.add(parsed.host.toLowerCase());
              final minutes = int.tryParse(interval.text.trim()) ?? 360;
              if (minutes < 15 || minutes > 43200) {
                _message(tr('الفاصل يجب أن يكون بين 15 و43200 دقيقة.','Interval must be between 15 and 43200 minutes.'), error: true);
                return;
              }
              Navigator.pop(dialogContext, {
                'source_name': n, 'base_url': rawUrl, 'allowed_hosts': allowed.toList(),
                'source_category': category, 'trust_level': trust,
                'source_kind': category, 'scan_interval_minutes': minutes,
                'discovery_enabled': true, 'monitoring_enabled': true,
                'is_active': true, 'next_scan_at': DateTime.now().toUtc().toIso8601String(),
              });
            }, child: Text(tr('حفظ المصدر','Save source'))),
          ],
        ),
      ));
      if (draft == null) return false;
      await _db.from('tax_import_sources').insert({'firm_id': widget.firmId, ...draft});
      _message(tr('تم تسجيل المصدر. المستندات المكتشفة ستحتاج مراجعة قبل اعتمادها.','Source registered. Discovered documents will require review before approval.'));
      return true;
    } catch (e) {
      _message(e.toString(), error: true);
      return false;
    } finally {
      name.dispose(); baseUrl.dispose(); hosts.dispose(); interval.dispose();
    }
  }

  String _relationLabel(Object? value) => switch (value) {
    'legal_basis' => tr('أساس قانوني','Legal basis'),
    'interpretation' => tr('تفسير','Interpretation'),
    'procedure' => tr('إجراء','Procedure'),
    'similar_reference' => tr('حالة مماثلة','Similar reference'),
    'contrary_reference' => tr('سابقة مخالفة','Contrary reference'),
    _ => value?.toString() ?? '',
  };

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
      SelectableText(value),
    ]),
  );

  String _status(Object? value) => switch (value) {
    'in_force' => tr('ساري','In force'),
    'amended' => tr('معدل','Amended'),
    'repealed' => tr('ملغي','Repealed'),
    'superseded' => tr('مستبدل','Superseded'),
    _ => tr('غير محدد','Unknown'),
  };

  String _verification(Object? value) => switch (value) {
    'official_source' => tr('مصدر رسمي','Official source'),
    'verified_copy' => tr('نسخة تمت مراجعتها','Verified copy'),
    _ => tr('غير موثق بعد','Unverified'),
  };

  String _extractionQuality(Object? value) => switch (value) {
    'good' => tr('جودة النص: جيدة','Text quality: good'),
    'repaired' => tr('جودة النص: حُسّنت آليًا — راجعها','Text quality: auto-improved — review'),
    'needs_repair' => tr('جودة النص: يحتاج إعادة استخراج','Text quality: needs re-extraction'),
    'repair_failed' => tr('جودة النص: غير موثوق','Text quality: unreliable'),
    'pending' => tr('جودة النص: قيد الاستخراج','Text quality: extracting'),
    _ => tr('جودة النص: غير محددة','Text quality: unknown'),
  };

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(value),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(tr('تعذر تحميل مركز الأبحاث.','Could not load the research center.')),
      TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: Text(tr('إعادة المحاولة','Retry'))),
    ]));
    if (_activeTool == 'precedents') {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          Row(children: [
            Expanded(child: Text(tr('حالات المثل والسوابق — مركز الأبحاث','Similar cases & precedents — Research center'), style: Theme.of(context).textTheme.titleMedium)),
            TextButton.icon(onPressed: () => setState(() => _activeTool = 'laws'), icon: const Icon(Icons.arrow_back), label: Text(tr('العودة للمكتبة','Back to library'))),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: tr('ابحث في كل النصوص والمراجع والطعون السابقة...','Search all texts, references and appeal precedents...'),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(onPressed: () { _search.clear(); _onSearchChanged(''); }, icon: const Icon(Icons.clear)),
            ),
          ),
          const SizedBox(height: 8),
          if (_search.text.trim().isNotEmpty) ...[
            Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(
              onPressed: () => setState(() => _activeTool = 'search'),
              icon: const Icon(Icons.search),
              label: Text(tr('عرض كل نتائج البحث','Show all search results')),
            )),
            _buildGlobalSearchResults(),
          ] else
            Expanded(child: TaxAppealCasesPanel(locale: widget.locale, firmId: widget.firmId, membershipId: widget.membershipId, canManage: widget.canManage)),
        ]),
      );
    }
    final docs = _visibleDocuments;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('مركز الأبحاث والتشريعات الضريبية','Tax Research & Legislation Center'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(tr('القوانين واللوائح والتعليمات والمواد القانونية المرتبطة بكل نوع ضريبة.','Laws, regulations, instructions and linked legal articles by tax type.')),
          ])),
          if (widget.canManage) OutlinedButton.icon(
            onPressed: _manageImportSources,
            icon: const Icon(Icons.radar),
            label: Text(tr('مصادر الاستيراد','Import sources')),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(onPressed: _addDocument, icon: const Icon(Icons.add), label: Text(tr('إضافة مصدر','Add source'))),
        ]),
        const SizedBox(height: 16),
        Text(tr('مجالات البحث الرئيسية','Main research domains'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          SizedBox(width: 250, child: Card(
            color: _selectedDomainId == null ? Theme.of(context).colorScheme.secondaryContainer : null,
            child: InkWell(onTap: () => setState(() => _selectedDomainId = null), child: Padding(
              padding: const EdgeInsets.all(14), child: Row(children: [
                const Icon(Icons.grid_view), const SizedBox(width: 8),
                Expanded(child: Text(tr('كل المجالات','All domains'), style: const TextStyle(fontWeight: FontWeight.w700))),
                if (_selectedDomainId == null) const Icon(Icons.check_circle, size: 18),
              ]))))),
          for (final domain in _domains.where((d) => d['parent_id'] == null))
            SizedBox(width: 250, child: Card(
              color: _selectedDomainId == domain['id'] ? Theme.of(context).colorScheme.secondaryContainer : null,
              child: InkWell(onTap: () => setState(() => _selectedDomainId = domain['id'] as String), child: Padding(
                padding: const EdgeInsets.all(14), child: Row(children: [
                  const Icon(Icons.folder_outlined), const SizedBox(width: 8),
                  Expanded(child: Text(ar ? domain['name_ar'] as String : domain['name_en'] as String, style: const TextStyle(fontWeight: FontWeight.w700))),
                  if (_selectedDomainId == domain['id']) const Icon(Icons.check_circle, size: 18),
                ]))))),
        ]),
        if (_selectedDomainId != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final child in _domains.where((d) => d['parent_id'] == _selectedDomainId))
              ChoiceChip(label: Text(ar ? child['name_ar'] as String : child['name_en'] as String),
                selected: _selectedDomainId == child['id'],
                onSelected: (_) => setState(() => _selectedDomainId = child['id'] as String)),
          ])),
        const SizedBox(height: 16),
        Text(tr('اختر نوع الضريبة','Select a tax type'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          SizedBox(width: 205, child: Card(
            color: _selectedTypeId == null ? Theme.of(context).colorScheme.secondaryContainer : null,
            child: InkWell(onTap: () => setState(() => _selectedTypeId = null), child: Padding(
              padding: const EdgeInsets.all(14), child: Row(children: [
                const Icon(Icons.account_balance_outlined, size: 20), const SizedBox(width: 8),
                Expanded(child: Text(tr('كل أنواع الضرائب','All tax types'), style: const TextStyle(fontWeight: FontWeight.w700))),
                if (_selectedTypeId == null) const Icon(Icons.check_circle, size: 18),
              ]))))),
          for (final type in _types)
            SizedBox(width: 205, child: Card(
              color: _selectedTypeId == type['id'] ? Theme.of(context).colorScheme.secondaryContainer : null,
              child: InkWell(onTap: () => setState(() => _selectedTypeId = type['id'] as String), child: Padding(
                padding: const EdgeInsets.all(14), child: Row(children: [
                  const Icon(Icons.account_balance_outlined, size: 20), const SizedBox(width: 8),
                  Expanded(child: Text(ar ? type['name_ar'] as String : type['name_en'] as String, style: const TextStyle(fontWeight: FontWeight.w700))),
                  if (_selectedTypeId == type['id']) const Icon(Icons.check_circle, size: 18),
                ]))))),
        ]),
        const SizedBox(height: 14),
        Text(tr('الأقسام الستة داخل كل نوع ضريبة','Six tools within each tax type'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final tool in [
            ('all', 'كل المصادر'),
            ('laws', 'مكتبة القوانين واللوائح'),
            ('instructions', 'التعليمات التنفيذية والمنشورات'),
            ('articles', 'مواد القانون وتعديلاتها'),
            ('search', 'البحث الذكي'),
            ('precedents', 'حالات المثل والسوابق'),
            ('memo', 'مساعد إعداد المذكرات'),
            ('learning', 'تعلم المساعد والتصحيحات'),
          ])
            SizedBox(width: 220, child: Card(color: _activeTool == tool.$1 ? Theme.of(context).colorScheme.secondaryContainer : null, child: InkWell(onTap: () => setState(() => _activeTool = tool.$1), child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [Expanded(child: Text(tool.$2, style: const TextStyle(fontWeight: FontWeight.w600))), if (_activeTool == tool.$1) const Icon(Icons.check_circle, size: 18)]))))),
        ]),
        const SizedBox(height: 10),
        TextField(
          controller: _search,
          onChanged: _onSearchChanged,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: tr('ابحث في المستندات والمراجع...','Search documents and references...'),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(onPressed: () { _search.clear(); _onSearchChanged(''); }, icon: const Icon(Icons.clear)),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            tr('بحث داخل النصوص — يعرض الفقرة المطابقة','Search within text — shows the matching passage'),
            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _textSearch,
          onChanged: _onTextSearchChanged,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.manage_search),
            hintText: tr('اكتب كلمة للبحث داخل نصوص القوانين والتعليمات والطعون...','Search inside laws, instructions and appeal text...'),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              onPressed: () {
                _textSearch.clear();
                _onTextSearchChanged('');
              },
              icon: const Icon(Icons.clear),
            ),
          ),
        ),
        if (_search.text.trim().isNotEmpty) Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(
          onPressed: () => setState(() => _activeTool = 'search'),
          icon: const Icon(Icons.search),
          label: Text(tr('عرض كل نتائج البحث في النصوص والطعون','Show all text and appeal search results')),
        )),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: Text(tr('الكل','All')), selected: _category == 'all', onSelected: (_) => setState(() => _category = 'all')),
          for (final entry in _documentTypes.entries)
            if (entry.key != 'other')
              ChoiceChip(label: Text(entry.value), selected: _category == entry.key, onSelected: (_) => setState(() => _category = entry.key)),
        ]),
        const SizedBox(height: 8),
            if (_activeTool == 'memo') Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('مساعد إعداد مذكرة ضريبية — مسودة منظمة','Tax memorandum assistant — structured draft'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(controller: _memoTaxType, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: tr('نوع الضريبة (اختياري)','Tax type (optional)'), border: const OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: _memoIssue, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: tr('موضوع النزاع','Dispute subject'), border: const OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: _memoFacts, maxLines: 3, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: tr('وقائع الحالة والمستندات','Case facts and documents'), border: const OutlineInputBorder())),
          const SizedBox(height: 10),
          _MemoSimilarCases(cases: _appealCases, taxType: _memoTaxType.text, issue: _memoIssue.text, facts: _memoFacts.text, locale: widget.locale),
          const SizedBox(height: 8),
          const SizedBox(height: 8),
          TextField(controller: _memoRelief, decoration: InputDecoration(labelText: tr('الطلبات الختامية','Requested relief'), border: const OutlineInputBorder())),
          const SizedBox(height: 8),
          Align(alignment: AlignmentDirectional.centerEnd, child: FilledButton.icon(onPressed: () => setState(() => _memoPreview = [
            tr('مذكرة بدفاع','Tax Defense Memorandum'),
            '\\n${tr('أولاً: موضوع النزاع','I. Dispute subject')}: ${_memoIssue.text.trim()}',
            '\\n${tr('ثانياً: الوقائع','II. Facts')}: ${_memoFacts.text.trim()}',
            '\\n${tr('ثالثاً: الأساس القانوني','III. Legal basis')}: ${tr('يُستكمل بعد مراجعة النصوص القانونية السارية والمصادر الموثقة أدناه.','To be completed after reviewing current legal texts and verified sources below.')}',
            '\\n${tr('رابعاً: الطلبات','IV. Requested relief')}: ${_memoRelief.text.trim()}',
            '\\n${tr('المصادر المطلوب مراجعتها','Sources to verify')}: ${docs.map((d) => d['title']).join('؛ ')}',
            '\\n${tr('تنبيه: هذه مسودة تنظيمية وليست رأياً قانونياً نهائياً. يجب التحقق من النصوص وتواريخ السريان قبل الإيداع.','Note: This is an organizational draft, not a final legal opinion. Verify legal texts and effective dates before filing.')}',
          ].join('')), icon: const Icon(Icons.auto_awesome), label: Text(tr('إنشاء مسودة أولية','Generate draft')))),
          if (_memoPreview.isNotEmpty) SelectableText(_memoPreview),
        ]))),
        if (_activeTool == 'articles') Padding(padding: const EdgeInsets.all(12), child: Text(tr('يعرض هذا القسم المصادر التي تحتوي على مواد قانونية مسجلة. افتح المصدر لإضافة مادة أو مراجعة تاريخ سريانها وإصدارها.','This section filters sources with recorded legal articles. Open a source to add an article or review its effective dates and version.'))),
        if (_activeTool == 'search') ...[
          Padding(padding: const EdgeInsets.all(8), child: Text(tr('البحث الحالي يعرض المراجع والمستندات المطابقة. استخدم البحث الثاني لعرض الفقرات المطابقة مباشرةً من النصوص.','The existing search lists matching sources. Use the second search to display matching passages directly.'))),
          if (_search.text.trim().isNotEmpty) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(tr('نتائج البحث الأول — المراجع والمستندات','First search results — sources and documents'), style: Theme.of(context).textTheme.titleSmall),
            ),
            _buildExistingSearchResultsCompact(),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
          if (_textSearch.text.trim().isNotEmpty)
            _buildTextSearchResults()
          else
            Expanded(child: Center(child: Text(tr('اكتب كلمة أو عبارة في شريط البحث النصي لعرض الفقرات المطابقة مع مرجع كل فقرة.','Enter a word or phrase in the text search to see matching passages with their references.')))),
        ] else if (_activeTool == 'learning') ...[
          Expanded(child: TaxAgentLearningPanel(
            locale: widget.locale,
            firmId: widget.firmId,
            membershipId: widget.membershipId,
            canManage: widget.canManage,
          )),
        ] else ...[
        Expanded(child: docs.isEmpty
          ? Center(child: Text(tr('لا توجد مصادر مسجلة لهذا النوع من الضرائب. أضف أول قانون أو تعليمات.','No sources recorded for this tax type yet. Add the first law or instruction.')))
          : ListView.separated(
            itemCount: docs.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final doc = docs[index];
              return ListTile(
                leading: const CircleAvatar(child: Icon(Icons.menu_book_outlined)),
                title: Text(doc['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text([
                  _documentTypes[doc['document_type']] ?? doc['document_type'],
                  if (doc['document_number'] != null) '${tr('رقم','No.')} ${doc['document_number']}',
                  if (doc['document_year'] != null) doc['document_year'].toString(),
                  _status(doc['legal_status']),
                  _verification(doc['verification_status']),
                  _extractionQuality(doc['extraction_quality']),
                ].join(' • '), maxLines: 3, overflow: TextOverflow.ellipsis),
                trailing: widget.canManage ? Wrap(children: [
                  IconButton(tooltip: tr('تعديل المصدر','Edit source'), onPressed: () => _editDocument(doc), icon: const Icon(Icons.edit_outlined)),
                  const Icon(Icons.chevron_left),
                ]) : const Icon(Icons.chevron_left),
                onTap: () => _showDocument(doc),
              );
            },
          )),
        ],
      ]),
    );
  }
}

String _newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String? _nil(String value) => value.trim().isEmpty ? null : value.trim();

class _KnowledgeDocumentDraft {
  const _KnowledgeDocumentDraft({
    required this.title, required this.documentType, required this.taxTypeIds,
    required this.number, required this.year, required this.authority,
    required this.issuedAt, required this.effectiveFrom, required this.effectiveTo,
    required this.status, required this.sourceUrl, required this.summary,
    required this.verificationStatus, required this.file,
  });
  final String title, documentType, number, authority, status, sourceUrl, summary, verificationStatus;
  final List<String> taxTypeIds;
  final PlatformFile? file;
  final int? year;
  final DateTime? issuedAt, effectiveFrom, effectiveTo;
}

class _KnowledgeDocumentDialog extends StatefulWidget {
  const _KnowledgeDocumentDialog({required this.locale, required this.types, this.document, this.selectedTaxTypeIds = const []});
  final String locale;
  final List<Map<String, dynamic>> types;
  final Map<String, dynamic>? document;
  final List<String> selectedTaxTypeIds;
  @override
  State<_KnowledgeDocumentDialog> createState() => _KnowledgeDocumentDialogState();
}

class _KnowledgeDocumentDialogState extends State<_KnowledgeDocumentDialog> {
  final _c = {for (final key in ['title','number','year','authority','source','summary']) key: TextEditingController()};
  String _type = 'law';
  String _status = 'unknown';
  String _verification = 'unverified';
  final Set<String> _taxTypeIds = {};
  DateTime? _issued, _from, _to;
  PlatformFile? _file;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    final d = widget.document;
    if (d == null) {
      if (widget.types.isNotEmpty) _taxTypeIds.add(widget.types.first['id'] as String);
    } else {
      _c['title']!.text = d['title']?.toString() ?? '';
      _c['number']!.text = d['document_number']?.toString() ?? '';
      _c['year']!.text = d['document_year']?.toString() ?? '';
      _c['authority']!.text = d['issuing_authority']?.toString() ?? '';
      _c['source']!.text = d['source_url']?.toString() ?? '';
      _c['summary']!.text = d['summary']?.toString() ?? '';
      _type = d['document_type']?.toString() ?? 'law';
      _status = d['legal_status']?.toString() ?? 'unknown';
      _verification = d['verification_status']?.toString() ?? 'unverified';
      _issued = DateTime.tryParse(d['issued_at']?.toString() ?? '');
      _from = DateTime.tryParse(d['effective_from']?.toString() ?? '');
      _to = DateTime.tryParse(d['effective_to']?.toString() ?? '');
      _taxTypeIds.addAll(widget.selectedTaxTypeIds);
    }
  }
  @override
  void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }

  Future<DateTime?> _date(DateTime? initial) => showDatePicker(context: context, initialDate: initial ?? DateTime.now(), firstDate: DateTime(1900), lastDate: DateTime(2200));

  Widget _field(String key, String label, {int lines = 1, TextInputType? keyboard}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(controller: _c[key], maxLines: lines, keyboardType: keyboard, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.document == null ? tr('إضافة مصدر تشريعي','Add legal source') : tr('تعديل المصدر التشريعي','Edit legal source')),
    content: SizedBox(width: 580, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      _field('title', tr('عنوان المستند *','Document title *')),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(tr('أنواع الضريبة المرتبطة بالمستند *','Tax types linked to this document *'),
          style: Theme.of(context).textTheme.labelLarge),
      ),
      const SizedBox(height: 4),
      if (widget.types.isEmpty)
        Text(tr('لا توجد أنواع ضريبة مفعّلة.','No active tax types available.')),
      for (final taxType in widget.types)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: _taxTypeIds.contains(taxType['id']),
          title: Text(ar ? taxType['name_ar'] as String : taxType['name_en'] as String),
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: (checked) => setState(() {
            final id = taxType['id'] as String;
            if (checked == true) {
              _taxTypeIds.add(id);
            } else {
              _taxTypeIds.remove(id);
            }
          }),
        ),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: _type, decoration: InputDecoration(labelText: tr('نوع المستند','Document type'), border: const OutlineInputBorder()),
        items: _TaxKnowledgeCenterPanelState._documentTypes.entries.map((x) => DropdownMenuItem(value: x.key, child: Text(x.value))).toList(), onChanged: (v) => setState(() => _type = v ?? 'law')),
      const SizedBox(height: 10),
      _field('number', tr('رقم القانون / القرار','Law / decree number')),
      _field('year', tr('السنة','Year'), keyboard: TextInputType.number),
      _field('authority', tr('جهة الإصدار','Issuing authority')),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton(onPressed: () async { final d = await _date(_issued); if (d != null) setState(() => _issued = d); }, child: Text(_issued == null ? tr('تاريخ الإصدار','Issue date') : _issued!.toIso8601String().substring(0,10))),
        OutlinedButton(onPressed: () async { final d = await _date(_from); if (d != null) setState(() => _from = d); }, child: Text(_from == null ? tr('بداية السريان','Effective from') : _from!.toIso8601String().substring(0,10))),
        OutlinedButton(onPressed: () async { final d = await _date(_to); if (d != null) setState(() => _to = d); }, child: Text(_to == null ? tr('نهاية السريان','Effective to') : _to!.toIso8601String().substring(0,10))),
      ]),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: _status, decoration: InputDecoration(labelText: tr('الحالة التشريعية','Legal status'), border: const OutlineInputBorder()),
        items: const [DropdownMenuItem(value:'unknown',child:Text('غير محدد')),DropdownMenuItem(value:'in_force',child:Text('ساري')),DropdownMenuItem(value:'amended',child:Text('معدل')),DropdownMenuItem(value:'repealed',child:Text('ملغي')),DropdownMenuItem(value:'superseded',child:Text('مستبدل'))], onChanged: (v) => setState(() => _status = v ?? 'unknown')),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(initialValue: _verification, decoration: InputDecoration(labelText: tr('توثيق المصدر','Source verification'), border: const OutlineInputBorder()),
        items: const [DropdownMenuItem(value:'unverified',child:Text('غير موثق')),DropdownMenuItem(value:'verified_copy',child:Text('نسخة تمت مراجعتها')),DropdownMenuItem(value:'official_source',child:Text('مصدر رسمي'))], onChanged: (v) => setState(() => _verification = v ?? 'unverified')),
      const SizedBox(height: 10),
      _field('source', tr('رابط المصدر الرسمي','Official source URL')),
      const SizedBox(height: 8),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(
        onPressed: () async {
          final result = await FilePicker.pickFiles(
            type: FileType.custom, allowedExtensions: ['pdf'], withData: true,
          );
          if (result != null && result.files.isNotEmpty) {
            final picked = result.files.single;
            if (picked.size <= 20 * 1024 * 1024) setState(() => _file = picked);
          }
        },
        icon: const Icon(Icons.attach_file),
        label: Text(_file == null
          ? (widget.document?['storage_path'] != null ? tr('الاحتفاظ بالملف الحالي أو إرفاق بديل','Keep current file or attach replacement') : tr('إرفاق ملف PDF (حتى 20 ميجابايت)','Attach PDF (up to 20 MB)'))
          : _file!.name),
      )),
      _field('summary', tr('ملخص / ملاحظات','Summary / notes'), lines: 3),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
      FilledButton(onPressed: () {
        final title = _c['title']!.text.trim();
        if (title.isEmpty || _taxTypeIds.isEmpty) return;
        Navigator.pop(context, _KnowledgeDocumentDraft(
          title: title, documentType: _type, taxTypeIds: _taxTypeIds.toList(),
          number: _c['number']!.text, year: int.tryParse(_c['year']!.text.trim()),
          authority: _c['authority']!.text, issuedAt: _issued, effectiveFrom: _from, effectiveTo: _to,
          status: _status, sourceUrl: _c['source']!.text, summary: _c['summary']!.text,
          verificationStatus: _verification, file: _file,
        ));
      }, child: Text(tr('حفظ','Save'))),
    ],
  );
}

class _KnowledgeArticleDraft {
  const _KnowledgeArticleDraft({required this.number, required this.title, required this.text, required this.version, required this.effectiveFrom, required this.effectiveTo});
  final String number, title, text, version;
  final DateTime? effectiveFrom, effectiveTo;
}

class _KnowledgeArticleDialog extends StatefulWidget {
  const _KnowledgeArticleDialog({required this.locale, this.article});
  final String locale;
  final Map<String, dynamic>? article;
  @override
  State<_KnowledgeArticleDialog> createState() => _KnowledgeArticleDialogState();
}

class _KnowledgeArticleDialogState extends State<_KnowledgeArticleDialog> {
  final _c = {for (final key in ['number','title','text','version']) key: TextEditingController()};
  DateTime? _from, _to;
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  @override
  void initState() {
    super.initState();
    final a = widget.article;
    if (a != null) {
      _c['number']!.text = a['article_number']?.toString() ?? '';
      _c['title']!.text = a['article_title']?.toString() ?? '';
      _c['text']!.text = a['article_text']?.toString() ?? '';
      _c['version']!.text = a['version_label']?.toString() ?? '';
      _from = DateTime.tryParse(a['effective_from']?.toString() ?? '');
      _to = DateTime.tryParse(a['effective_to']?.toString() ?? '');
    }
  }
  @override
  void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }
  Future<DateTime?> _date(DateTime? initial) => showDatePicker(context: context, initialDate: initial ?? DateTime.now(), firstDate: DateTime(1900), lastDate: DateTime(2200));
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.article == null ? tr('إضافة مادة قانونية','Add legal article') : tr('تعديل المادة القانونية','Edit legal article')),
    content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _c['number'], decoration: InputDecoration(labelText: tr('رقم المادة *','Article number *'), border: const OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _c['title'], decoration: InputDecoration(labelText: tr('عنوان المادة','Article title'), border: const OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _c['text'], maxLines: 7, decoration: InputDecoration(labelText: tr('نص المادة','Article text'), border: const OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _c['version'], decoration: InputDecoration(labelText: tr('الإصدار / التعديل','Version / amendment'), border: const OutlineInputBorder())),
      Wrap(spacing: 8, children: [
        OutlinedButton(onPressed: () async { final d = await _date(_from); if (d != null) setState(() => _from = d); }, child: Text(_from == null ? tr('ساري من','Effective from') : _from!.toIso8601String().substring(0,10))),
        OutlinedButton(onPressed: () async { final d = await _date(_to); if (d != null) setState(() => _to = d); }, child: Text(_to == null ? tr('ساري حتى','Effective to') : _to!.toIso8601String().substring(0,10))),
      ]),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
      FilledButton(onPressed: () { final number = _c['number']!.text.trim(); if (number.isEmpty) return; Navigator.pop(context, _KnowledgeArticleDraft(number:number,title:_c['title']!.text,text:_c['text']!.text,version:_c['version']!.text,effectiveFrom:_from,effectiveTo:_to)); }, child: Text(tr('حفظ المادة','Save article'))),
    ],
  );
}

/// Retrieves existing firm-scoped appeal precedents for the current memo draft.
/// This is deterministic keyword matching, not an AI legal conclusion.
class _MemoSimilarCases extends StatelessWidget {
  const _MemoSimilarCases({
    required this.cases,
    required this.taxType,
    required this.issue,
    required this.facts,
    required this.locale,
  });

  final List<Map<String, dynamic>> cases;
  final String taxType;
  final String issue;
  final String facts;
  final String locale;

  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه')
      .replaceAll(RegExp(r'[^\u0600-\u06FFa-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Set<String> _tokens(String value) {
    const stop = {'في','من','على','الى','عن','هذا','هذه','ذلك','التي','الذي','تم','مع','بعد','قبل','كان','كانت','هو','هي','the','and','for','with'};
    return _normalize(value).split(' ').where((x) => x.length >= 3 && !stop.contains(x)).toSet();
  }

  int _score(Map<String, dynamic> row, Set<String> queryTokens, String normalizedTaxType) {
    final corpus = [
      row['title'], row['tax_type'], row['dispute_subject'], row['facts'],
      row['legal_basis'], row['legal_articles'], row['committee_decision'],
      row['appeal_memo'], ...(row['keywords'] as List? ?? const []),
    ].whereType<Object>().join(' ');
    final caseTokens = _tokens(corpus);
    if (queryTokens.isEmpty) return 0;
    final overlap = queryTokens.intersection(caseTokens).length;
    var score = ((overlap / queryTokens.length) * 100).round();
    final caseTaxType = _normalize(row['tax_type']?.toString() ?? '');
    if (normalizedTaxType.isNotEmpty && caseTaxType.isNotEmpty) {
      if (caseTaxType == normalizedTaxType) {
        score += 35;
      } else if (caseTaxType.contains(normalizedTaxType) || normalizedTaxType.contains(caseTaxType)) {
        score += 15;
      }
    }
    return score;
  }

  void _openCase(BuildContext context, Map<String, dynamic> row) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(row['title']?.toString() ?? ''),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in <String, String>{
                  tr('نوع الضريبة','Tax type'): row['tax_type']?.toString() ?? '—',
                  tr('موضوع النزاع','Dispute subject'): row['dispute_subject']?.toString() ?? '—',
                  tr('الوقائع','Facts'): row['facts']?.toString() ?? '—',
                  tr('الأساس القانوني','Legal basis'): row['legal_basis']?.toString() ?? '—',
                  tr('المواد القانونية','Legal articles'): row['legal_articles']?.toString() ?? '—',
                  tr('قرار اللجنة','Committee decision'): row['committee_decision']?.toString() ?? '—',
                  tr('النتيجة','Outcome'): row['outcome']?.toString() ?? '—',
                  tr('مرجع الحالة','Case reference'): row['reference_number']?.toString() ?? '—',
                }.entries) ...[
                  Text(entry.key, style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 3),
                  SelectableText(entry.value),
                  const SizedBox(height: 10),
                ],
                Text(tr('هذه سابقة داخلية للمقارنة وليست حكماً ملزماً. تحقق من الوقائع والنصوص وتاريخ السريان.','This is an internal precedent for comparison, not binding authority. Verify facts, legislation and effective dates.'), style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('إغلاق','Close')))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final queryTokens = _tokens('$issue $facts');
    final normalizedTaxType = _normalize(taxType);
    final matches = cases
        .map((row) => (row: row, score: _score(row, queryTokens, normalizedTaxType)))
        .where((item) => item.score >= 12)
        .toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    final top = matches.take(5).toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('سوابق وحالات مثل مقترحة','Suggested appeal precedents'), style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(tr('مطابقة مبدئية من مكتبة المكتب حسب نوع الضريبة والوقائع والكلمات المشتركة.','Preliminary matches from the firm library using tax type, facts and shared terms.'), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            if (queryTokens.isEmpty)
              Text(tr('أدخل موضوع النزاع أو الوقائع لعرض الحالات الأقرب.','Enter the dispute subject or facts to find the closest cases.'))
            else if (top.isEmpty)
              Text(tr('لا توجد سابقة مطابقة بدرجة كافية. أضف حالات موثقة للمكتبة لتحسين النتائج.','No sufficiently similar precedent found. Add documented cases to improve results.'))
            else
              for (final item in top)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.gavel_outlined),
                  title: Text(item.row['title']?.toString() ?? ''),
                  subtitle: Text([
                    item.row['tax_type']?.toString() ?? '',
                    item.row['dispute_subject']?.toString() ?? '',
                    item.row['outcome']?.toString() ?? '',
                    if (item.row['case_date'] != null) item.row['case_date'].toString(),
                    tr('درجة تشابه أولية','Preliminary match') + ': ${item.score}',
                  ].where((x) => x.isNotEmpty).join(' • '), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => _openCase(context, item.row),
                ),
          ],
        ),
      ),
    );
  }
}
