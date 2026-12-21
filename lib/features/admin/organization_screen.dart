import '../curriculum/curriculum.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'membership_screen.dart';

class OrganizationScreen extends StatefulWidget {
  const OrganizationScreen({super.key, required this.client});
  final SupabaseClient client;
  @override
  State<OrganizationScreen> createState() => _OrganizationScreenState();
}
class _OrganizationScreenState extends State<OrganizationScreen> {
  late Future<dynamic> data = widget.client.rpc('sb_admin_org');
  bool busy = false;
  bool showArchivedYears = false;
  String? schoolId, yearId;
  void refresh() => setState(() => data = widget.client.rpc('sb_admin_org'));
  Future<void> save(String rpc, Map<String,dynamic> params) async {
    if (busy) return;
    setState(() => busy = true);
    try { await widget.client.rpc(rpc, params: params); if (mounted) refresh(); }
    catch(e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Speichern fehlgeschlagen: $e'))); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<String?> label(String title, String initial) async {
    String value = initial;
    return showDialog<String>(context: context, builder: (ctx) => AlertDialog(title: Text(title), content: TextFormField(initialValue: initial, autofocus: true, onChanged: (v) => value = v, decoration: const InputDecoration(labelText: 'Name')), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')), FilledButton(onPressed: () { if(value.trim().isNotEmpty) Navigator.pop(ctx,value.trim()); }, child: const Text('Speichern'))]));
  }
  Future<void> school([Map? s]) async {
    final name = await label(s == null ? 'Schule anlegen' : 'Schule bearbeiten', s?['name'] as String? ?? '');
    if (name != null && mounted) await save('sb_admin_school', {'target':s?['id'],'label':name});
  }
  Future<void> year(Map s,[Map? y]) async {
    if (y == null) {
      final name = await label('Schuljahr anlegen', '');
      if (name != null && mounted) await save('sb_admin_year', {'target':null,'school':s['id'],'label':name});
      return;
    }
    String name = y['name'] as String;
    final archived = y['archived'] == true;
    final action = await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Schuljahr bearbeiten'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        const SizedBox(height:12),
        TextFormField(initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Name')),
        const SizedBox(height:20),
        OutlinedButton.icon(onPressed:()=>Navigator.pop(ctx,archived?'restore':'remove'),icon:Icon(archived?Icons.restore:Icons.delete_outline,color:archived?null:Theme.of(ctx).colorScheme.error),label:Text(archived?'Schuljahr reaktivieren':'Schuljahr löschen / archivieren')),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Abbrechen')),FilledButton(onPressed:(){if(name.trim().isNotEmpty) Navigator.pop(ctx,'save');},child:const Text('Speichern'))]));
    if (!mounted || action == null) return;
    if (action == 'save') {
      await save('sb_admin_year',{'target':y['id'],'school':s['id'],'label':name.trim()});
    } else if (action == 'restore') {
      await save('sb_admin_year_lifecycle',{'target':y['id'],'operation':'restore'});
    } else {
      final confirmed = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Schuljahr entfernen?'),content:Text('„${y['name']}“ wird endgültig gelöscht, wenn es unbenutzt ist. Andernfalls wird es archiviert. Bestehende Klassen und Mitschriften bleiben erhalten.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Abbrechen')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Entfernen'))]));
      if (confirmed == true && mounted) await save('sb_admin_year_lifecycle',{'target':y['id'],'operation':'remove'});
    }
  }
  Future<void> group(Map s,List<Map> years,Map y,[Map? c]) async {
    String name = c?['name'] as String? ?? '';
    String kind = c?['kind'] as String? ?? 'class';
    String yearId = y['id'] as String;
    bool archived = c?['archived'] == true;
    final result = await showDialog<Map<String,dynamic>>(context: context,builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(title: Text(c == null ? 'Klasse / Gruppe anlegen' : 'Klasse bearbeiten / übernehmen'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,children:[
      TextFormField(initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Name')),
      DropdownButton<String>(isExpanded:true,value:yearId,items:years.where((a)=>a['archived']!=true || a['id']==y['id']).map((a)=>DropdownMenuItem<String>(value:a['id'] as String,child:Text(a['name'] as String))).toList(),onChanged:(v)=>update(()=>yearId=v!)),
      DropdownButton<String>(isExpanded:true,value:kind,items:const [DropdownMenuItem(value:'class',child:Text('Schulklasse')),DropdownMenuItem(value:'group',child:Text('Unterrichtsgruppe'))],onChanged:(v)=>update(()=>kind=v!)),
      if(c!=null) SwitchListTile(title:const Text('Archiviert'),value:archived,onChanged:(v)=>update(()=>archived=v)),
      if(c!=null) const Text('Beim Wechsel des Schuljahres bleibt die Klassen-ID erhalten.'),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Abbrechen')),FilledButton(onPressed:(){if(name.trim().isNotEmpty) Navigator.pop(ctx, <String,dynamic>{'target':c?['id'],'school':s['id'],'school_year':yearId,'label':name.trim(),'category':kind,'inactive':archived});},child:const Text('Speichern'))])));
    if(result!=null && mounted) await save('sb_admin_class',result);
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar:AppBar(leading:IconButton(icon:const Icon(Icons.arrow_back),tooltip:'Zurück',onPressed:(){if(yearId!=null){setState(()=>yearId=null);}else if(schoolId!=null){setState(()=>schoolId=null);}else{Navigator.pop(context);}}),title:const Text('Schulen & Klassen'),actions:[IconButton(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh))]),body:FutureBuilder<dynamic>(future:data,builder:(context,snapshot){
    if(snapshot.hasError) return Center(child:TextButton(onPressed:refresh,child:const Text('Organisation nicht verfügbar – erneut versuchen')));
    if(!snapshot.hasData) return const Center(child:CircularProgressIndicator());
    final org=snapshot.data as Map;
    final schools=(org['schools'] as List).cast<Map>();
    final years=(org['years'] as List).cast<Map>();
    final classes=(org['classes'] as List).cast<Map>();
    final selectedSchools=schools.where((s)=>s['id']==schoolId).toList();
    final selectedSchool=selectedSchools.isEmpty?null:selectedSchools.first;
    final schoolYears=years.where((y)=>y['school_id']==schoolId).toList();
    final selectedYears=schoolYears.where((y)=>y['id']==yearId).toList();
    final selectedYear=selectedYears.isEmpty?null:selectedYears.first;
    Widget tile(String title,String detail,IconData icon,VoidCallback tap,VoidCallback edit) => Card(child: InkWell(onTap:tap,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(icon,size:30,color:Theme.of(context).colorScheme.primary),const Spacer(),IconButton(onPressed:busy?null:edit,icon:const Icon(Icons.edit_outlined))]),const Spacer(),Text(title,maxLines:2,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.titleMedium),Text(detail,maxLines:2,overflow:TextOverflow.ellipsis)]))));
    final tiles=<Widget>[
      if(selectedSchool==null) for(final s in schools) tile('${s['name']}', '${years.where((y)=>y['school_id']==s['id']).length} Schuljahre', Icons.school, ()=>setState((){schoolId=s['id'] as String;yearId=null;}), ()=>school(s)),
      if(selectedSchool!=null && selectedYear==null) for(final y in schoolYears.where((y)=>showArchivedYears || y['archived']!=true)) tile('${y['name']}', '${y['archived']==true?'Archiviert · ':''}${classes.where((c)=>c['year_id']==y['id']).length} Klassen / Gruppen', Icons.calendar_today, ()=>setState(()=>yearId=y['id'] as String), ()=>year(selectedSchool,y)),
      if(selectedSchool!=null && selectedYear!=null) for(final c in classes.where((c)=>c['year_id']==yearId)) tile('${c['name']}', c['archived']==true?'Archiviert':c['kind']=='class'?'Schulklasse':'Unterrichtsgruppe', Icons.groups, ()=>Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>MembershipScreen(client:widget.client,group:{...c,'school_name':selectedSchool['name'],'year_name':selectedYear['name']}))), ()=>group(selectedSchool,schoolYears,selectedYear,c)),
    ];
    return ListView(children:[
      Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(selectedSchool!=null) OutlinedButton.icon(onPressed:()=>setState((){if(selectedYear!=null){yearId=null;}else{schoolId=null;yearId=null;}}),icon:const Icon(Icons.arrow_back),label:Text(selectedYear!=null?'Schuljahre':'Alle Schulen')),
        if(selectedSchool!=null) const SizedBox(height:16),
        Text(selectedSchool==null?'Schulen':selectedYear==null?'${selectedSchool['name']}':'${selectedSchool['name']} · ${selectedYear['name']}',style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:12),
        if(selectedSchool==null || (selectedYear!=null && selectedYear['archived']!=true)) FilledButton.icon(onPressed:busy?null:()=>selectedSchool==null?school():selectedYear==null?year(selectedSchool):group(selectedSchool,schoolYears,selectedYear),icon:const Icon(Icons.add),label:Text(selectedSchool==null?'Neue Schule':selectedYear==null?'Neues Schuljahr':'Neue Klasse / Gruppe')),
        if(selectedSchool!=null && selectedYear==null) ...[
          const SizedBox(height:16),
          Text('Unterrichtsorganisation',style:Theme.of(context).textTheme.titleMedium),
          const SizedBox(height:8),
          Card(child:ListTile(leading:const Icon(Icons.book),title:const Text('Fächer der Schule'),subtitle:const Text('Fachnamen, Farben und Symbole'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>CurriculumScreen(client:widget.client,group:selectedSchool,schoolOnly:true))))),
          Card(child:ListTile(leading:const Icon(Icons.event_busy),title:const Text('Schulfreie Tage'),subtitle:const Text('Ferien und Feiertage'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>HolidaysScreen(client:widget.client,school:selectedSchool))))),
          Card(child:ListTile(leading:const Icon(Icons.settings),title:const Text('Schuldaten bearbeiten'),trailing:const Icon(Icons.chevron_right),onTap:busy?null:()=>school(selectedSchool))),
          const SizedBox(height:12),
          Text('Schuljahre und Klassen',style:Theme.of(context).textTheme.titleMedium),
          SwitchListTile(title:const Text('Archivierte Schuljahre anzeigen'),value:showArchivedYears,onChanged:(v)=>setState(()=>showArchivedYears=v)),
        ],
        if(busy) const LinearProgressIndicator(),
      ])),
      GridView.extent(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),maxCrossAxisExtent:260,mainAxisExtent:160,padding:const EdgeInsets.all(12),crossAxisSpacing:8,mainAxisSpacing:8,children:tiles),
      if(selectedSchool!=null && selectedYear==null) Padding(padding:const EdgeInsets.all(12),child:OutlinedButton.icon(onPressed:busy?null:()=>year(selectedSchool),icon:const Icon(Icons.add),label:const Text('Neues Schuljahr'))),
    ]);
  }));
}
