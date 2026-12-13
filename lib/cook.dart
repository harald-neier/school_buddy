import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'voice.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

int? timerSeconds(String text) {
  final n=double.tryParse(text.replaceAll(',', '.'));
  return n==null || !n.isFinite || n<=0 || n>1440 ? null : (n*60).round();
}
class CookPage extends StatefulWidget {
  const CookPage({super.key,required this.recipeId,required this.data,required this.portions});
  final String recipeId;
  final Map<String,dynamic> data;
  final int portions;
  @override State<CookPage> createState()=>_CookPageState();
}
class _CookPageState extends State<CookPage> with WidgetsBindingObserver {
  final storage=const FlutterSecureStorage();
  final tts=FlutterTts();
  final speech=speechEngine;
  bool voiceEnabled=true, foreground=true, starting=false, dialogOpen=false;
  String? voiceProblem;
  String voiceTrace="Noch nichts erkannt";
  String voiceState="Initialisierung";
  bool stopping=false;
  Timer? retry;
  int generation=0;
  bool get canListen=>mounted&&ready&&voiceEnabled&&foreground&&!reading&&!dialogOpen&&!finished;
  late final List allSteps=widget.data['steps'] as List? ?? [];
  late final bool parallel=allSteps.any((r)=>r['track']!=null);
  String trackName(dynamic r){final n='${r['track']??''}'.trim().toLowerCase();return n.isEmpty?'vorbereitung':n;}
  late final List<String> groups=parallel?[if(allSteps.any((r)=>trackName(r)=='vorbereitung')) 'vorbereitung',...allSteps.map(trackName).where((n)=>n!='vorbereitung'&&n!='abschluss').toSet(),if(allSteps.any((r)=>trackName(r)=='abschluss')) 'abschluss']:[''];
  int initial(String g)=>parallel?0:-1;
  int position(String g)=>(positions[g]??initial(g)).clamp(initial(g),groupSteps(g).length).toInt();
  final expiredTimers=<String>{};
  late String selected=groups.first;
  final positions=<String,int>{};
  final deadlines=<String,DateTime>{};
  final pauses=<String,int>{};
  int get step=>position(selected);
  set step(int v)=>positions[selected]=v;
  List groupSteps(String g)=>parallel?allSteps.where((r)=>trackName(r)==g).toList():allSteps;
  bool done(String g)=>position(g)>=groupSteps(g).length;
  bool allowed(String g)=>!parallel||g=='vorbereitung'||((!groups.contains('vorbereitung')||done('vorbereitung'))&&(g!='abschluss'||groups.where((x)=>x!='abschluss').every(done)));
  void choose(String g){if(!allowed(g))return;setState(()=>selected=g);persist();scheduleVoice();}
  String label(String g)=>g.isEmpty?'Zubereitung':g[0].toUpperCase()+g.substring(1);
  bool get finished=>parallel?groups.every(done):step>=steps.length;

