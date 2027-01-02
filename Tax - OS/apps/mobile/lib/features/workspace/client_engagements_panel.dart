import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/app_environment.dart';

class ClientEngagementsPanel extends StatefulWidget {
  const ClientEngagementsPanel({required this.locale, required this.firmId, required this.membershipId, required this.canManage, this.serviceAreaFilter, this.clientIdFilter, this.onClearClientFilter, super.key});
  final String locale, firmId, membershipId;
  final String? serviceAreaFilter, clientIdFilter;
  final VoidCallback? onClearClientFilter;
  final bool canManage;
  @override State<ClientEngagementsPanel> createState() => _ClientEngagementsPanelState();
}
class _ClientEngagementsPanelState extends State<ClientEngagementsPanel> {
  late final _db=Supabase.instance.client.schema(AppEnvironment.supabaseSchema);
  late Future<_Data> _future;
  String _search='',_type='all',_status='all',_serviceArea='all';
  bool get ar=>widget.locale=='ar';
  String tr(String a,String e)=>ar?a:e;
  @override void initState(){super.initState();_future=_load();}
  Future<_Data> _load() async {
    final clients=await _db.from('clients').select('id,display_name').eq('firm_id',widget.firmId).isFilter('archived_at',null).order('display_name');
    final members=await _db.rpc('list_firm_members',params:{'p_firm_id':widget.firmId});
    final rows=await _db.from('client_engagements').select('id,client_id,service_area,engagement_type,title,reference_number,tax_year,status,start_date,due_date,completed_at,assignee_membership_id,reviewer_membership_id,scope,description,outcome,notes,created_by_membership_id').eq('firm_id',widget.firmId).order('updated_at',ascending:false);
    return _Data(List<Map<String,dynamic>>.from(clients),List<Map<String,dynamic>>.from(members as List),List<Map<String,dynamic>>.from(rows));
  }
  Future<void> _refresh() async {setState(()=>_future=_load());await _future;}
  String _typeLabel(String x)=>switch(x){
    'bookkeeping'=>tr('مسك الدفاتر','Bookkeeping'),'financial_statements'=>tr('إعداد القوائم المالية','Financial statements'),
    'accounting_advisory'=>tr('استشارات محاسبية','Accounting advisory'),'accounting_other'=>tr('خدمات محاسبية أخرى','Other accounting'),
    'financial_statement_audit'=>tr('مراجعة قوائم مالية','Financial statement audit'),'limited_review'=>tr('فحص محدود','Limited review'),
    'agreed_upon_procedures'=>tr('إجراءات متفق عليها','Agreed-upon procedures'),'assurance_other'=>tr('خدمات تأكيد أخرى','Other assurance'),
    'tax_audit'=>tr('فحص ضريبي','Tax audit'),'company_formation'=>tr('تأسيس شركة','Company formation'),
    'tax_registration'=>tr('تسجيل ضريبي','Tax registration'),'appeal'=>tr('طعن / تظلم','Appeal / objection'),
    'inspection'=>tr('حصر / معاينة','Inspection'),'tax_advisory'=>tr('استشارات ضريبية','Tax advisory'),
    'corporate_amendment'=>tr('تعديل شركة','Corporate amendment'),'commercial_registration'=>tr('سجل تجاري','Commercial registration'),
    'investment_services'=>tr('خدمات هيئة الاستثمار','Investment services'),'liquidation'=>tr('تصفية شركة','Liquidation'),
    'corporate_other'=>tr('خدمات شركات أخرى','Other corporate'),_=>tr('أخرى','Other')};
  String _statusLabel(String x)=>switch(x){
    'new'=>tr('جديد','New'),'in_progress'=>tr('جاري العمل','In progress'),'waiting_client'=>tr('بانتظار العميل','Waiting for client'),
    'waiting_authority'=>tr('بانتظار المصلحة','Waiting for authority'),'completed'=>tr('مكتمل','Completed'),'cancelled'=>tr('ملغي','Cancelled'),_=>x};
  void _msg(String s,{bool error=false}){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s),backgroundColor:error?Theme.of(context).colorScheme.error:null));}
  Future<void> _create(_Data data) async {
    if(data.clients.isEmpty||data.members.isEmpty){_msg(tr('أضف عميلًا وعضوًا بالمكتب أولًا.','Add a client and an office member first.'),error:true);return;}
    final d=await showDialog<_Draft>(context:context,builder:(_)=>_Form(locale:widget.locale,data:data,initialServiceArea:widget.serviceAreaFilter??(_serviceArea=='all'?'tax':_serviceArea),initialClientId:widget.clientIdFilter));
    if(d==null)return;
    try{
      final row=await _db.from('client_engagements').insert({
        'firm_id':widget.firmId,'client_id':d.client,'service_area':d.serviceArea,'engagement_type':d.type,'title':d.title,
        'reference_number':_nil(d.reference),'tax_year':_nil(d.year),'status':d.status,
        'start_date':_date(d.start),'due_date':d.due==null?null:_date(d.due!),
        'completed_at':d.status=='completed'?_date(DateTime.now()):null,
        'assignee_membership_id':d.assignee,'reviewer_membership_id':d.reviewer,
        'scope':_nil(d.scope),'description':_nil(d.description),'notes':_nil(d.notes),
        'created_by_membership_id':widget.membershipId,'updated_by_membership_id':widget.membershipId
      }).select('id').single();
      await _db.from('client_engagement_events').insert({'firm_id':widget.firmId,'engagement_id':row['id'],'event_type':'created','title':tr('تم فتح ملف العمل','Engagement opened'),'details':_nil(d.description),'actor_membership_id':widget.membershipId});
      await _refresh();_msg(tr('تم فتح ملف العمل وحفظه.','Engagement opened and saved.'));
    }on PostgrestException catch(e){_msg(e.message,error:true);}
  }
  Future<void> _edit(_Data data,Map<String,dynamic> row) async {
    final d=await showDialog<_Draft>(context:context,builder:(_)=>_Form(locale:widget.locale,data:data,initialServiceArea:row['service_area'] as String? ?? 'tax',initialClientId:row['client_id'] as String?,row:row));
    if(d==null)return;
    try{
      await _db.from('client_engagements').update({
        'client_id':d.client,'service_area':d.serviceArea,'engagement_type':d.type,'title':d.title,'reference_number':_nil(d.reference),'tax_year':_nil(d.year),
        'status':d.status,'start_date':_date(d.start),'due_date':d.due==null?null:_date(d.due!),
        'completed_at':d.status=='completed'?(row['completed_at']??_date(DateTime.now())):null,
        'assignee_membership_id':d.assignee,'reviewer_membership_id':d.reviewer,'scope':_nil(d.scope),
        'description':_nil(d.description),'notes':_nil(d.notes),'updated_by_membership_id':widget.membershipId
      }).eq('firm_id',widget.firmId).eq('id',row['id']);
      if(row['status']!=d.status){await _db.from('client_engagement_events').insert({
        'firm_id':widget.firmId,'engagement_id':row['id'],'event_type':'status_change',
        'title':tr('تغيير الحالة إلى ','Status changed to ')+_statusLabel(d.status),'actor_membership_id':widget.membershipId});}
      await _refresh();_msg(tr('تم تحديث ملف العمل.','Engagement updated.'));
    }on PostgrestException catch(e){_msg(e.message,error:true);}
  }
  Future<void> _addEvent(Map<String,dynamic> row) async {
    final d=await showDialog<_EventDraft>(context:context,builder:(_)=>_EventForm(locale:widget.locale));
    if(d==null)return;
    try{
      await _db.from('client_engagement_events').insert({'firm_id':widget.firmId,'engagement_id':row['id'],'event_type':d.type,'event_date':d.date.toUtc().toIso8601String(),'title':d.title,'details':_nil(d.details),'actor_membership_id':widget.membershipId});
      await _refresh();_msg(tr('تم تسجيل التحديث.','Update recorded.'));
    }on PostgrestException catch(e){_msg(e.message,error:true);}
  }
  Future<void> _details(_Data data,Map<String,dynamic> row) async {
    final events=await _db.from('client_engagement_events').select('event_type,event_date,title,details,actor_membership_id').eq('firm_id',widget.firmId).eq('engagement_id',row['id']).order('event_date',ascending:false);
    final tasks=await _db.from('work_items').select('id,title,status,priority,due_at,assignee_membership_id,reviewer_membership_id').eq('firm_id',widget.firmId).eq('engagement_id',row['id']).isFilter('archived_at',null).order('due_at');
    final documents=await _db.from('client_documents').select('id,title,original_file_name,storage_path,created_at').eq('firm_id',widget.firmId).eq('engagement_id',row['id']).isFilter('archived_at',null).order('created_at',ascending:false);
    if(!mounted)return;
    final clients={for(final x in data.clients)x['id']:x['display_name']};
    final members={for(final x in data.members)x['membership_id']:x['display_name']};
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(row['title'] as String),
      content:SizedBox(width:620,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        _detail(tr('العميل','Client'),clients[row['client_id']]?.toString()??'—'),
        _detail(tr('القسم','Workspace'),_serviceAreaLabel(row['service_area'])),
        _detail(tr('نوع الخدمة','Service'),_typeLabel(row['engagement_type'])),
        _detail(tr('الحالة','Status'),_statusLabel(row['status'])),
        _detail(tr('المسؤول','Assignee'),members[row['assignee_membership_id']]?.toString()??'—'),
        _detail(tr('المراجع','Reviewer'),members[row['reviewer_membership_id']]?.toString()??'—'),
        _detail(tr('رقم المرجع','Reference'),row['reference_number']?.toString()??'—'),
        _detail(tr('السنة الضريبية','Tax year'),row['tax_year']?.toString()??'—'),
        _detail(tr('تاريخ الفتح','Opened'),row['start_date']?.toString()??'—'),
        _detail(tr('موعد الاستحقاق','Due date'),row['due_date']?.toString()??'—'),
        _detail(tr('نطاق التكليف','Scope'),row['scope']?.toString()??'—'),
        _detail(tr('تفاصيل العمل','Description'),row['description']?.toString()??'—'),
        _detail(tr('ملاحظات','Notes'),row['notes']?.toString()??'—'),
        const Divider(height:26),
        Row(children:[Expanded(child:Text(tr('المهام المرتبطة','Linked tasks'),style:const TextStyle(fontWeight:FontWeight.bold))),if(widget.canManage)TextButton.icon(onPressed:(){Navigator.pop(ctx);_createTask(data,row).then((_)=>_details(data,row));},icon:const Icon(Icons.add),label:Text(tr('إضافة مهمة','Add task')))]),
        if(tasks.isEmpty)Text(tr('لا توجد مهام مرتبطة بملف العمل.','No tasks linked to this engagement.')),
        for(final task in tasks)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.task_alt),title:Text(task['title'] as String),subtitle:Text([_taskStatus(task['status'] as String),members[task['assignee_membership_id']]?.toString()??'—',if(task['due_at']!=null)task['due_at'].toString().substring(0,10)].join(' • '))),
        const Divider(height:26),
        Row(children:[Expanded(child:Text(tr('مستندات ملف العمل','Engagement documents'),style:const TextStyle(fontWeight:FontWeight.bold))),TextButton.icon(onPressed:(){Navigator.pop(ctx);_uploadEngagementDocument(row).then((_)=>_details(data,row));},icon:const Icon(Icons.upload_file),label:Text(tr('رفع مستند','Upload document')))]),
        if(documents.isEmpty)Text(tr('لا توجد مستندات مرتبطة بملف العمل.','No documents linked to this engagement.')),
        for(final doc in documents)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.description_outlined),title:Text(doc['title'] as String),subtitle:Text(doc['original_file_name'] as String),trailing:IconButton(tooltip:tr('فتح المستند','Open document'),onPressed:doc['storage_path']==null?null:()=>_openEngagementDocument(doc['storage_path'] as String),icon:const Icon(Icons.open_in_new))),
        const Divider(height:26),
        Row(children:[Expanded(child:Text(tr('سجل الإجراءات والتحديثات','Activity timeline'),style:const TextStyle(fontWeight:FontWeight.bold))),TextButton.icon(onPressed:(){Navigator.pop(ctx);_addEvent(row);},icon:const Icon(Icons.add),label:Text(tr('إضافة تحديث','Add update')))]),
        if(events.isEmpty)Text(tr('لا توجد تحديثات مسجلة.','No updates recorded.')),
        for(final e in events)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.history),title:Text(e['title'] as String),subtitle:Text([e['event_date'].toString().replaceFirst('T',' ').substring(0,16),members[e['actor_membership_id']]?.toString()??'',e['details']?.toString()??''].where((x)=>x.isNotEmpty).join(' • ')))
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(tr('إغلاق','Close'))),if(widget.canManage)FilledButton.icon(onPressed:(){Navigator.pop(ctx);_edit(data,row);},icon:const Icon(Icons.edit),label:Text(tr('تعديل الملف','Edit file')))]
    ));
  }
  String _taskStatus(String status)=>switch(status){
    'todo'=>tr('لم تبدأ','To do'),'in_progress'=>tr('جاري التنفيذ','In progress'),
    'ready_for_review'=>tr('بانتظار المراجعة','Ready for review'),'blocked'=>tr('متوقفة','Blocked'),
    'completed'=>tr('مكتملة','Completed'),'cancelled'=>tr('ملغاة','Cancelled'),_=>status};

  Future<void> _createTask(_Data data,Map<String,dynamic> engagement) async {
    if(!widget.canManage){_msg(tr('ليس لديك صلاحية إنشاء المهام.','You cannot create tasks.'),error:true);return;}
    final draft=await showDialog<_TaskDraft>(context:context,builder:(_)=>_TaskForm(locale:widget.locale,members:data.members,defaultAssignee:engagement['assignee_membership_id'] as String?));
    if(draft==null)return;
    try{
      await _db.from('work_items').insert({
        'firm_id':widget.firmId,'client_id':engagement['client_id'],'engagement_id':engagement['id'],
        'title':draft.title,'description':_nil(draft.description),'service_area':engagement['service_area'],'status':'todo','priority':draft.priority,
        'assignee_membership_id':draft.assignee,'reviewer_membership_id':draft.reviewer,
        'created_by_membership_id':widget.membershipId,'updated_by_membership_id':widget.membershipId,
        'due_at':draft.due==null?null:DateTime.utc(draft.due!.year,draft.due!.month,draft.due!.day).toIso8601String()
      });
      _msg(tr('تم إنشاء المهمة وربطها بملف العمل.','Task created and linked to the engagement.'));
    }on PostgrestException catch(e){_msg(e.message,error:true);}
  }

  Future<void> _uploadEngagementDocument(Map<String,dynamic> engagement) async {
    final picked=await FilePicker.pickFiles(type:FileType.custom,allowedExtensions:['pdf','png','jpg','jpeg','xlsx','xls','doc','docx'],allowMultiple:false,withData:true);
    if(picked==null||picked.files.isEmpty||!mounted)return;
    final file=picked.files.single;final bytes=file.bytes;
    if(bytes==null||bytes.isEmpty){_msg(tr('تعذر قراءة الملف المختار.','Could not read the selected file.'),error:true);return;}
    if(bytes.length>20*1024*1024){_msg(tr('الحد الأقصى لحجم الملف 20 ميجابايت.','Maximum file size is 20 MB.'),error:true);return;}
    String? documentId;
    try{
      final mime=_engagementMimeType(file.extension);
      final inserted=await _db.from('client_documents').insert({
        'firm_id':widget.firmId,'client_id':engagement['client_id'],'engagement_id':engagement['id'],
        'category':'other','title':file.name,'original_file_name':file.name,'mime_type':mime,
        'file_size_bytes':bytes.length,'uploaded_by_membership_id':widget.membershipId
      }).select('id').single();
      documentId=inserted['id'] as String;
      final safeName=file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'),'_');
      final objectPath=widget.firmId+'/'+engagement['client_id'].toString()+'/'+documentId+'/'+safeName;
      await Supabase.instance.client.storage.from('taxos-client-documents').uploadBinary(objectPath,bytes,fileOptions:FileOptions(contentType:mime,upsert:false));
      await _db.from('client_documents').update({'storage_path':objectPath}).eq('firm_id',widget.firmId).eq('id',documentId);
      _msg(tr('تم رفع المستند وربطه بملف العمل.','Document uploaded and linked to the engagement.'));
    }catch(error){
      if(documentId!=null){try{await _db.from('client_documents').update({'archived_at':DateTime.now().toUtc().toIso8601String()}).eq('firm_id',widget.firmId).eq('id',documentId);}catch(_){}}
      _msg(error.toString(),error:true);
    }
  }

  Future<void> _openEngagementDocument(String path) async {
    try{
      final url=await Supabase.instance.client.storage.from('taxos-client-documents').createSignedUrl(path,60);
      await launchUrl(Uri.parse(url),mode:LaunchMode.externalApplication);
    }catch(error){_msg(error.toString(),error:true);}
  }

  Widget _detail(String l,String v)=>Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[SizedBox(width:140,child:Text(l,style:const TextStyle(fontWeight:FontWeight.w700))),Expanded(child:SelectableText(v))]));
  @override Widget build(BuildContext context)=>FutureBuilder<_Data>(future:_future,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
    if(s.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(tr('تعذر تحميل ملفات الأعمال.','Could not load engagements.')),SelectableText(s.error.toString()),TextButton(onPressed:_refresh,child:Text(tr('إعادة المحاولة','Retry')))]));
    final data=s.data!;
    final clients={for(final x in data.clients)x['id'] as String:x['display_name'] as String};
    final members={for(final x in data.members)x['membership_id'] as String:x['display_name'] as String};
    final rows=data.rows.where((x){final hay=[x['title'],x['reference_number'],x['tax_year'],x['scope'],x['description'],clients[x['client_id']]].whereType<Object>().join(' ').toLowerCase();final area=widget.serviceAreaFilter??_serviceArea;return (area=='all'||x['service_area']==area)&&(widget.clientIdFilter==null||x['client_id']==widget.clientIdFilter)&&(_type=='all'||x['engagement_type']==_type)&&(_status=='all'||x['status']==_status)&&hay.contains(_search.toLowerCase());}).toList();
    final open=rows.where((x)=>!{'completed','cancelled'}.contains(x['status'])).length;
    final overdue=rows.where((x){final d=DateTime.tryParse(x['due_date']?.toString()??'');return d!=null&&d.isBefore(DateTime.now())&&!{'completed','cancelled'}.contains(x['status']);}).length;
    return SingleChildScrollView(padding:const EdgeInsets.all(24),child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1180),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(tr('ملفات الأعمال والخدمات','Engagements & services'),style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),Text(tr('ملف موحد لكل خدمة يقدمها المكتب، مرتبط بالعميل والمهام والمستندات وسجل الإجراءات.','One engagement record per office service, linked to the client, tasks, documents and activity history.'))])),if(widget.canManage)FilledButton.icon(onPressed:()=>_create(data),icon:const Icon(Icons.add),label:Text(tr('فتح ملف عمل','New engagement')))]),
      const SizedBox(height:14),
      if(widget.clientIdFilter!=null)Padding(padding:const EdgeInsets.only(bottom:10),child:Row(children:[Expanded(child:Text(tr('عرض ملفات العميل: ','Showing engagements for: ')+(clients[widget.clientIdFilter]??''),style:const TextStyle(fontWeight:FontWeight.w700))),TextButton.icon(onPressed:widget.onClearClientFilter,icon:const Icon(Icons.filter_alt_off),label:Text(tr('عرض كل العملاء','Show all clients')))])),
      Wrap(spacing:8,children:[Chip(label:Text(tr('إجمالي الملفات: ','Total: ')+rows.length.toString())),Chip(label:Text(tr('مفتوحة: ','Open: ')+open.toString())),Chip(avatar:const Icon(Icons.warning_amber,size:16),label:Text(tr('متأخرة: ','Overdue: ')+overdue.toString()))]),
      const SizedBox(height:12),
      TextField(decoration:InputDecoration(prefixIcon:const Icon(Icons.search),hintText:tr('ابحث بالعميل أو الملف أو المرجع','Search client, file or reference'),border:const OutlineInputBorder()),onChanged:(v)=>setState(()=>_search=v)),
      const SizedBox(height:10),
      Wrap(spacing:10,runSpacing:8,children:[
        if(widget.serviceAreaFilter==null)SizedBox(width:220,child:DropdownButtonFormField<String>(initialValue:_serviceArea,decoration:InputDecoration(labelText:tr('القسم','Workspace')),items:[DropdownMenuItem(value:'all',child:Text(tr('كل الأقسام','All workspaces'))),..._serviceAreas.map((x)=>DropdownMenuItem(value:x,child:Text(_serviceAreaLabel(x))))],onChanged:(v){setState((){_serviceArea=v??'all';_type='all';});})),
        SizedBox(width:250,child:DropdownButtonFormField<String>(initialValue:_type,decoration:InputDecoration(labelText:tr('نوع الخدمة','Service')),items:[DropdownMenuItem(value:'all',child:Text(tr('كل الخدمات','All services'))),...(widget.serviceAreaFilter==null&&_serviceArea=='all'?_types:_FormState.typesForArea(widget.serviceAreaFilter??_serviceArea)).map((x)=>DropdownMenuItem(value:x,child:Text(_typeLabel(x))))],onChanged:(v)=>setState(()=>_type=v??'all'))),
        SizedBox(width:250,child:DropdownButtonFormField<String>(initialValue:_status,decoration:InputDecoration(labelText:tr('الحالة','Status')),items:[DropdownMenuItem(value:'all',child:Text(tr('كل الحالات','All statuses'))),..._statuses.map((x)=>DropdownMenuItem(value:x,child:Text(_statusLabel(x))))],onChanged:(v)=>setState(()=>_status=v??'all')))
      ]),
      const SizedBox(height:12),
      if(rows.isEmpty)Card(child:Padding(padding:const EdgeInsets.all(24),child:Text(tr('لا توجد ملفات مطابقة.','No matching engagements.'))))
      else for(final row in rows)Card(margin:const EdgeInsets.only(bottom:9),child:ListTile(
        leading:CircleAvatar(child:Icon(_icon(row['engagement_type']))),title:Text(row['title'] as String,style:const TextStyle(fontWeight:FontWeight.w800)),
        subtitle:Text([clients[row['client_id']]??'',_serviceAreaLabel(row['service_area']),_typeLabel(row['engagement_type']),_statusLabel(row['status']),tr('المسؤول: ','Assigned: ')+(members[row['assignee_membership_id']]??'—'),if(row['due_date']!=null)tr('الاستحقاق: ','Due: ')+row['due_date'].toString(),if(row['reference_number']!=null)tr('مرجع: ','Ref: ')+row['reference_number'].toString()].join(' • ')),
        trailing:const Icon(Icons.chevron_right),onTap:()=>_details(data,row)))
    ]))));
  });
  IconData _icon(String x)=>switch(x){'tax_audit'||'financial_statement_audit'||'limited_review'||'agreed_upon_procedures'=>Icons.fact_check_outlined,'company_formation'||'corporate_amendment'||'commercial_registration'||'investment_services'||'liquidation'=>Icons.apartment,'tax_registration'=>Icons.app_registration,'appeal'=>Icons.gavel_outlined,'inspection'=>Icons.search,'tax_advisory'=>Icons.support_agent,'bookkeeping'||'financial_statements'||'accounting_advisory'=>Icons.account_balance_outlined,_=>Icons.folder_outlined};
  String _serviceAreaLabel(String x)=>switch(x){'accounting'=>tr('المحاسبة','Accounting'),'audit'=>tr('المراجعة','Audit'),'tax'=>tr('الضرائب','Tax'),'corporate'=>tr('تأسيس وتعديل الشركات','Corporate'),_=>tr('كل الأقسام','All workspaces')};
  static const _serviceAreas=['accounting','audit','tax','corporate'];
  static const _types=['bookkeeping','financial_statements','accounting_advisory','accounting_other','financial_statement_audit','limited_review','agreed_upon_procedures','assurance_other','tax_audit','tax_registration','appeal','inspection','tax_advisory','other','company_formation','corporate_amendment','commercial_registration','investment_services','liquidation','corporate_other'];
  static const _statuses=['new','in_progress','waiting_client','waiting_authority','completed','cancelled'];
}
class _Data{const _Data(this.clients,this.members,this.rows);final List<Map<String,dynamic>> clients,members,rows;}
class _Draft{
  const _Draft(this.client,this.serviceArea,this.type,this.title,this.reference,this.year,this.status,this.start,this.due,this.assignee,this.reviewer,this.scope,this.description,this.notes);
  final String client,serviceArea,type,title,reference,year,status,scope,description,notes;final DateTime start;final DateTime? due;final String? assignee,reviewer;
}
class _Form extends StatefulWidget{
  const _Form({required this.locale,required this.data,required this.initialServiceArea,this.initialClientId,this.row});final String locale,initialServiceArea;final String? initialClientId;final _Data data;final Map<String,dynamic>? row;
  @override State<_Form> createState()=>_FormState();
}
class _FormState extends State<_Form>{
  late final _title=TextEditingController(text:widget.row?['title'] as String? ?? '');
  late final _ref=TextEditingController(text:widget.row?['reference_number'] as String? ?? '');
  late final _year=TextEditingController(text:widget.row?['tax_year'] as String? ?? '');
  late final _scope=TextEditingController(text:widget.row?['scope'] as String? ?? '');
  late final _desc=TextEditingController(text:widget.row?['description'] as String? ?? '');
  late final _notes=TextEditingController(text:widget.row?['notes'] as String? ?? '');
  late String _client;
  late String _serviceArea;
  late String _type;
  late String _status;
  String? _assignee;
  String? _reviewer;
  late DateTime _start;
  DateTime? _due;

