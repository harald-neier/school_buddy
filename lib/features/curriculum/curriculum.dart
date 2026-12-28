import 'notebook_types_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const weekdays = ['Montag','Dienstag','Mittwoch','Donnerstag','Freitag'];
String isoDay(DateTime d) => '${d.year.toString().padLeft(4,'0')}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
String displayDay(DateTime d) => '${d.day.toString().padLeft(2,'0')}.${d.month.toString().padLeft(2,'0')}.${d.year}';
int isoWeek(DateTime d) {
 final thursday=DateTime.utc(d.year,d.month,d.day+4-d.weekday);
 return (thursday.difference(DateTime.utc(thursday.year,1,1)).inDays ~/ 7)+1;
}
DateTime dayOnly(DateTime d) => DateTime(d.year,d.month,d.day);
Color subjectColor(Map s) => Color(0xff000000 | (int.tryParse('${s['color']}'.replaceFirst('#',''),radix:16) ?? 0x2563eb));
const symbolGroups = <String,List<String>>{
  'Sprachen und Literatur': ['book', 'language', 'library', 'writing', 'chat', 'news', 'reading', 'letters'],
  'Mathematik und Naturwissenschaften': ['math', 'science', 'functions', 'geometry', 'ruler', 'biology', 'leaf', 'physics', 'water', 'light'],
  'Geografie und Geschichte': ['world', 'history', 'map', 'mountain', 'museum', 'castle', 'compass', 'flag'],
  'Kunst und Musik': ['art', 'music', 'brush', 'headphones', 'piano', 'theater', 'camera', 'movie'],
  'Technik und Informatik': ['computer', 'code', 'chip', 'tools', 'engineering', 'robot', 'keyboard', 'network'],
  'Sport und Allgemeines': ['sport', 'fitness', 'bike', 'run', 'trophy', 'heart', 'people', 'law', 'school', 'star', 'food', 'health', 'religion', 'basketball'],
};
const symbols = <String,IconData>{
  'book': Icons.book,
  'language': Icons.translate,
  'library': Icons.local_library,
  'writing': Icons.edit,
  'chat': Icons.chat,
  'news': Icons.article,
  'reading': Icons.menu_book,
  'letters': Icons.text_fields,
  'math': Icons.calculate,
  'science': Icons.science,
  'functions': Icons.functions,
  'geometry': Icons.architecture,
  'ruler': Icons.straighten,
  'biology': Icons.biotech,
  'leaf': Icons.eco,
  'physics': Icons.bolt,
  'water': Icons.water_drop,
  'light': Icons.lightbulb,
  'world': Icons.public,
  'history': Icons.history,
  'map': Icons.map,
  'mountain': Icons.terrain,
  'museum': Icons.museum,
  'castle': Icons.castle,
  'compass': Icons.explore,
  'flag': Icons.flag,
  'art': Icons.palette,
  'music': Icons.music_note,
  'brush': Icons.brush,
  'headphones': Icons.headphones,
  'piano': Icons.piano,
  'theater': Icons.theater_comedy,
  'camera': Icons.camera_alt,
  'movie': Icons.movie,
  'computer': Icons.computer,
  'code': Icons.code,
  'chip': Icons.memory,
  'tools': Icons.build,
  'engineering': Icons.engineering,
  'robot': Icons.smart_toy,
  'keyboard': Icons.keyboard,
  'network': Icons.lan,
  'sport': Icons.sports_soccer,
  'fitness': Icons.fitness_center,
  'bike': Icons.directions_bike,
  'run': Icons.directions_run,
  'trophy': Icons.emoji_events,
  'heart': Icons.favorite,
  'people': Icons.groups,
  'law': Icons.balance,
  'school': Icons.school,
  'star': Icons.star,
  'food': Icons.restaurant,
  'health': Icons.medical_services,
  'religion': Icons.church,
  'basketball': Icons.sports_basketball,
};
String weekdayName(DateTime d) => const ['Montag','Dienstag','Mittwoch','Donnerstag','Freitag','Samstag','Sonntag'][d.weekday-1];
class CurriculumScreen extends StatefulWidget {
 const CurriculumScreen({super.key,required this.client,required this.group,this.schoolOnly=false});
 final SupabaseClient client; final Map group; final bool schoolOnly;
 @override State<CurriculumScreen> createState()=>_CurriculumState();
}
class _CurriculumState extends State<CurriculumScreen>{
 late Future<dynamic> data=load(); bool busy=false; bool showArchived=false;
 Future<dynamic> load()=>widget.client.rpc(widget.schoolOnly?'sb_admin_school_subjects':'sb_admin_curriculum',params:{'target':widget.group['id']});
 Future<void> save(String rpc,Map<String,dynamic> args) async {if(busy)return;setState(()=>busy=true);try{await widget.client.rpc(rpc,params:args);if(mounted)setState(()=>data=load());}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Speichern fehlgeschlagen: $e')));}finally{if(mounted)setState(()=>busy=false);}}
 Future<void> openTypes(Map s) async {
   if (!mounted || busy) return;
   await Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>NotebookTypesScreen(client:widget.client,group:widget.group,subject:s)));
 }
 Future<void> editSubject([Map? s]) async {
 String name='${s?['name']??''}', color='${s?['color']??'#2563eb'}', symbol='${s?['symbol']??'book'}';
 final result=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
  title:Text(s==null?'Fach anlegen':'Fach bearbeiten'),
  content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Fachname'),const SizedBox(height:8),TextFormField(initialValue:name,onChanged:(v)=>update(()=>name=v),decoration:const InputDecoration(hintText:'Fachname')),
    const SizedBox(height:16),const Text('Farbe'),const SizedBox(height:8),
    Wrap(spacing:8,runSpacing:8,children:[for(final c in ['#ffcdd2', '#ef5350', '#d32f2f', '#8e2430', '#f8bbd0', '#ec407a', '#c2185b', '#880e4f', '#e1bee7', '#ab47bc', '#7b1fa2', '#4a148c', '#d1c4e9', '#7e57c2', '#512da8', '#311b92', '#bbdefb', '#42a5f5', '#1976d2', '#0d47a1', '#b2ebf2', '#26c6da', '#0097a7', '#006064', '#b2dfdb', '#26a69a', '#00796b', '#004d40', '#c8e6c9', '#66bb6a', '#388e3c', '#1b5e20', '#dcedc8', '#9ccc65', '#689f38', '#33691e', '#fff9c4', '#ffee58', '#fbc02d', '#f57f17', '#ffe0b2', '#ffa726', '#ef6c00', '#bf360c', '#d7ccc8', '#8d6e63', '#607d8b', '#37474f']) ChoiceChip(label:Icon(Icons.circle,color:subjectColor({'color':c})),selected:color==c,onSelected:(_)=>update(()=>color=c))]),
    const SizedBox(height:8), OutlinedButton(onPressed: () async { final chosen = await pickSubjectColor(ctx,color); if(chosen != null) update(()=>color=chosen); }, child: const Text('Individuelle Farbe')),
    Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color:subjectColor({'color':color}),borderRadius:BorderRadius.circular(8)), child: Row(children:[Icon(symbols[symbol],color:contrastColor(color)),const SizedBox(width:8),Expanded(child:Text(name.isEmpty?'Fachvorschau':name,style:TextStyle(color:contrastColor(color))))])),
    const SizedBox(height:16),const Text('Symbol'),const SizedBox(height:8),
    for(final group in symbolGroups.entries) ...[const SizedBox(height:12),Text(group.key),const SizedBox(height:6),Wrap(spacing:6,runSpacing:6,children:[for(final key in group.value) ChoiceChip(label:Icon(symbols[key],color:subjectColor({'color':color})),selected:symbol==key,onSelected:(_)=>update(()=>symbol=key))])],
    if(s!=null && !widget.schoolOnly && s['archived']!=true && widget.group['archived']!=true)
      OutlinedButton.icon(onPressed:()=>Navigator.pop(ctx,'types'),icon:const Icon(Icons.menu_book),label:const Text('Hefttypen verwalten')),
    if(s!=null)...[const Divider(),TextButton.icon(onPressed:()=>Navigator.pop(ctx,s['archived']==true?'restore':'remove'),icon:Icon(s['archived']==true?Icons.restore:Icons.delete_outline),label:Text(s['archived']==true?'Fach reaktivieren':'Fach löschen / archivieren'),style:TextButton.styleFrom(foregroundColor:s['archived']==true?null:Theme.of(ctx).colorScheme.error))],
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Abbrechen')),FilledButton(onPressed:name.trim().isEmpty?null:()=>Navigator.pop(ctx,'save'),child:const Text('Speichern'))],
 )));
 if(result=='types' && s!=null && mounted) {
   await openTypes(s);
   return;
 }
 if(result=='save'&&mounted)await save('sb_admin_subject',{'school':widget.schoolOnly?widget.group['id']:widget.group['school_id'],'target':s?['id'],'label':name.trim(),'shade':color,'icon_name':symbol});
 if(s!=null && mounted && (result=='remove'||result=='restore')) {
 final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(result=='restore'?'Fach reaktivieren?':'Fach entfernen?'),content:Text(result=='restore'?'Das Fach steht wieder für neue Wochenpläne zur Verfügung.':'Bereits verwendete Fächer werden archiviert. Bestehende Mitschriften bleiben erhalten.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Abbrechen')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Bestätigen'))]))==true;
 if(ok && mounted) await save('sb_admin_subject_lifecycle',{'target':s['id'],'operation':result});
 }
 }
 Future<void> editPlan(List<Map> subjects,List<Map> plans,{Map? template,bool editing=false}) async {
 if(!editing) subjects=subjects.where((s)=>s['archived']!=true).toList();
 final available=subjects.where((s)=>s['archived']!=true).map((s)=>'${s['id']}').toSet();
 Map? latest=template??(plans.isEmpty?null:plans.first);
 final assigned=<String,bool>{for(final a in (latest?['subjects'] as List? ?? [])) '${a['id']}':a['notes']==true};
 final days=List.generate(5,(i)=> <String>{if(latest!=null) for(final x in (latest!['days'] as List)[i]) '$x'});
 void prune(){if(!editing){assigned.removeWhere((id,_)=>!available.contains(id));for(final d in days){d.removeWhere((id)=>!available.contains(id));}}}
 prune();
 final today=dayOnly(DateTime.now());
 bool useTemplate=latest!=null;
 final sourceDate=latest==null?null:DateTime.parse('${latest['valid_from']}');
 DateTime start=editing?DateTime.parse('${latest!['valid_from']}'):today;
 if(!editing){if(sourceDate!=null&&!sourceDate.isBefore(today)){start=DateTime(sourceDate.year,sourceDate.month,sourceDate.day+1);}while(plans.any((p)=>p['valid_from']==isoDay(start))){start=DateTime(start.year,start.month,start.day+1);}}
 String? dateError(){
 if(editing)return null;
 if(start.isBefore(today))return 'Das Gültigkeitsdatum darf nicht in der Vergangenheit liegen.';
 if(plans.any((p)=>p['valid_from']==isoDay(start)))return 'Für dieses Datum existiert bereits ein Wochenplan. Bitte wähle ein anderes Gültigkeitsdatum.';
 return null;
 }
 final result=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(title:Text(editing?'Wochenplan bearbeiten':'Neuer Wochenplan'),content:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[TextButton.icon(onPressed:editing?null:()async{final d=await showDatePicker(context:ctx,initialDate:start,firstDate:today,lastDate:DateTime(2100));if(d!=null)update(()=>start=d);},icon:const Icon(Icons.calendar_today),label:Text('Gültig ab ${displayDay(start)}')),if(dateError()!=null)Padding(padding:const EdgeInsets.only(top:4,bottom:8),child:Text(dateError()!,style:TextStyle(color:Theme.of(ctx).colorScheme.error))),if(!editing&&plans.isNotEmpty)...[
 const SizedBox(height:12),
 DropdownButton<String>(isExpanded:true,value: useTemplate ? (latest?['valid_from'] as String?) : null,hint:Text(useTemplate?'Vorlage auswählen':'Keine Vorlage'),items:[for(final p in plans) DropdownMenuItem<String>(value:p['valid_from'] as String,child:Text('Plan ab ${displayDay(DateTime.parse(p['valid_from']))}'))],onChanged:!useTemplate?null:(v)=>update((){latest=plans.firstWhere((p)=>p['valid_from']==v);final source=DateTime.parse(v!);start=source.isBefore(today)?today:DateTime(source.year,source.month,source.day+1);while(plans.any((p)=>p['valid_from']==isoDay(start))){start=DateTime(start.year,start.month,start.day+1);}if(useTemplate){assigned.clear();assigned.addAll({for(final a in latest!['subjects'] as List) '${a['id']}':a['notes']==true});for(var i=0;i<5;i++){days[i].clear();days[i].addAll((latest!['days'][i] as List).map((x)=>'$x'));}prune();}})),
 SwitchListTile(title:const Text('Bestehenden Wochenplan übernehmen'),subtitle:const Text('Aus: mit leerem Wochenplan beginnen'),value:useTemplate,onChanged:(v)=>update((){useTemplate=v;assigned.clear();for(final d in days)d.clear();if(v&&latest!=null){assigned.addAll({for(final a in latest!['subjects'] as List) '${a['id']}':a['notes']==true});for(var i=0;i<5;i++)days[i].addAll((latest!['days'][i] as List).map((x)=>'$x'));}})),
 ],const SizedBox(height:16),
 const Row(children:[Expanded(child:Text('Fach')),SizedBox(width:96,child:Text('Mitschrift erwartet',textAlign:TextAlign.center))]),
 const Divider(),
 for(final s in subjects)
 Row(children:[
   Expanded(child:Row(children:[
     Checkbox(value:assigned.containsKey('${s['id']}'),onChanged:(v)=>update((){final id='${s['id']}';if(v==true){assigned[id]=true;}else{assigned.remove(id);for(final d in days){d.remove(id);}}})),
     Expanded(child:Text('${s['name']}')),
   ])),
   SizedBox(width:96,child:Center(child:Checkbox(value:assigned['${s['id']}']??false,onChanged:assigned.containsKey('${s['id']}')?(v)=>update(()=>assigned['${s['id']}']=v==true):null))),
 ]),for(var i=0;i<5;i++)...[const Divider(),Text(weekdays[i],style:Theme.of(ctx).textTheme.titleMedium),Wrap(spacing:8,runSpacing:4,children:[for(final s in subjects.where((s)=>assigned.containsKey(s['id']))) FilterChip(label:Text('${s['name']}'),selected:days[i].contains(s['id']),onSelected:(v)=>update((){if(v){days[i].add('${s['id']}');}else{days[i].remove(s['id']);}}))])]])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Abbrechen')),FilledButton(onPressed:dateError()!=null?null:()=>Navigator.pop(ctx,true),child:const Text('Speichern'))])));
 if(result==true&&mounted)await save('sb_admin_week_change',{'target':widget.group['id'],'school_year':widget.group['year_id'],'start_day':isoDay(start),'assignment':[for(final a in assigned.entries){'id':a.key,'notes':a.value}],'schedule':days.map((d)=>d.toList()).toList(),'operation':editing?'edit':'create'});
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(leading:IconButton(icon:const Icon(Icons.arrow_back),tooltip:'Zurück',onPressed:()=>Navigator.pop(context)),title:Text('${widget.group['name']} – ${widget.schoolOnly?'Fächer':'Fächer & Wochenplan'}')),body:FutureBuilder<dynamic>(future:data,builder:(context,s){if(s.hasError)return Center(child:TextButton(onPressed:()=>setState(()=>data=load()),child:const Text('Erneut versuchen')));if(!s.hasData)return const Center(child:CircularProgressIndicator());final subjects=(s.data['subjects'] as List).cast<Map>();final plans=(s.data['plans'] as List).cast<Map>();return ListView(padding:const EdgeInsets.all(16),children:[if(busy)const LinearProgressIndicator(),Text('Fächer der Schule',style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:12),FilledButton.icon(onPressed:busy?null:()=>editSubject(),icon:const Icon(Icons.add),label:const Text('Neues Fach')),SwitchListTile(title:const Text('Archivierte Fächer anzeigen'),value:showArchived,onChanged:(v)=>setState(()=>showArchived=v)),for(final a in subjects.where((a)=>showArchived||a['archived']!=true))Card(child:ListTile(leading:Icon(symbols[a['symbol']]??Icons.book,color:subjectColor(a)),title:Text('${a['name']}'),subtitle:a['archived']==true?const Text('Archiviert'):null,onTap:busy?null:()=>editSubject(a),trailing:!widget.schoolOnly&&a['archived']!=true&&widget.group['archived']!=true
 ? IconButton(tooltip:'Hefttypen verwalten',onPressed:busy?null:()=>openTypes(a),icon:const Icon(Icons.menu_book))
 : const Icon(Icons.chevron_right))),if(!widget.schoolOnly)...[const SizedBox(height:24),Text('Wochenpläne der Klasse',style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:12),FilledButton.icon(onPressed:busy||!subjects.any((s)=>s['archived']!=true)||widget.group['archived']==true?null:()=>editPlan(subjects,plans),icon:const Icon(Icons.add),label:const Text('Neuer Wochenplan')),for(final p in plans)Card(child:ExpansionTile(title:Text('Gültig ab ${displayDay(DateTime.parse(p['valid_from']))}'),children:[Wrap(spacing:8,children:[if(!DateTime.parse('${p['valid_from']}').isBefore(dayOnly(DateTime.now())))...[TextButton(onPressed:busy?null:()=>editPlan(subjects,plans,template:p,editing:true),child:const Text('Bearbeiten')),TextButton(onPressed:busy?null:()async{if(await confirmDelete(context,'Wochenplan löschen?')&&mounted)await save('sb_admin_week_change',{'target':widget.group['id'],'school_year':widget.group['year_id'],'start_day':p['valid_from'],'assignment':[],'schedule':[],'operation':'delete'});},child:const Text('Löschen'))]]),for(var i=0;i<5;i++)ListTile(title:Text(weekdays[i]),subtitle:Text(subjects.where((a)=>(p['days'][i] as List).contains(a['id'])).map((a)=>a['name']).join(', ')))]))]]); }));
}
class HolidaysScreen extends StatefulWidget{const HolidaysScreen({super.key,required this.client,required this.school});final SupabaseClient client;final Map school;@override State<HolidaysScreen> createState()=>_HolidaysState();}
class _HolidaysState extends State<HolidaysScreen>{late Future<dynamic> data=load();bool busy=false;Future<dynamic> load()=>widget.client.rpc('sb_admin_holidays',params:{'school':widget.school['id']});
Future<void> save(String start,String end,String label,bool remove)async{if(busy)return;setState(()=>busy=true);try{await widget.client.rpc('sb_admin_holiday',params:{'school':widget.school['id'],'start_day':start,'end_day':end,'label':label,'remove_day':remove});if(mounted)setState(()=>data=load());}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState(()=>busy=false);}}
Future<void> add([Map? old])async{
 final range=await showDateRangePicker(context:context,firstDate:DateTime(2020),lastDate:DateTime(2100),initialDateRange:old==null?null:DateTimeRange(start:DateTime.parse(old['start']),end:DateTime.parse(old['end'])));
 if(range==null||!mounted)return;String label=old?['label']??'';
 final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Schulfreie Tage'),content:TextFormField(initialValue:label,onChanged:(v)=>label=v,decoration:const InputDecoration(labelText:'Bezeichnung')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Abbrechen')),FilledButton(onPressed:(){if(label.trim().isNotEmpty)Navigator.pop(ctx,true);},child:const Text('Speichern'))]));
 if(ok!=true||!mounted)return;
 if(old==null){await save(isoDay(range.start),isoDay(range.end),label,false);return;}
 setState(()=>busy=true);try{await widget.client.rpc('sb_admin_holiday_edit',params:{'school':widget.school['id'],'old_start':old['start'],'old_end':old['end'],'old_label':old['label'],'start_day':isoDay(range.start),'end_day':isoDay(range.end),'label':label});if(mounted)setState(()=>data=load());}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState(()=>busy=false);}
}
@override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(leading:IconButton(icon:const Icon(Icons.arrow_back),tooltip:'Zurück',onPressed:()=>Navigator.pop(context)),title:const Text('Schulfreie Tage')),body:FutureBuilder<dynamic>(future:data,builder:(context,s){if(s.hasError)return Center(child:TextButton(onPressed:()=>setState(()=>data=load()),child:const Text('Erneut versuchen')));if(!s.hasData)return const Center(child:CircularProgressIndicator());final ranges=holidayRanges((s.data as List).cast<Map>());return ListView(padding:const EdgeInsets.all(16),children:[FilledButton.icon(onPressed:busy?null:()=>add(),icon:const Icon(Icons.add),label:const Text('Zeitraum hinzufügen')),for(final d in ranges)Card(child:ListTile(title:Text('${d['label']}'),subtitle:Text(d['start']==d['end']?'${d['start']}':'${d['start']} – ${d['end']}'),trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(onPressed:busy?null:()=>add(d),icon:const Icon(Icons.edit)),IconButton(onPressed:busy?null:()async{if(await confirmDelete(context,'Gesamten Zeitraum löschen?')&&mounted)await save(d['start'],d['end'],d['label'],true);},icon:const Icon(Icons.delete_outline))]))) ]);}));}
Future<bool> confirmDelete(BuildContext context,String title)async=>await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Abbrechen')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Löschen'))]))==true;
List<Map<String,dynamic>> holidayRanges(List<Map> rows){final result=<Map<String,dynamic>>[];for(final d in rows){final day=DateTime.parse('${d['day']}');if(result.isNotEmpty&&result.last['label']==d['label']){final end=DateTime.parse(result.last['end']);if(isoDay(DateTime(end.year,end.month,end.day+1))==isoDay(day)){result.last['end']=d['day'];continue;}}result.add({'start':d['day'],'end':d['day'],'label':d['label']});}return result;}
class MyWeekScreen extends StatefulWidget{const MyWeekScreen({super.key,required this.client});final SupabaseClient client;@override State<MyWeekScreen> createState()=>_MyWeekState();}
class _MyWeekState extends State<MyWeekScreen>{late DateTime monday=dayOnly(DateTime.now()).subtract(Duration(days:DateTime.now().weekday-1));late Future<dynamic> data=load();Future<dynamic> load()=>widget.client.rpc('sb_my_week',params:{'start_day':isoDay(monday)});void shift(int n)=>setState((){monday=DateTime(monday.year,monday.month,monday.day+n*7);data=load();});
@override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Wochenplan'),actions:[IconButton(onPressed:()=>setState(()=>data=load()),icon:const Icon(Icons.refresh))]),body:Column(children:[Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(onPressed:()=>shift(-1),icon:const Icon(Icons.chevron_left)),Flexible(child:Text('${displayDay(monday)} – ${displayDay(DateTime(monday.year,monday.month,monday.day+6))} · KW ${isoWeek(monday)}')),IconButton(onPressed:()=>shift(1),icon:const Icon(Icons.chevron_right))]),Expanded(child:FutureBuilder<dynamic>(future:data,builder:(context,s){if(s.hasError)return const Center(child:Text('Wochenplan nicht verfügbar.'));if(!s.hasData)return const Center(child:CircularProgressIndicator());final rows=(s.data as List).cast<Map>();return ListView(padding:const EdgeInsets.all(12),children:[for(var i=0;i<5;i++)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${weekdays[i]}, ${displayDay(DateTime(monday.year,monday.month,monday.day+i))}${isoDay(DateTime(monday.year,monday.month,monday.day+i))==isoDay(DateTime.now())?' · Heute':''}',style:Theme.of(context).textTheme.titleLarge),for(final r in rows.where((r)=>r['date']==isoDay(DateTime(monday.year,monday.month,monday.day+i))))...[Text('${r['class']}',style:Theme.of(context).textTheme.titleSmall),if(r['holiday']!=null)Text('${r['holiday']}')else if((r['subjects'] as List).isEmpty)const Text('Keine Fächer eingetragen')else Wrap(spacing:8,children:[for(final a in r['subjects'] as List)Chip(avatar:Icon(symbols[a['symbol']]??Icons.book,color:subjectColor(a)),label:Text('${a['name']}${a['notes']==true?' · Mitschrift':''}'))])]])))]);} ))]));}