  late int portions=widget.portions;
  bool ready=false, listening=false, reading=false;
  DateTime? get deadline=>deadlines[selected];
  set deadline(DateTime? v){if(v==null){deadlines.remove(selected);}else{deadlines[selected]=v;}}
  int? get paused=>pauses[selected];
  set paused(int? v){if(v==null){pauses.remove(selected);}else{pauses[selected]=v;}}
  Timer? ticker;
  String get key=>'cook.${widget.recipeId}';
  List get steps=>groupSteps(selected);
  int get remaining=>deadline==null?(paused??0):deadline!.difference(DateTime.now()).inSeconds.clamp(0,86400).toInt();
  int? get preset=>step>=0&&step<steps.length?(steps[step]['timerSeconds'] as num?)?.toInt():null;
  String get instruction=>step<0?'Zutaten vorbereiten':step>=steps.length?(finished?'Guten Appetit!':'Strang abgeschlossen'):'${steps[step]['text']}';
  Future<void> writes=Future.value();
  void persist(){final value=jsonEncode({'step':step,'portions':portions,'deadline':deadline?.millisecondsSinceEpoch,'paused':paused,'signature':jsonEncode(allSteps),'expiredTimers':expiredTimers.toList(),if(parallel) 'selected':selected,if(parallel) 'positions':positions,if(parallel) 'deadlines':deadlines.map((k,v)=>MapEntry(k,v.millisecondsSinceEpoch)),if(parallel) 'pauses':pauses});writes=writes.then((_)=>storage.write(key:key,value:value)).catchError((Object e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Kochfortschritt: $e')));});}
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);WakelockPlus.enable();restore();}
  Future<void> restore() async {try{final raw=await storage.read(key:key);if(!mounted)return;if(raw!=null){final d=jsonDecode(raw);if(d['signature']==jsonEncode(allSteps)){if(parallel&&d['positions'] is Map){positions.addAll(Map<String,int>.from(d['positions']));pauses.addAll(Map<String,int>.from(d['pauses']));deadlines.addAll((d['deadlines'] as Map).map((k,v)=>MapEntry(k as String,DateTime.fromMillisecondsSinceEpoch(v as int))));if(groups.contains(d['selected'])&&allowed(d['selected']))selected=d['selected']; else selected=groups.firstWhere(allowed); if(d['expiredTimers'] is List)expiredTimers.addAll((d['expiredTimers'] as List).whereType<String>());portions=d['portions'] as int;}else if(!parallel){step=(d['step'] as int).clamp(-1,steps.length).toInt();portions=d['portions'] as int;paused=d['paused'] as int?;if(d['deadline']!=null)deadline=DateTime.fromMillisecondsSinceEpoch(d['deadline']);}}}}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}if(!mounted)return;setState(()=>ready=true);ticker=Timer.periodic(const Duration(milliseconds:250),(_)=>tick());tick();scheduleVoice();}
  void tick(){if(!mounted)return;final expired=deadlines.keys.where((g)=>!DateTime.now().isBefore(deadlines[g]!)).toList();if(expired.isNotEmpty){setState((){for(final g in expired){deadlines.remove(g);pauses.remove(g);expiredTimers.add(g);}});persist();SystemSound.play(SystemSoundType.alert);HapticFeedback.heavyImpact();final message=parallel?'Timer abgelaufen: ${expired.map(label).join(', ')}':'Timer abgelaufen!';announce(message);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));}else if(deadlines.isNotEmpty)setState((){});}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    foreground=state==AppLifecycleState.resumed;
    if(foreground){WakelockPlus.enable();tick();scheduleVoice();}else{stopVoice();tts.stop();}
  }
  void move(int delta){final next=(step+delta).clamp(initial(selected),steps.length).toInt();if(next==step)return;setState((){step=next;if(parallel&&done(selected)){final candidates=groups.where((g)=>allowed(g)&&!done(g)).toList();if(candidates.isNotEmpty)selected=candidates.first;}});persist();if(finished){stopVoice();}else{scheduleVoice();}}
  Future<void> stopVoice() async {generation++;retry?.cancel();if(mounted)setState(()=>listening=false);stopping=true;try{await speech.cancel();}finally{stopping=false;}}
  void scheduleVoice([Duration delay=const Duration(milliseconds: 650)]){
    retry?.cancel();if(!canListen)return;
    retry=Timer(delay,(){if(canListen&&!starting&&!stopping&&!speech.isListening){listen();}else if(canListen){scheduleVoice();}});
  }
  Future<void> read()=>announce(instruction);
  Future<void> announce(String message) async {
    if(reading||!mounted)return;setState(()=>reading=true);
    try{await stopVoice();if(!mounted)return;await tts.setLanguage('de-DE');await tts.awaitSpeakCompletion(true);if(mounted&&foreground)await tts.speak(message);}
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
    finally{if(mounted){setState(()=>reading=false);scheduleVoice();}}
  }
  Future<void> listen() async {
    if(!canListen||starting||speech.isListening)return;
    starting=true;final session=++generation;bool handled=false;
    try{
      final ok=await initializeVoice(status:(s){
        if(!mounted||session!=generation)return;
        setState((){voiceState=s;listening=s=='listening';});
        if(s=='done'||s=='notListening')scheduleVoice(const Duration(milliseconds: 900));
      },error:(message,permanent){
        if(!mounted||session!=generation)return;
        setState((){listening=false;voiceProblem=message;});
        if(message.contains('permission')||message.contains('not_allowed')){setState(()=>voiceEnabled=false);return;}
        scheduleVoice(const Duration(seconds:2));
      });
      if(!mounted||session!=generation||!canListen)return;
      if(!ok){setState((){voiceEnabled=false;voiceProblem='Spracherkennung nicht verfügbar';});return;}
      setState((){voiceState='Starte Mikrofon';voiceProblem=null;});
      await speech.listen(localeId:'de_AT',listenFor:const Duration(seconds:30),pauseFor:const Duration(seconds:3),onResult:(r){
        if(!canListen||session!=generation)return;
        var command=r.recognizedWords.toLowerCase().trim().replaceAll(RegExp(r'[.!?,]'),'');
        setState(()=>voiceTrace='${r.recognizedWords}${r.finalResult ? " (final)" : ""}');
        if(handled)return;
        const commands={'weiter','nächster schritt','zurück','vorheriger schritt','wiederholen','vorlesen','timer starten','timer pausieren','timer fortsetzen','wie viel zeit noch','wieviel zeit noch','zutaten'};
        String? target;
        if(parallel){for(final g in groups){if(command.startsWith('$g ')&&commands.contains(command.substring(g.length+1))){target=g;command=command.substring(g.length+1);break;}}}
        if(!commands.contains(command)|| (target!=null&&!allowed(target)))return;
        if(target!=null)choose(target);
        handled=true;
        handleCommand(command);
      });
    }catch(e){if(mounted&&session==generation){setState((){listening=false;voiceProblem='$e';});}}
    finally{starting=false;if(canListen&&retry?.isActive!=true)scheduleVoice();}
  }
  void handleCommand(String command){
    switch(command){
      case 'weiter':case 'nächster schritt':move(1);break;
      case 'zurück':case 'vorheriger schritt':move(-1);break;
      case 'wiederholen':case 'vorlesen':read();break;
      case 'timer starten':if(preset!=null&&preset!>0&&deadline==null&&paused==null)startTimer(preset!);break;
      case 'timer pausieren':if(deadline!=null){setState((){paused=remaining;deadline=null;});persist();}break;
      case 'timer fortsetzen':if(paused!=null)startTimer(paused!);break;
      case 'wie viel zeit noch':case 'wieviel zeit noch':announce(deadline==null&&paused==null?'Kein Timer aktiv.':'Noch ${remaining~/60} Minuten und ${remaining%60} Sekunden.');break;
      case 'zutaten':announce((widget.data['ingredients'] as List? ?? []).map(ingredient).join('. '));break;
    }
  }
  void toggleVoice(){setState((){voiceEnabled=!voiceEnabled;voiceProblem=null;});if(voiceEnabled){scheduleVoice(Duration.zero);}else{stopVoice();}}
  String ingredient(dynamic r){final raw='${r['amount']??''}';final n=double.tryParse(raw.replaceAll(',','.'));final base=widget.data['portions'] as int;final amount=n==null||base<=0?raw:(n*portions/base).toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'),'').replaceAll('.',',');return [amount,r['unit'],r['name']].where((v)=>v!=null&&'$v'.isNotEmpty).join(' ');}
  Widget ingredients()=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$portions Portionen',style:Theme.of(context).textTheme.titleLarge),for(final r in widget.data['ingredients'] as List? ?? []) Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text(ingredient(r),style:const TextStyle(fontSize:22)))]);
  Future<void> customTimer() async {
    if(dialogOpen)return;
    final group=selected;
    dialogOpen=true;
    try {
      final seconds=await showDialog<int>(context:context,builder:(_)=>const _CustomTimerDialog());
      if(mounted&&seconds!=null){
        setState((){deadlines[group]=DateTime.now().add(Duration(seconds:seconds));pauses.remove(group);expiredTimers.remove(group);});
        persist();
      }
    } finally {dialogOpen=false;if(mounted)scheduleVoice();}
  }
  void startTimer(int seconds){setState((){expiredTimers.remove(selected);deadline=DateTime.now().add(Duration(seconds:seconds));paused=null;});persist();}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);ticker?.cancel();retry?.cancel();generation++;speech.cancel();tts.stop();WakelockPlus.disable();super.dispose();}
  Widget trackCard(String g){
    final p=position(g), items=groupSteps(g);
    final running=deadlines[g]!=null;
    final seconds=running?deadlines[g]!.difference(DateTime.now()).inSeconds.clamp(0,86400).toInt():pauses[g];
    final expired=expiredTimers.contains(g);
    return Card(key:ValueKey('track-$g'),child:InkWell(onTap:()=>choose(g),child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(label(g),style:Theme.of(context).textTheme.titleLarge)),if(done(g))const Icon(Icons.check_circle) else Text('${p+1}/${items.length}')]),
      if(!done(g)) ...[const SizedBox(height:8),Text('${items[p]['text']}',style:const TextStyle(fontSize:18))],
      if(seconds!=null)Text('${seconds~/60}:${(seconds%60).toString().padLeft(2,'0')} ${running?'':'– Pause'}',style:const TextStyle(fontSize:28,fontWeight:FontWeight.bold)),
      if(expired)Text('Timer abgelaufen!',style:TextStyle(color:Theme.of(context).colorScheme.error,fontWeight:FontWeight.bold)),
      if(!done(g))const Text('Antippen zum Wechseln'),
    ]))));
  }
  @override Widget build(BuildContext context){final active=deadline!=null||paused!=null;final time=remaining;return Scaffold(appBar:AppBar(title:Text('${widget.data['name']}'),actions:[IconButton(tooltip:'Zutaten',onPressed:()=>showModalBottomSheet(context:context,builder:(_)=>SafeArea(child:SingleChildScrollView(padding:const EdgeInsets.all(24),child:ingredients()))),icon:const Icon(Icons.list))]),body:!ready?const Center(child:CircularProgressIndicator()):SafeArea(child:Column(children:[LinearProgressIndicator(value:steps.isEmpty?0:((step+1)/steps.length).clamp(0,1).toDouble()),Expanded(child:ListView(padding:const EdgeInsets.all(24),children:[if(parallel)Text(label(selected),style:Theme.of(context).textTheme.headlineSmall),Text(step<0?'Vorbereitung':step>=steps.length?'Fertig':'Schritt ${step+1} von ${steps.length}',style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:24),Text(instruction,style:const TextStyle(fontSize:32,height:1.35)),if(step<0)KeyedSubtree(key: const ValueKey("ingredients"),child:ingredients()),const SizedBox(height:24),const SizedBox(height:20),if(expiredTimers.contains(selected))TextButton(onPressed:(){setState(()=>expiredTimers.remove(selected));persist();},child:const Text('Timer abgelaufen – bestätigen')),KeyedSubtree(key: const ValueKey("timer-section"), child: active ? Column(key: const ValueKey("active-timer"), crossAxisAlignment: CrossAxisAlignment.start, children:[Text('${time~/60}:${(time%60).toString().padLeft(2,'0')}',style:const TextStyle(fontSize:40)),Wrap(spacing:8,children:[OutlinedButton(onPressed:(){if(deadline!=null){setState((){paused=time;deadline=null;});persist();}else{startTimer(paused!);}},child:Text(deadline!=null?'Pause':'Fortsetzen')),TextButton(onPressed:(){setState((){deadline=null;paused=null;});persist();},child:const Text('Timer beenden'))]) ]) : Wrap(key: const ValueKey("idle-timer"),spacing:8,children:[if(preset!=null&&preset!>0)FilledButton.icon(onPressed:()=>startTimer(preset!),icon:const Icon(Icons.timer),label:Text('${preset!/60} Min. starten')),OutlinedButton.icon(onPressed:customTimer,icon:const Icon(Icons.timer),label:const Text('Timer einstellen'))])),if(parallel) ...[const SizedBox(height:24),for(final g in groups.where((g)=>g!=selected&&(allowed(g)||done(g)))) trackCard(g)],Wrap(spacing:8,runSpacing:8,children:[OutlinedButton.icon(onPressed:reading?null:read,icon:const Icon(Icons.volume_up),label:const Text('Vorlesen')),OutlinedButton.icon(onPressed:toggleVoice,icon:Icon(voiceEnabled?Icons.mic:Icons.mic_off),label:Text(voiceEnabled?'Sprachsteuerung aus':'Sprachsteuerung ein'))]),Text(voiceProblem??(voiceEnabled?(reading?'Vorlesen – Mikrofon pausiert':listening?'Hört zu …':'Sprachsteuerung wartet …'):'Sprachsteuerung deaktiviert')),Text('Mikrofon: $voiceState',style:Theme.of(context).textTheme.bodySmall),Text('Erkannt: $voiceTrace',style:Theme.of(context).textTheme.bodySmall),if(finished)TextButton(key: const ValueKey("restart-cooking"),onPressed:(){setState((){positions.clear();deadlines.clear();pauses.clear();expiredTimers.clear();selected=groups.first;});persist();scheduleVoice();},child:const Text('Neu beginnen'))])),Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:OutlinedButton(onPressed:step<=initial(selected)?null:()=>move(-1),child:const Padding(padding:EdgeInsets.symmetric(vertical:16),child:Text('Zurück')))),const SizedBox(width:12),Expanded(child:FilledButton(onPressed:finished?()=>Navigator.pop(context):step>=steps.length?null:()=>move(1),child:Padding(padding:const EdgeInsets.symmetric(vertical:16),child:Text(finished?'Schließen':step>=steps.length?'Strang fertig':step==steps.length-1?'Fertig':'Weiter'))))]))])));}
}

class _CustomTimerDialog extends StatefulWidget {
  const _CustomTimerDialog();
  @override State<_CustomTimerDialog> createState()=>_CustomTimerDialogState();
}
class _CustomTimerDialogState extends State<_CustomTimerDialog> {
  final controller=TextEditingController(text:'5');
  @override void dispose(){controller.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(
    title:const Text('Timer in Minuten'),
    content:TextField(controller:controller,keyboardType:const TextInputType.numberWithOptions(decimal:true)),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Abbrechen')),
      FilledButton(onPressed:(){final n=timerSeconds(controller.text);if(n!=null)Navigator.pop(context,n);},child:const Text('Start'))]);
}
