import 'recipe_graph.dart';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:cross_file/cross_file.dart';
import 'package:material_ui/material_ui.dart';

typedef Recipe = Map<String,dynamic>;
String encodeRecipes(Map<String,dynamic> recipes) => const JsonEncoder.withIndent('  ').convert({'format':'kuechenzauber','version':1,'recipes':recipes.entries.map((e)=>{'id':e.key,'recipe':e.value}).toList()});
Map<String,Recipe> decodeRecipes(String text) {
 final root=jsonDecode(text);
 if(root is! Map || root['format']!='kuechenzauber' || root['version']!=1 || root['recipes'] is! List) {throw const FormatException('Unbekanntes Küchenzauber-Dateiformat.');}
 final result=<String,Recipe>{};
 for(final entry in root['recipes']) {
  if(entry is! Map || entry['id'] is! String || !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(entry['id'] as String) || entry['recipe'] is! Map) {throw const FormatException('Ungültiger Rezeptdatensatz.');}
  final id=entry['id'] as String;
  final r=Map<String,dynamic>.from(entry['recipe'] as Map);
  if(result.containsKey(id) || r['name'] is! String || (r['name'] as String).trim().isEmpty || r['portions'] is! int || r['portions']<1 || r['durationMinutes'] is! int || r['durationMinutes']<0 || r['hashtags'] is! List || !(r['hashtags'] as List).every((v)=>v is String) || r['ingredients'] is! List || !(r['ingredients'] as List).every((v)=>v is Map && v['amount'] is String && v['unit'] is String && v['name'] is String) || r['steps'] is! List || !(r['steps'] as List).every((v)=>v is Map && v['text'] is String && (v['track']==null || v['track'] is String) && (v['timerSeconds']==null || (v['timerSeconds'] is int && v['timerSeconds']>=0)))) {throw const FormatException('Ungültige Rezeptdaten.');}
  final steps=(r['steps'] as List).map((s)=>Map<String,dynamic>.from(s as Map)).toList();
  if(steps.any((s)=>s.containsKey('id')||s.containsKey('dependsOn'))){
    final issue=graphError(steps);
    if(issue!=null)throw FormatException(issue);
  }
  if(steps.any((s)=>(s['estimatedMinutes']!=null&&(s['estimatedMinutes'] is! int||s['estimatedMinutes']<0))||(s['passive']!=null&&s['passive'] is! bool)))throw const FormatException('Ungültige Zeitplanung.');
  final deps=r['trackDependencies'];
  if(deps!=null){
    final names=r['trackNames'];
    if(names is! List || names.any((n)=>n is! String || n.trim().isEmpty) || names.toSet().length!=names.length || deps is! Map || deps.keys.toSet().length!=names.length || !names.every((n)=>deps[n] is List && (deps[n] as List).every((v)=>v is String)) || steps.any((s)=>!names.contains(s['track'])))throw const FormatException('Ungültige Strangdaten.');
    final issue=trackGraphError({for(final n in names.cast<String>())n:(deps[n] as List).cast<String>().toSet()});if(issue!=null)throw FormatException(issue);
  }
  result[id]=r;
 }
 return result;
}
Future<Map<String,Recipe>?> pickRecipes() async {
 final picked=await FilePicker.platform.pickFiles(type:FileType.any,withData:true);
 if(picked==null)return null;
 final file=picked.files.single;
 if(file.size>20*1024*1024 || file.bytes==null)throw const FormatException('Datei zu groß oder nicht lesbar.');
 return decodeRecipes(utf8.decode(file.bytes!));
}
Future<void> shareRecipes(Map<String,dynamic> recipes) async {
 final name='kuechenzauber-${DateTime.now().millisecondsSinceEpoch}.json';
 await SharePlus.instance.share(ShareParams(files:[XFile.fromData(utf8.encode(encodeRecipes(recipes)),mimeType:'application/json',name:name)],fileNameOverrides:[name]));
}
class RecipeSelection extends StatefulWidget {
 const RecipeSelection({super.key,required this.recipes});
 final Map<String,dynamic> recipes;
 @override State<RecipeSelection> createState()=>_RecipeSelectionState();
}
class _RecipeSelectionState extends State<RecipeSelection> {
 late final selected=widget.recipes.keys.toSet();
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Rezepte exportieren'),actions:[TextButton(onPressed:()=>setState((){if(selected.length==widget.recipes.length){selected.clear();}else{selected.addAll(widget.recipes.keys);}}),child:const Text('Alle / keine'))]),body:ListView(children:[for(final e in widget.recipes.entries) CheckboxListTile(title:Text(e.value['name'] as String),value:selected.contains(e.key),onChanged:(v)=>setState((){if(v==true){selected.add(e.key);}else{selected.remove(e.key);}}))]),bottomNavigationBar:SafeArea(child:Padding(padding:const EdgeInsets.all(12),child:FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(context,selected.toSet()),child:Text('${selected.length} Rezepte exportieren')))));
}