  @override
  void initState() {
    super.initState();
    _client = widget.row?['client_id'] as String? ?? widget.initialClientId ?? widget.data.clients.first['id'] as String;
    _serviceArea = widget.row?['service_area'] as String? ?? widget.initialServiceArea;
    _type = widget.row?['engagement_type'] as String? ?? _FormState.typesForArea(_serviceArea).first;
    _status = widget.row?['status'] as String? ?? 'new';
    _assignee = widget.row?['assignee_membership_id'] as String?;
    _reviewer = widget.row?['reviewer_membership_id'] as String?;
    _start = DateTime.tryParse(widget.row?['start_date']?.toString() ?? '') ?? DateTime.now();
    _due = DateTime.tryParse(widget.row?['due_date']?.toString() ?? '');
  }
  bool get ar=>widget.locale=='ar';String tr(String a,String e)=>ar?a:e;
  @override void dispose(){for(final x in [_title,_ref,_year,_scope,_desc,_notes]){x.dispose();}super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(
    title:Text(tr(widget.row==null?'فتح ملف عمل جديد':'تعديل ملف العمل',widget.row==null?'New engagement':'Edit engagement')),
    content:SizedBox(width:600,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(initialValue:_client,decoration:InputDecoration(labelText:tr('العميل','Client')),items:widget.data.clients.map((x)=>DropdownMenuItem(value:x['id'] as String,child:Text(x['display_name'] as String))).toList(),onChanged:(v)=>setState(()=>_client=v??_client)),
      DropdownButtonFormField<String>(initialValue:_serviceArea,decoration:InputDecoration(labelText:tr('القسم','Workspace')),items:_FormState.serviceAreas.map((x)=>DropdownMenuItem(value:x,child:Text(_areaName(x)))).toList(),onChanged:(v){setState((){_serviceArea=v??_serviceArea;_type=_FormState.typesForArea(_serviceArea).first;});}),
      DropdownButtonFormField<String>(initialValue:_type,decoration:InputDecoration(labelText:tr('نوع الخدمة','Service type')),items:_FormState.typesForArea(_serviceArea).map((x)=>DropdownMenuItem(value:x,child:Text(_typeName(x)))).toList(),onChanged:(v)=>setState(()=>_type=v??_type)),
      TextField(controller:_title,decoration:InputDecoration(labelText:tr('اسم ملف العمل *','Engagement title *'))),
      TextField(controller:_ref,decoration:InputDecoration(labelText:tr('رقم الملف / الإخطار / المرجع','File / notice / reference'))),
      TextField(controller:_year,decoration:InputDecoration(labelText:tr('السنة أو الفترة الضريبية','Tax year / period'))),
      DropdownButtonFormField<String>(initialValue:_status,decoration:InputDecoration(labelText:tr('الحالة','Status')),items:_FormState.statuses.map((x)=>DropdownMenuItem(value:x,child:Text(_statusName(x)))).toList(),onChanged:(v)=>setState(()=>_status=v??_status)),
      DropdownButtonFormField<String?>(initialValue:_assignee,decoration:InputDecoration(labelText:tr('المسؤول','Assignee')),items:[DropdownMenuItem<String?>(value:null,child:Text(tr('غير محدد','Unassigned'))),...widget.data.members.map((x)=>DropdownMenuItem<String?>(value:x['membership_id'] as String,child:Text(x['display_name'] as String)))],onChanged:(v)=>setState(()=>_assignee=v)),
      DropdownButtonFormField<String?>(initialValue:_reviewer,decoration:InputDecoration(labelText:tr('المراجع','Reviewer')),items:[DropdownMenuItem<String?>(value:null,child:Text(tr('غير محدد','Unassigned'))),...widget.data.members.map((x)=>DropdownMenuItem<String?>(value:x['membership_id'] as String,child:Text(x['display_name'] as String)))],onChanged:(v)=>setState(()=>_reviewer=v)),
      Wrap(spacing:8,children:[
        OutlinedButton(onPressed:()async{final d=await showDatePicker(context:context,initialDate:_start,firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null)setState(()=>_start=d);},child:Text(tr('البداية: ','Start: ')+_date(_start))),
        OutlinedButton(onPressed:()async{final d=await showDatePicker(context:context,initialDate:_due??_start,firstDate:_start,lastDate:DateTime(2100));if(d!=null)setState(()=>_due=d);},child:Text(_due==null?tr('موعد الاستحقاق','Due date'):tr('الاستحقاق: ','Due: ')+_date(_due!))),
        if(_due!=null)TextButton(onPressed:()=>setState(()=>_due=null),child:Text(tr('مسح','Clear')))
      ]),
      TextField(controller:_scope,minLines:2,maxLines:4,decoration:InputDecoration(labelText:tr('نطاق التكليف / المطلوب','Scope of engagement'))),
      TextField(controller:_desc,minLines:2,maxLines:4,decoration:InputDecoration(labelText:tr('وصف وتفاصيل العمل','Work description'))),
      TextField(controller:_notes,minLines:2,maxLines:4,decoration:InputDecoration(labelText:tr('ملاحظات داخلية','Internal notes')))
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(tr('إلغاء','Cancel'))),FilledButton(onPressed:()=>Navigator.pop(context,_title.text.trim().isEmpty?null:_Draft(_client,_serviceArea,_type,_title.text.trim(),_ref.text.trim(),_year.text.trim(),_status,_start,_due,_assignee,_reviewer,_scope.text.trim(),_desc.text.trim(),_notes.text.trim())),child:Text(tr('حفظ الملف','Save engagement')))]
  );
  String _areaName(String x)=>switch(x){'accounting'=>tr('المحاسبة','Accounting'),'audit'=>tr('المراجعة','Audit'),'tax'=>tr('الضرائب','Tax'),_=>tr('تأسيس وتعديل الشركات','Corporate')};
  String _typeName(String x)=>switch(x){'bookkeeping'=>tr('مسك الدفاتر','Bookkeeping'),'financial_statements'=>tr('إعداد القوائم المالية','Financial statements'),'accounting_advisory'=>tr('استشارات محاسبية','Accounting advisory'),'accounting_other'=>tr('خدمات محاسبية أخرى','Other accounting'),'financial_statement_audit'=>tr('مراجعة قوائم مالية','Financial statement audit'),'limited_review'=>tr('فحص محدود','Limited review'),'agreed_upon_procedures'=>tr('إجراءات متفق عليها','Agreed-upon procedures'),'assurance_other'=>tr('خدمات تأكيد أخرى','Other assurance'),'tax_audit'=>tr('فحص ضريبي','Tax audit'),'company_formation'=>tr('تأسيس شركة','Company formation'),'tax_registration'=>tr('تسجيل ضريبي','Tax registration'),'appeal'=>tr('طعن / تظلم','Appeal / objection'),'inspection'=>tr('حصر / معاينة','Inspection'),'tax_advisory'=>tr('استشارات ضريبية','Tax advisory'),'corporate_amendment'=>tr('تعديل شركة','Corporate amendment'),'commercial_registration'=>tr('سجل تجاري','Commercial registration'),'investment_services'=>tr('خدمات هيئة الاستثمار','Investment services'),'liquidation'=>tr('تصفية شركة','Liquidation'),'corporate_other'=>tr('خدمات شركات أخرى','Other corporate'),_=>tr('أخرى','Other')};
  String _statusName(String x)=>switch(x){'new'=>tr('جديد','New'),'in_progress'=>tr('جاري العمل','In progress'),'waiting_client'=>tr('بانتظار العميل','Waiting for client'),'waiting_authority'=>tr('بانتظار المصلحة','Waiting for authority'),'completed'=>tr('مكتمل','Completed'),_=>tr('ملغي','Cancelled')};
  static const serviceAreas=['accounting','audit','tax','corporate'];
  static List<String> typesForArea(String area)=>switch(area){'accounting'=>['bookkeeping','financial_statements','accounting_advisory','accounting_other'],'audit'=>['financial_statement_audit','limited_review','agreed_upon_procedures','assurance_other'],'corporate'=>['company_formation','corporate_amendment','commercial_registration','investment_services','liquidation','corporate_other'],_=>['tax_audit','tax_registration','appeal','inspection','tax_advisory','other']};
  static const statuses=['new','in_progress','waiting_client','waiting_authority','completed','cancelled'];
}
class _TaskDraft{const _TaskDraft(this.title,this.description,this.assignee,this.reviewer,this.priority,this.due);final String title,description,assignee,priority;final String? reviewer;final DateTime? due;}
class _TaskForm extends StatefulWidget{const _TaskForm({required this.locale,required this.members,required this.defaultAssignee});final String locale;final List<Map<String,dynamic>> members;final String? defaultAssignee;@override State<_TaskForm> createState()=>_TaskFormState();}
class _TaskFormState extends State<_TaskForm>{
  final _title=TextEditingController(),_description=TextEditingController();late String _assignee;String? _reviewer;String _priority='normal';DateTime? _due;
  bool get ar=>widget.locale=='ar';String tr(String a,String e)=>ar?a:e;
  @override void initState(){super.initState();_assignee=widget.members.any((m)=>m['membership_id']==widget.defaultAssignee)?widget.defaultAssignee!:widget.members.first['membership_id'] as String;}
  @override void dispose(){_title.dispose();_description.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:Text(tr('مهمة جديدة لملف العمل','New engagement task')),content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:_title,decoration:InputDecoration(labelText:tr('عنوان المهمة *','Task title *'))),
    TextField(controller:_description,minLines:2,maxLines:4,decoration:InputDecoration(labelText:tr('التفاصيل','Description'))),
    DropdownButtonFormField<String>(initialValue:_assignee,decoration:InputDecoration(labelText:tr('المسؤول','Assignee')),items:widget.members.map((m)=>DropdownMenuItem(value:m['membership_id'] as String,child:Text(m['display_name'] as String))).toList(),onChanged:(v)=>setState(()=>_assignee=v??_assignee)),
    DropdownButtonFormField<String?>(initialValue:_reviewer,decoration:InputDecoration(labelText:tr('المراجع','Reviewer')),items:[DropdownMenuItem<String?>(value:null,child:Text(tr('بدون مراجع','No reviewer'))),...widget.members.where((m)=>m['membership_id']!=_assignee).map((m)=>DropdownMenuItem<String?>(value:m['membership_id'] as String,child:Text(m['display_name'] as String)))],onChanged:(v)=>setState(()=>_reviewer=v)),
    DropdownButtonFormField<String>(initialValue:_priority,decoration:InputDecoration(labelText:tr('الأولوية','Priority')),items:[DropdownMenuItem(value:'low',child:Text(tr('منخفضة','Low'))),DropdownMenuItem(value:'normal',child:Text(tr('عادية','Normal'))),DropdownMenuItem(value:'high',child:Text(tr('عالية','High'))),DropdownMenuItem(value:'urgent',child:Text(tr('عاجلة','Urgent')))],onChanged:(v)=>setState(()=>_priority=v??'normal')),
    OutlinedButton.icon(onPressed:()async{final d=await showDatePicker(context:context,initialDate:_due??DateTime.now(),firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null)setState(()=>_due=d);},icon:const Icon(Icons.event),label:Text(_due==null?tr('تحديد موعد','Set due date'):tr('الموعد: ','Due: ')+_due!.toIso8601String().substring(0,10))),
  ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(tr('إلغاء','Cancel'))),FilledButton(onPressed:()=>Navigator.pop(context,_title.text.trim().isEmpty?null:_TaskDraft(_title.text.trim(),_description.text.trim(),_assignee,_reviewer,_priority,_due)),child:Text(tr('إنشاء المهمة','Create task')))]);
}
String _engagementMimeType(String? extension)=>switch(extension?.toLowerCase()){
  'pdf'=>'application/pdf','png'=>'image/png','jpg'||'jpeg'=>'image/jpeg',
  'xlsx'=>'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','xls'=>'application/vnd.ms-excel',
  'docx'=>'application/vnd.openxmlformats-officedocument.wordprocessingml.document','doc'=>'application/msword',_=>'application/octet-stream'};