Color contrastColor(String hex) => subjectColor({'color':hex}).computeLuminance() > 0.179 ? Colors.black : Colors.white;
Future<String?> pickSubjectColor(BuildContext context,String initial) async {
 final rgb = subjectColor({'color':initial});
 double r=rgb.red.toDouble(),g=rgb.green.toDouble(),b=rgb.blue.toDouble();
 String hex()=> '#${r.round().toRadixString(16).padLeft(2,'0')}${g.round().toRadixString(16).padLeft(2,'0')}${b.round().toRadixString(16).padLeft(2,'0')}';
 return showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(title:const Text('Individuelle Farbe'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
 Container(height:60,color:subjectColor({'color':hex()}),alignment:Alignment.center,child:Text(hex(),style:TextStyle(color:contrastColor(hex())))),
 const Text('Rot'),Slider(value:r,max:255,divisions:255,onChanged:(v)=>update(()=>r=v)),
 const Text('Grün'),Slider(value:g,max:255,divisions:255,onChanged:(v)=>update(()=>g=v)),
 const Text('Blau'),Slider(value:b,max:255,divisions:255,onChanged:(v)=>update(()=>b=v)),
 ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Abbrechen')),FilledButton(onPressed:()=>Navigator.pop(ctx,hex()),child:const Text('Übernehmen'))])));
}
