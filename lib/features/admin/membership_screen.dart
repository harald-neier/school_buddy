import '../curriculum/curriculum.dart';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';
import 'package:zxing2/zxing2.dart';
import 'package:file_selector/file_selector.dart' as fs;
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'qr_download.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MembershipScreen extends StatefulWidget {
  const MembershipScreen({super.key, required this.client, required this.group});
  final SupabaseClient client;
  final Map group;
  @override
  State<MembershipScreen> createState()=>_MembershipScreenState();
}
class _MembershipScreenState extends State<MembershipScreen> {
  late Future<dynamic> data=load();
  bool busy=false;
  final qrKey=GlobalKey();
  Future<void> exportQr(bool share) async {
    try {
      final boundary=qrKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image=await boundary.toImage(pixelRatio:3);
      final bytes=(await image.toByteData(format:ui.ImageByteFormat.png))!.buffer.asUint8List();
      image.dispose();
      final name='school-buddy-einladung.png';
      final file=XFile.fromData(bytes,mimeType:'image/png',name:name);
      if(share) {
        if(!mounted)return;
        final box=context.findRenderObject() as RenderBox;
        await Share.shareXFiles([file],fileNameOverrides:[name],sharePositionOrigin:box.localToGlobal(Offset.zero)&box.size);
      } else {
        await downloadQr(bytes,name);
      }
    } catch (_) {if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Export nicht verfügbar. Bitte den Einladungscode kopieren.')));}
  }
  Future<dynamic> load()=>widget.client.rpc('sb_admin_members',params:{'target':widget.group['id']});
  Future<void> change(String rpc,Map<String,dynamic> args) async {
    if(busy)return;
    setState(()=>busy=true);
    try { await widget.client.rpc(rpc,params:{'target':widget.group['id'],...args}); if(mounted)setState(()=>data=load()); }
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Änderung fehlgeschlagen: $e')));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text('${widget.group['name']} – Mitglieder')),body:FutureBuilder<dynamic>(future:data,builder:(context,s){
    if(s.hasError)return Center(child:TextButton(onPressed:()=>setState(()=>data=load()),child:const Text('Erneut versuchen')));
    if(!s.hasData)return const Center(child:CircularProgressIndicator());
    final info=s.data as Map; final code=info['code'] as String?; final members=info['members'] as List;
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:600),child:ListView(padding:const EdgeInsets.all(24),children:[
      FilledButton.icon(onPressed:()=>Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>CurriculumScreen(client:widget.client,group:widget.group))),icon:const Icon(Icons.calendar_today),label:const Text('Fächer & Wochenplan')),const SizedBox(height:24),
      Text('Klasseneinladung',style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:12),
      if(code!=null && widget.group['archived']!=true)...[
        Center(child:RepaintBoundary(key:qrKey,child:Container(color:Colors.white,padding:const EdgeInsets.all(12),child:Column(mainAxisSize:MainAxisSize.min,children:[Image.asset('assets/school_buddy.png',width:40,height:40),Text("${widget.group['school_name'] ?? 'School Buddy'}",style:const TextStyle(color:Colors.black)),Text("${widget.group['name']} · ${widget.group['year_name'] ?? ''}",style:const TextStyle(color:Colors.black)),QrImageView(data:code,size:160,backgroundColor:Colors.white)])))),const SizedBox(height:12),SelectableText(code,textAlign:TextAlign.center),
        Wrap(alignment:WrapAlignment.center,children:[TextButton.icon(onPressed:()=>exportQr(true),icon:const Icon(Icons.share),label:const Text('QR-Code teilen')),if(kIsWeb || (defaultTargetPlatform==TargetPlatform.windows || defaultTargetPlatform==TargetPlatform.macOS || defaultTargetPlatform==TargetPlatform.linux)) TextButton.icon(onPressed:()=>exportQr(false),icon:const Icon(Icons.download),label:const Text('PNG speichern'))]),
        TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:code)),child:const Text('Code kopieren')),
      ],
      if(widget.group['archived']!=true) FilledButton(onPressed:busy?null:()=>change('sb_admin_invite',{'enabled':true}),child:Text(code==null?'QR-Code erzeugen':'QR-Code ersetzen')),
      if(code!=null) OutlinedButton(onPressed:busy?null:()=>change('sb_admin_invite',{'enabled':false}),child:const Text('Einladung widerrufen')),
      const Text('Wer den gültigen Code besitzt, kann direkt beitreten. Bestehende Mitglieder bleiben beim Widerruf erhalten.'),const SizedBox(height:24),
      Text('Mitglieder (${members.length})',style:Theme.of(context).textTheme.titleLarge),
      for(final m in members) ListTile(title:Text('${m['display_name']??m['email']??m['id']}'),trailing:IconButton(tooltip:'Mitglied entfernen',icon:const Icon(Icons.person_remove),onPressed:busy?null:() async {
        final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Mitglied entfernen?'),content:const Text('Mit einem weiterhin gültigen Einladungscode ist ein erneuter Beitritt möglich.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Abbrechen')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Entfernen'))]));
        if(yes==true && mounted)await change('sb_admin_remove_member',{'member':m['id']});
      })),
    ])));
  }));
}
class MyClasses extends StatefulWidget {
  const MyClasses({super.key,required this.client, this.onJoined});
  final VoidCallback? onJoined;
  final SupabaseClient client;
  @override
  State<MyClasses> createState()=>_MyClassesState();
}
class _MyClassesState extends State<MyClasses>{
  late Future<dynamic> data=widget.client.rpc('sb_my_classes');
  bool busy=false;
  Future<void> join(String raw) async {
    final code=raw.trim();
    if(!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(code)){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Ungültiger Einladungscode.')));return;}
    if(busy)return;setState(()=>busy=true);
    try{await widget.client.rpc('sb_join_class',params:{'invitation':code});if(mounted){setState(()=>data=widget.client.rpc('sb_my_classes'));widget.onJoined?.call();}}
    catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Beitritt fehlgeschlagen. Prüfe den Einladungscode und deine Berechtigung.')));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> importQr() async {
    if (busy) return;
    setState(() => busy = true);
    String? code;
    try {
      final file = await fs.openFile(acceptedTypeGroups: const [fs.XTypeGroup(label: 'Bilder', extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'], mimeTypes: ['image/*'], uniformTypeIdentifiers: ['public.image'])]);
      if (file == null) return;
      if (await file.length() > 25 * 1024 * 1024) throw const FormatException('Bild zu groß');
      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) throw const FormatException('Ungültiges Bild');
      final oriented = img.bakeOrientation(decoded);
      final picture = oriented.width > 2400 || oriented.height > 2400 ? img.copyResize(oriented, width: oriented.width >= oriented.height ? 2400 : null, height: oriented.height > oriented.width ? 2400 : null) : oriented;
      final pixels = Int32List(picture.width * picture.height);
      for (final pixel in picture) {
        pixels[pixel.y * picture.width + pixel.x] = (pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt();
      }
      final source = RGBLuminanceSource(picture.width, picture.height, pixels);
      code = QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text;
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kein lesbarer QR-Code gefunden. Bitte ein scharfes Bild oder einen Screenshot auswählen.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (code != null && mounted) await join(code);
  }
  Future<void> manual() async {
    String value='';final result=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Einladungscode'),content:TextField(autocorrect:false,onChanged:(v)=>value=v,decoration:const InputDecoration(labelText:'Code')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Abbrechen')),FilledButton(onPressed:()=>Navigator.pop(ctx,value),child:const Text('Beitreten'))]));if(result!=null&&mounted)await join(result);
  }
  @override
  Widget build(BuildContext context)=>FutureBuilder<dynamic>(future:data,builder:(context,s){
    if(s.hasError)return TextButton(onPressed:()=>setState(()=>data=widget.client.rpc('sb_my_classes')),child:const Text('Klassen erneut laden'));
    if(!s.hasData)return const LinearProgressIndicator();final groups=s.data as List;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[const SizedBox(height:16),Text(groups.isEmpty?'Deine Klasse wartet auf dich':'Meine Klassen',textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:12),
      if(groups.isEmpty)const Text('Scanne den QR-Code, importiere ein Bild oder gib den Einladungscode ein.',textAlign:TextAlign.center),
      for(final g in groups) ListTile(leading:const Icon(Icons.groups),title:Text('${g['name']}'),subtitle:Text('${g['school']} · ${g['year']}')),
      const SizedBox(height:12),
      if(kIsWeb || defaultTargetPlatform==TargetPlatform.android || defaultTargetPlatform==TargetPlatform.iOS || defaultTargetPlatform==TargetPlatform.macOS) FilledButton.icon(onPressed:busy?null:() async {final result=await Navigator.push<String>(context,MaterialPageRoute(builder:(_)=>const _ScanScreen()));if(result!=null&&mounted)await join(result);},icon:const Icon(Icons.qr_code_scanner),label:const Text('QR-Code scannen')),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: busy ? null : importQr, icon: const Icon(Icons.image_search), label: const Text('QR-Code aus Bild importieren')),
      const SizedBox(height: 8),
      OutlinedButton(onPressed:busy?null:manual,child:const Text('Einladungscode eingeben')),const SizedBox(height:12),
    ]);
  });
}
class _ScanScreen extends StatefulWidget{const _ScanScreen();@override State<_ScanScreen> createState()=>_ScanScreenState();}
class _ScanScreenState extends State<_ScanScreen>{bool done=false;@override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('QR-Code scannen')),body:MobileScanner(onDetect:(capture){if(done)return;for(final b in capture.barcodes){final value=b.rawValue;if(value!=null){done=true;Navigator.pop(context,value);break;}}}));}
