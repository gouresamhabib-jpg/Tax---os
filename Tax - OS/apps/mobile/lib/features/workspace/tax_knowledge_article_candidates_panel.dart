import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/app_environment.dart';

class TaxKnowledgeArticleCandidatesPanel extends StatefulWidget {
  const TaxKnowledgeArticleCandidatesPanel({
    required this.locale, required this.firmId, required this.documentId,
    required this.canManage, this.onReviewed, super.key,
  });
  final String locale;
  final String firmId;
  final String documentId;
  final bool canManage;
  final Future<void> Function()? onReviewed;
  @override
  State<TaxKnowledgeArticleCandidatesPanel> createState() => _TaxKnowledgeArticleCandidatesPanelState();
}

class _TaxKnowledgeArticleCandidatesPanelState extends State<TaxKnowledgeArticleCandidatesPanel> {
  late final _db = Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  String? _error;
  final Set<String> _processing = {};
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final rows = await _db.from('tax_knowledge_article_candidates')
        .select('id, article_number, article_title, article_text, evidence_excerpt, source_page, confidence, review_status, review_notes')
        .eq('firm_id', widget.firmId).eq('document_id', widget.documentId)
        .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() { _rows = List<Map<String, dynamic>>.from(rows); _loading = false; _error = null; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _review(Map<String, dynamic> row, String action) async {
    final id = row['id'].toString();
    if (_processing.contains(id)) return;
    String? note;
    if (action == 'reject') {
      final controller = TextEditingController();
      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(tr('استبعاد اقتراح المادة', 'Reject article suggestion')),
        content: TextField(controller: controller, maxLines: 3,
          decoration: InputDecoration(labelText: tr('سبب الاستبعاد (اختياري)', 'Reason (optional)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('استبعاد', 'Reject'))),
        ],
      ));
      if (confirmed != true) return;
      note = controller.text.trim().isEmpty ? null : controller.text.trim();
    }
    setState(() => _processing.add(id));
    try {
      await _db.rpc('review_tax_knowledge_article_candidate', params: {
        'p_candidate_id': id, 'p_action': action, 'p_review_notes': note,
      });
      await _load();
      await widget.onReviewed?.call();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        action == 'approve'
          ? tr('تم اعتماد المادة وإضافتها إلى مكتبة البحث.', 'Article approved and added to the research library.')
          : tr('تم استبعاد اقتراح المادة.', 'Article suggestion rejected.'),
      )));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _processing.remove(id));
    }
  }

  String _status(String value) => switch (value) {
    'approved' => tr('معتمد', 'Approved'),
    'rejected' => tr('مستبعد', 'Rejected'),
    _ => tr('بانتظار المراجعة', 'Pending review'),
  };

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero, initiallyExpanded: true,
    title: Text(tr('اقتراحات المواد القانونية من الذكاء الاصطناعي', 'AI-suggested legal articles'),
      style: const TextStyle(fontWeight: FontWeight.bold)),
    subtitle: Text(tr(
      'لا تدخل هذه الاقتراحات نتائج البحث أو مكتبة المواد إلا بعد اعتمادها.',
      'Suggestions stay out of search and the article library until approved.',
    )),
    children: [
      if (_loading) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
      else if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(
        tr('تعذر تحميل الاقتراحات: $_error', 'Could not load suggestions: $_error'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ))
      else if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(tr(
        'لا توجد اقتراحات بعد. ستظهر هنا بعد اكتمال تحليل المستند.',
        'No suggestions yet. They will appear after document analysis completes.',
      )))
      else for (final row in _rows) Card(
        child: Padding(padding: const EdgeInsets.all(12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(
                '${tr('المادة', 'Article')} ${row['article_number']} ${row['article_title'] ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              )),
              Text(_status(row['review_status'].toString()), style: Theme.of(context).textTheme.labelSmall),
            ]),
            if (row['confidence'] != null) Text(
              '${tr('درجة ثقة آلية', 'Model confidence')}: ${(100 * (row['confidence'] as num)).round()}%',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            if (row['source_page'] != null) Text(
              '${tr('صفحة المصدر', 'Source page')}: ${row['source_page']}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 8),
            Text(tr('مقتطف الإثبات من النص الأصلي', 'Evidence excerpt from source'),
              style: const TextStyle(fontWeight: FontWeight.w600)),
            SelectableText(row['evidence_excerpt'].toString()),
            const SizedBox(height: 8),
            Text(tr('النص المقترح للمادة', 'Proposed article text'),
              style: const TextStyle(fontWeight: FontWeight.w600)),
            SelectableText(row['article_text'].toString()),
            if ((row['review_notes'] ?? '').toString().isNotEmpty) Text(
              '${tr('ملاحظة المراجعة', 'Review note')}: ${row['review_notes']}',
            ),
            if (widget.canManage && row['review_status'] == 'pending') ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                FilledButton.icon(
                  onPressed: _processing.contains(row['id'].toString()) ? null : () => _review(row, 'approve'),
                  icon: const Icon(Icons.check), label: Text(tr('اعتماد المادة', 'Approve article')),
                ),
                OutlinedButton.icon(
                  onPressed: _processing.contains(row['id'].toString()) ? null : () => _review(row, 'reject'),
                  icon: const Icon(Icons.close), label: Text(tr('استبعاد', 'Reject')),
                ),
              ]),
            ],
          ],
        )),
      ),
    ],
  );
}
