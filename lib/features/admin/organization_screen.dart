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
    final name = await label(y == null ? 'Schuljahr anlegen' : 'Schuljahr bearbeiten', y?['name'] as String? ?? '');
    if (name != null && mounted) await save('sb_admin_year', {'target':y?['id'],'school':s['id'],'label':name});
  }
  Future<void> group(Map s,List<Map> years,Map y,[Map? c]) async {
    String name = c?['name'] as String? ?? '';
    String kind = c?['kind'] as String? ?? 'class';
    String yearId = y['id'] as String;
    bool archived = c?['archived'] == true;
    final result = await showDialog<Map<String,dynamic>>(context: context,builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(title: Text(c == null ? 'Klasse / Gruppe anlegen' : 'Klasse bearbeiten / übernehmen'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,children:[
      TextFormField(initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Name')),
      DropdownButton<String>(isExpanded:true,value:yearId,items:years.map((a)=>DropdownMenuItem<String>(value:a['id'] as String,child:Text(a['name'] as String))).toList(),onChanged:(v)=>update(()=>yearId=v!)),
      DropdownButton<String>(isExpanded:true,value:kind,items:const [DropdownMenuItem(value:'class',child:Text('Schulklasse')),DropdownMenuItem(value:'group',child:Text('Unterrichtsgruppe'))],onChanged:(v)=>update(()=>kind=v!)),
      if(c!=null) SwitchListTile(title:const Text('Archiviert'),value:archived,onChanged:(v)=>update(()=>archived=v)),
      if(c!=null) const Text('Beim Wechsel des Schuljahres bleibt die Klassen-ID erhalten.'),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Abbrechen')),FilledButton(onPressed:(){if(name.trim().isNotEmpty) Navigator.pop(ctx, <String,dynamic>{'target':c?['id'],'school':s['id'],'school_year':yearId,'label':name.trim(),'category':kind,'inactive':archived});},child:const Text('Speichern'))])));
    if(result!=null && mounted) await save('sb_admin_class',result);
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar:AppBar(title:const Text('Schulen & Klassen'),actions:[IconButton(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh))]),body:FutureBuilder<dynamic>(future:data,builder:(context,snapshot){
    if(snapshot.hasError) return Center(child:TextButton(onPressed:refresh,child:const Text('Organisation nicht verfügbar – erneut versuchen')));
    if(!snapshot.hasData) return const Center(child:CircularProgressIndicator());
    final org=snapshot.data as Map;
    final schools=(org['schools'] as List).cast<Map>();
    final years=(org['years'] as List).cast<Map>();
    final classes=(org['classes'] as List).cast<Map>();
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:850),child:ListView(padding:const EdgeInsets.all(20),children:[
      Text('Deine Schulorganisation',style:Theme.of(context).textTheme.headlineSmall),
      const Text('Schulen, Schuljahre und Lerngruppen an einem Ort.'),
      const SizedBox(height:16),FilledButton.icon(onPressed:busy?null:()=>school(),icon:const Icon(Icons.add),label:const Text('Schule anlegen')),
      if(busy) const LinearProgressIndicator(),
      if(schools.isEmpty) const Padding(padding:EdgeInsets.all(24),child:Text('Lege deine erste Schule an.')),
      for(final s in schools) Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        ListTile(leading:const Icon(Icons.school),title:Text(s['name'] as String),trailing:IconButton(tooltip:'Schule bearbeiten',onPressed:busy?null:()=>school(s),icon:const Icon(Icons.edit))),
        OutlinedButton.icon(onPressed:busy?null:()=>year(s),icon:const Icon(Icons.add),label:const Text('Schuljahr anlegen')),
        for(final y in years.where((y)=>y['school_id']==s['id'])) ExpansionTile(key:ValueKey(y['id']),initiallyExpanded:true,title:Text(y['name'] as String),children:[
          Wrap(spacing:8,children:[TextButton(onPressed:busy?null:()=>year(s,y),child:const Text('Schuljahr bearbeiten')),TextButton(onPressed:busy?null:()=>group(s,years.where((a)=>a['school_id']==s['id']).toList(),y),child:const Text('+ Klasse / Gruppe'))]),
          for(final c in classes.where((c)=>c['year_id']==y['id'])) ListTile(leading:Icon(c['archived']==true?Icons.archive:Icons.group),title:Text(c['name'] as String),subtitle:Text('${c['kind']=='class'?'Schulklasse':'Unterrichtsgruppe'}${c['archived']==true?' · Archiviert':''}'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>MembershipScreen(client:widget.client,group:c))),trailing:IconButton(tooltip:'Bearbeiten / übernehmen',onPressed:busy?null:()=>group(s,years.where((a)=>a['school_id']==s['id']).toList(),y,c),icon:const Icon(Icons.edit))),
        ]),
      ]))),
    ])));
  }));
}
