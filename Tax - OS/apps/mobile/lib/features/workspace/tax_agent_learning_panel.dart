import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class TaxAgentLearningPanel extends StatefulWidget {
  const TaxAgentLearningPanel({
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
  State<TaxAgentLearningPanel> createState() => _TaxAgentLearningPanelState();
}

class _TaxAgentLearningPanelState extends State<TaxAgentLearningPanel> {
  late final _db = Supabase.instance.client.schema('taxos_prototype');
  late Future<List<Map<String, dynamic>>> _future = _load();
  bool _saving = false;

  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await _db.from('tax_agent_learning_feedback')
        .select()
        .eq('firm_id', widget.firmId)
        .order('created_at', ascending: false)
        .limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  void _refresh() => setState(() => _future = _load());

  Future<void> _addFeedback() async {
    final draft = await showDialog<_LearningDraft>(
      context: context,
      builder: (_) => _LearningFeedbackDialog(locale: widget.locale),
    );
    if (draft == null) return;
    setState(() => _saving = true);
    try {
      await _db.from('tax_agent_learning_feedback').insert({
        'firm_id': widget.firmId,
        'title': draft.title,
        'feedback_type': draft.type,
        'tax_type': _nil(draft.taxType),
        'context': _nil(draft.context),
        'agent_output': _nil(draft.agentOutput),
        'corrected_content': draft.correctedContent,
        'rationale': _nil(draft.rationale),
        'source_reference': _nil(draft.sourceReference),
        'source_url': _nil(draft.sourceUrl),
        'submitted_by_membership_id': widget.membershipId,
        'review_status': 'pending',
      });
      _refresh();
      _message(tr('تم تسجيل الملاحظة وإرسالها للمراجعة.','Feedback submitted for review.'));
    } catch (e) {
      _message(e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _review(Map<String, dynamic> row, String status) async {
    try {
      await _db.from('tax_agent_learning_feedback').update({
        'review_status': status,
        'reviewed_by_membership_id': widget.membershipId,
        'reviewed_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('firm_id', widget.firmId).eq('id', row['id']);
      _refresh();
      _message(status == 'approved'
          ? tr('تم اعتماد التصحيح وسيُستخدم في التحليلات القادمة.','Approved; this correction will guide future analyses.')
          : tr('تم رفض الملاحظة ولن تؤثر على التحليلات.','Rejected; this feedback will not affect future analyses.'));
    } catch (e) {
      _message(e.toString(), error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(value),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ));
  }

  String _status(String value) => switch (value) {
    'approved' => tr('معتمد — يدخل في ذاكرة المساعد','Approved — used as assistant guidance'),
    'rejected' => tr('مرفوض — لا يستخدم','Rejected — not used'),
    _ => tr('بانتظار المراجعة','Pending review'),
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('تعلم المساعد وملاحظات التصحيح','Agent learning & feedback'),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(tr('سجّل الأخطاء والتصحيحات. لن تؤثر على التحليلات إلا بعد اعتمادها من مدير المكتب.',
              'Record errors and corrections. They influence future analyses only after a firm manager approves them.')),
        ])),
        FilledButton.icon(
          onPressed: _saving ? null : _addFeedback,
          icon: const Icon(Icons.add_comment_outlined),
          label: Text(tr('إضافة تصحيح','Add correction')),
        ),
      ]),
      const SizedBox(height: 12),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('تعذر تحميل سجل التعلم.','Could not load learning feedback.')),
              TextButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh),
                  label: Text(tr('إعادة المحاولة','Retry'))),
            ]));
          }
          final rows = snapshot.data ?? [];
          if (rows.isEmpty) {
            return Center(child: Text(tr('لا توجد تصحيحات مسجلة حتى الآن.','No feedback has been recorded yet.')));
          }
          return ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final row = rows[index];
              final status = row['review_status']?.toString() ?? 'pending';
              final body = [
                if ((row['tax_type'] ?? '').toString().isNotEmpty) row['tax_type'],
                if ((row['source_reference'] ?? '').toString().isNotEmpty) row['source_reference'],
                _status(status),
              ].join(' • ');
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(row['title']?.toString() ?? '',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
                      Chip(label: Text(status == 'approved' ? tr('معتمد','Approved') :
                          status == 'rejected' ? tr('مرفوض','Rejected') : tr('قيد المراجعة','Pending'))),
                    ]),
                    Text(body, style: Theme.of(context).textTheme.labelSmall),
                    if ((row['context'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(tr('السياق','Context'), style: const TextStyle(fontWeight: FontWeight.bold)),
                      SelectableText(row['context'].toString()),
                    ],
                    const SizedBox(height: 8),
                    if ((row['agent_output'] ?? '').toString().isNotEmpty) ...[
                      Text(tr('نتيجة المساعد','Agent output'), style: const TextStyle(fontWeight: FontWeight.bold)),
                      SelectableText(row['agent_output'].toString()),
                      const SizedBox(height: 8),
                    ],
                    Text(tr('التصحيح المعتمد المقترح','Suggested correction'), style: const TextStyle(fontWeight: FontWeight.bold)),
                    SelectableText(row['corrected_content']?.toString() ?? ''),
                    if ((row['rationale'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(tr('سبب التصحيح','Why this is correct'), style: const TextStyle(fontWeight: FontWeight.bold)),
                      SelectableText(row['rationale'].toString()),
                    ],
                    if ((row['source_url'] ?? '').toString().isNotEmpty)
                      Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(
                        onPressed: () => _openUrl(row['source_url'].toString()),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text(tr('فتح المصدر','Open source')),
                      )),
                    if (widget.canManage && status == 'pending') ...[
                      const Divider(),
                      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        TextButton(onPressed: () => _review(row, 'rejected'),
                            child: Text(tr('رفض','Reject'))),
                        const SizedBox(width: 8),
                        FilledButton.icon(onPressed: () => _review(row, 'approved'),
                            icon: const Icon(Icons.verified_outlined),
                            label: Text(tr('اعتماد وإدخال في ذاكرة المساعد','Approve & learn'))),
                      ]),
                    ],
                  ]),
                ),
              );
            },
          );
        },
      )),
    ],
  );

  Future<void> _openUrl(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) return;
    // Only allow ordinary HTTPS source references.
    if (uri.scheme != 'https') return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

