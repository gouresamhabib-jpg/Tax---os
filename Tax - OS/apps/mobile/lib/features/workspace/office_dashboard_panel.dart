import 'package:material_ui/material_ui.dart';

class OfficeDashboardPanel extends StatelessWidget {
  const OfficeDashboardPanel({required this.locale, required this.clientsFuture, required this.tasksFuture, required this.membersFuture, required this.onOpenClients, required this.onOpenTasks, required this.onRefresh, super.key});
  final String locale;
  final Future<List<Map<String, dynamic>>> clientsFuture, tasksFuture, membersFuture;
  final VoidCallback onOpenClients, onOpenTasks, onRefresh;
  bool get ar => locale == 'ar';
  String tr(String a, String e) => ar ? a : e;
  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
    future: Future.wait([clientsFuture, tasksFuture, membersFuture]),
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (s.hasError) return Center(child: Text(s.error.toString()));
      final clients = s.data![0] as List<Map<String, dynamic>>;
      final tasks = s.data![1] as List<Map<String, dynamic>>;
      final members = s.data![2] as List<Map<String, dynamic>>;
      final today = DateTime.now();
      final open = tasks.where((t) => !{'completed','cancelled'}.contains(t['status'])).toList();
      final overdue = open.where((t) { final d = t['due_at'] == null ? null : DateTime.tryParse(t['due_at'].toString()); return d != null && d.isBefore(DateTime(today.year,today.month,today.day)); }).toList();
      final completed = tasks.where((t) => t['status'] == 'completed').length;
      final dueSoon = open.where((t) { final d = t['due_at'] == null ? null : DateTime.tryParse(t['due_at'].toString()); return d != null && !d.isBefore(DateTime(today.year,today.month,today.day)) && d.isBefore(DateTime(today.year,today.month,today.day+8)); }).toList();
      final clientNames = {for (final x in clients) x['id']: x['display_name']};
      final memberNames = {for (final x in members) x['membership_id']: x['display_name']};
      final workload = <String,int>{};
      for (final t in open) { final id = t['assignee_membership_id']?.toString(); if (id != null) workload[id] = (workload[id] ?? 0) + 1; }
      final sorted = workload.entries.toList()..sort((a,b) => b.value.compareTo(a.value));
      final upcoming = [...dueSoon]..sort((a,b) => a['due_at'].toString().compareTo(b['due_at'].toString()));
      return SingleChildScrollView(padding: const EdgeInsets.all(24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1180), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(tr('نظرة عامة على المكتب','Office overview'), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)), const SizedBox(height: 4), Text(tr('ملخص مباشر للعملاء والمهام وحالة التنفيذ.','Live snapshot of clients, tasks, and execution status.'))])), IconButton(onPressed: onRefresh, tooltip: tr('تحديث','Refresh'), icon: const Icon(Icons.refresh))]),
        const SizedBox(height: 20),
        LayoutBuilder(builder: (context, box) { final n = box.maxWidth > 850 ? 4 : box.maxWidth > 520 ? 2 : 1; final w = (box.maxWidth-(n-1)*12)/n; return Wrap(spacing:12, runSpacing:12, children: [
          SizedBox(width:w, child:_Metric(title:tr('إجمالي العملاء','Total clients'), value:clients.length, icon:Icons.business_outlined, tap:onOpenClients)),
          SizedBox(width:w, child:_Metric(title:tr('المهام المفتوحة','Open tasks'), value:open.length, icon:Icons.pending_actions_outlined, tap:onOpenTasks)),
          SizedBox(width:w, child:_Metric(title:tr('المهام المتأخرة','Overdue tasks'), value:overdue.length, icon:Icons.warning_amber_rounded, tap:onOpenTasks)),
          SizedBox(width:w, child:_Metric(title:tr('المهام المكتملة','Completed tasks'), value:completed, icon:Icons.task_alt_outlined, tap:onOpenTasks)),
        ]); }),
        const SizedBox(height:16),
        LayoutBuilder(builder:(context, box) { final workloadCard = _Section(title:tr('توزيع المهام على الفريق','Team workload'), child: sorted.isEmpty ? Text(tr('لا توجد مهام مفتوحة مسندة.','No open assigned tasks.')) : Column(children:[for(final e in sorted.take(6)) ListTile(contentPadding:EdgeInsets.zero, leading:const CircleAvatar(child:Icon(Icons.person_outline)), title:Text(memberNames[e.key]?.toString() ?? tr('عضو بالفريق','Team member')), trailing:Chip(label:Text(e.value.toString()))) ]));
          final dueCard = _Section(title:tr('الأقرب استحقاقًا','Upcoming due dates'), child: upcoming.isEmpty ? Text(tr('لا توجد مهام مستحقة خلال 7 أيام.','No tasks due in the next 7 days.')) : Column(children:[for(final t in upcoming.take(6)) ListTile(contentPadding:EdgeInsets.zero, title:Text(t['title'].toString()), subtitle:Text(clientNames[t['client_id']]?.toString() ?? ''), trailing:Text(t['due_at'].toString().substring(0,10))) ]));
          return box.maxWidth < 760 ? Column(children:[workloadCard,const SizedBox(height:12),dueCard]) : Row(crossAxisAlignment:CrossAxisAlignment.start, children:[Expanded(child:workloadCard),const SizedBox(width:12),Expanded(child:dueCard)]); }),
        const SizedBox(height:12),
        _Section(title:tr('مؤشرات المكتب','Office indicators'), child:Wrap(spacing:28, runSpacing:12, children:[_SmallMetric(label:tr('أعضاء نشطون','Active members'),value:members.length),_SmallMetric(label:tr('مستحقة خلال 7 أيام','Due in 7 days'),value:dueSoon.length),_SmallMetric(label:tr('نسبة الإنجاز','Completion rate'),value:tasks.isEmpty?0:completed*100~/tasks.length,suffix:'%')]))
      ]))));
    },
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.title,required this.value,required this.icon,required this.tap});
  final String title; final int value; final IconData icon; final VoidCallback tap;
  @override Widget build(BuildContext context) => Card(child:InkWell(onTap:tap,borderRadius:BorderRadius.circular(12),child:Padding(padding:const EdgeInsets.all(18),child:Row(children:[CircleAvatar(child:Icon(icon)),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title),const SizedBox(height:5),Text(value.toString(),style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w800))]))]))));
}
class _Section extends StatelessWidget {
  const _Section({required this.title,required this.child}); final String title; final Widget child;
  @override Widget build(BuildContext context) => Card(child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w800)),const Divider(height:20),child])));
}
class _SmallMetric extends StatelessWidget {
  const _SmallMetric({required this.label,required this.value,this.suffix=''}); final String label; final int value; final String suffix;
  @override Widget build(BuildContext context) => Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,style:Theme.of(context).textTheme.bodySmall),Text('$value$suffix',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))]);
}