class _EventDraft{const _EventDraft(this.type,this.title,this.details,this.date);final String type,title,details;final DateTime date;}
class _EventForm extends StatefulWidget{const _EventForm({required this.locale});final String locale;@override State<_EventForm> createState()=>_EventFormState();}
class _EventFormState extends State<_EventForm>{
  final _title=TextEditingController(),_details=TextEditingController();String _type='update';DateTime _date=DateTime.now();
  bool get ar=>widget.locale=='ar';String tr(String a,String e)=>ar?a:e;
  @override void dispose(){_title.dispose();_details.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:Text(tr('إضافة تحديث للملف','Add update')),content:SizedBox(width:480,child:Column(mainAxisSize:MainAxisSize.min,children:[
    DropdownButtonFormField<String>(initialValue:_type,decoration:InputDecoration(labelText:tr('نوع الإجراء','Event type')),items:[
      DropdownMenuItem(value:'update',child:Text(tr('تحديث عام','General update'))),DropdownMenuItem(value:'document_received',child:Text(tr('استلام مستندات','Documents received'))),
      DropdownMenuItem(value:'meeting',child:Text(tr('اجتماع / حضور','Meeting / attendance'))),DropdownMenuItem(value:'submission',child:Text(tr('تقديم / إرسال','Submission'))),
      DropdownMenuItem(value:'decision',child:Text(tr('قرار / نتيجة','Decision'))),DropdownMenuItem(value:'other',child:Text(tr('أخرى','Other')))],onChanged:(v)=>setState(()=>_type=v??_type)),
    TextField(controller:_title,decoration:InputDecoration(labelText:tr('عنوان التحديث *','Update title *'))),
    TextField(controller:_details,minLines:2,maxLines:4,decoration:InputDecoration(labelText:tr('التفاصيل','Details'))),
    OutlinedButton(onPressed:()async{final d=await showDatePicker(context:context,initialDate:_date,firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null)setState(()=>_date=d);},child:Text(_date.toIso8601String().substring(0,10)))
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(tr('إلغاء','Cancel'))),FilledButton(onPressed:()=>Navigator.pop(context,_title.text.trim().isEmpty?null:_EventDraft(_type,_title.text.trim(),_details.text.trim(),_date)),child:Text(tr('حفظ التحديث','Save update')))]);
}
String? _nil(String x)=>x.trim().isEmpty?null:x.trim();
String _date(DateTime x)=>x.toIso8601String().substring(0,10);