class _LearningDraft {
  const _LearningDraft({
    required this.title, required this.type, required this.taxType,
    required this.context, required this.agentOutput, required this.correctedContent,
    required this.rationale, required this.sourceReference, required this.sourceUrl,
  });
  final String title, type, taxType, context, agentOutput, correctedContent, rationale, sourceReference, sourceUrl;
}

class _LearningFeedbackDialog extends StatefulWidget {
  const _LearningFeedbackDialog({required this.locale});
  final String locale;
  @override
  State<_LearningFeedbackDialog> createState() => _LearningFeedbackDialogState();
}

class _LearningFeedbackDialogState extends State<_LearningFeedbackDialog> {
  final _fields = {
    for (final key in ['title','taxType','context','agentOutput','correctedContent','rationale','sourceReference','sourceUrl'])
      key: TextEditingController(),
  };
  String _type = 'correction';
  bool get ar => widget.locale == 'ar';
  String tr(String a, String e) => ar ? a : e;

  @override
  void dispose() {
    for (final c in _fields.values) { c.dispose(); }
    super.dispose();
  }

  Widget _field(String key, String label, {int lines = 1, bool required = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _fields[key],
          maxLines: lines,
          decoration: InputDecoration(
            labelText: required ? '$label *' : label,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('تسجيل تصحيح للمساعد','Submit agent correction')),
    content: SizedBox(width: 620, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _field('title', tr('عنوان الملاحظة','Feedback title'), required: true),
        DropdownButtonFormField<String>(
          initialValue: _type,
          decoration: InputDecoration(labelText: tr('نوع الملاحظة','Feedback type'), border: const OutlineInputBorder()),
          items: [
            DropdownMenuItem(value: 'correction', child: Text(tr('تصحيح معلومة أو تحليل','Correction'))),
            DropdownMenuItem(value: 'preference', child: Text(tr('تفضيل في أسلوب العمل','Working preference'))),
            DropdownMenuItem(value: 'source_quality', child: Text(tr('ملاحظة على جودة المصدر','Source quality'))),
            DropdownMenuItem(value: 'analysis_rating', child: Text(tr('تقييم نتيجة تحليل','Analysis rating'))),
          ],
          onChanged: (v) => setState(() => _type = v ?? 'correction'),
        ),
        const SizedBox(height: 10),
        _field('taxType', tr('نوع الضريبة / الموضوع','Tax type / topic')),
        _field('context', tr('السياق والوقائع','Context and facts'), lines: 3),
        _field('agentOutput', tr('ما الذي قاله المساعد؟','What did the agent say?'), lines: 3),
        _field('correctedContent', tr('التصحيح أو القاعدة المطلوبة','Correction or preferred rule'), lines: 4, required: true),
        _field('rationale', tr('سبب التصحيح','Reason for correction'), lines: 3),
        _field('sourceReference', tr('المرجع (قانون / مادة / حكم)','Reference (law / article / ruling)')),
        _field('sourceUrl', tr('رابط المصدر الرسمي HTTPS','Official HTTPS source URL')),
      ],
    ))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('إلغاء','Cancel'))),
      FilledButton(
        onPressed: () {
          final title = _fields['title']!.text.trim();
          final corrected = _fields['correctedContent']!.text.trim();
          if (title.isEmpty || corrected.isEmpty) return;
          final sourceUrl = _fields['sourceUrl']!.text.trim();
          if (sourceUrl.isNotEmpty) {
            final uri = Uri.tryParse(sourceUrl);
            if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
          }
          Navigator.pop(context, _LearningDraft(
            title: title, type: _type,
            taxType: _fields['taxType']!.text.trim(),
            context: _fields['context']!.text.trim(),
            agentOutput: _fields['agentOutput']!.text.trim(),
            correctedContent: corrected,
            rationale: _fields['rationale']!.text.trim(),
            sourceReference: _fields['sourceReference']!.text.trim(),
            sourceUrl: sourceUrl,
          ));
        },
        child: Text(tr('إرسال للمراجعة','Submit for review')),
      ),
    ],
  );
}

String? _nil(String? value) => value == null || value.trim().isEmpty ? null : value.trim();
