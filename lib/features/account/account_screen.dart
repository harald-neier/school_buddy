import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import '../admin/admin_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const projectUrl = 'https://vzgwmoaztylnvovjnxpw.supabase.co';
const publishableKey = 'sb_publishable_gCACDtG62okRBmRP83t8Xg_HY8xyqAi';
const callbackUrl = 'https://app.school-buddy.at/auth/callback';
const recoveryUrl = 'https://app.school-buddy.at/auth/reset-password';
Future<Supabase>? _initialization;
Future<Supabase> _connect() async {
  try {
    return await (_initialization ??= Supabase.initialize(url: projectUrl, anonKey: publishableKey));
  } catch (_) {
    _initialization = null;
    rethrow;
  }
}

enum _Mode { login, signup, confirm, recovery, recoveryCode, newPassword }

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.recovery = false, this.onClose, this.root = false});
  final bool recovery;
  final bool root;
  final VoidCallback? onClose;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> with WidgetsBindingObserver {
  final email = TextEditingController();
  final password = TextEditingController();
  final repeat = TextEditingController();
  final code = TextEditingController();
  late Future<Supabase> connection;
  StreamSubscription<AuthState>? subscription;
  late _Mode mode;
  bool busy = false;
  String? message;
  DateTime? resendAfter;
  Timer? ticker;
  int get remaining => resendAfter == null ? 0 : (resendAfter!.difference(DateTime.now()).inMilliseconds / 1000).ceil().clamp(0, 60).toInt();

  @override
  void initState() {
    super.initState();
    mode = widget.recovery ? _Mode.recoveryCode : _Mode.login;
    WidgetsBinding.instance.addObserver(this);
    connection = connect();
  }

  Future<Supabase> connect() async {
    final result = await _connect();
    if (!mounted) return result;
    await subscription?.cancel();
    if (!mounted) return result;
    subscription = result.client.auth.onAuthStateChange.listen((event) {
      if (!mounted) return;
      setState(() {
        if (event.event == AuthChangeEvent.passwordRecovery) {
          mode = _Mode.newPassword;
          password.clear();
          repeat.clear();
          message = null;
        } else if (event.session != null && mode == _Mode.confirm) {
          mode = _Mode.login;
          message = 'Deine E-Mail-Adresse wurde bestätigt.';
        }
      });
    }, onError: (Object error) {
      if (mounted) setState(() => message = 'Der Anmeldelink konnte nicht verarbeitet werden. Bitte verwende den Code oder fordere eine neue E-Mail an.');
    });
    return result;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    subscription?.cancel();
    ticker?.cancel();
    email.dispose(); password.dispose(); repeat.dispose(); code.dispose();
    super.dispose();
  }

  void cooldown() {
    resendAfter = DateTime.now().add(const Duration(seconds: 60));
    ticker?.cancel();
    ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) { timer.cancel(); return; }
      setState(() {});
      if (remaining == 0) timer.cancel();
    });
  }

  void changeMode(_Mode next) => setState(() {
    mode = next; message = null; password.clear(); repeat.clear(); code.clear();
  });

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() { busy = true; message = null; });
    try { await action(); }
    on AuthException catch (e) { if (mounted) setState(() => message = 'Anmeldung: ${e.message}'); }
    catch (_) { if (mounted) setState(() => message = 'Verbindung fehlgeschlagen. Bitte erneut versuchen.'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> sendRecovery(SupabaseClient c) async {
    await c.auth.resetPasswordForEmail(email.text.trim(), redirectTo: recoveryUrl);
    if (mounted) setState(() { mode = _Mode.recoveryCode; cooldown(); message = 'Falls ein Konto existiert, erhältst du eine E-Mail.'; });
  }

  Future<void> submit(SupabaseClient c) async {
    final address = email.text.trim();
    final current = mode;
    if (current != _Mode.newPassword && !address.contains('@')) {
      setState(() => message = 'Bitte eine gültige E-Mail-Adresse eingeben.'); return;
    }
    if ((current == _Mode.confirm || current == _Mode.recoveryCode) && !RegExp(r'^\d{6}$').hasMatch(code.text.trim())) {
      setState(() => message = 'Bitte den sechsstelligen Code eingeben.'); return;
    }
    if ((current == _Mode.signup || current == _Mode.newPassword) && password.text.length < 8) {
      setState(() => message = 'Das Passwort muss mindestens 8 Zeichen haben.'); return;
    }
    if (current == _Mode.newPassword && password.text != repeat.text) {
      setState(() => message = 'Die Passwörter stimmen nicht überein.'); return;
    }
    await perform(() async {
      switch (current) {
        case _Mode.login:
          await c.auth.signInWithPassword(email: address, password: password.text);
          break;
        case _Mode.signup:
          final response = await c.auth.signUp(email: address, password: password.text, emailRedirectTo: callbackUrl);
          if (mounted && response.session == null) setState(() { mode = _Mode.confirm; cooldown(); });
          break;
        case _Mode.confirm:
          await c.auth.verifyOTP(email: address, token: code.text.trim(), type: OtpType.signup);
          if (mounted) setState(() { mode = _Mode.login; message = 'E-Mail-Adresse bestätigt.'; });
          break;
        case _Mode.recovery:
          await sendRecovery(c);
          break;
        case _Mode.recoveryCode:
          await c.auth.verifyOTP(email: address, token: code.text.trim(), type: OtpType.recovery);
          if (mounted) setState(() { mode = _Mode.newPassword; message = null; });
          break;
        case _Mode.newPassword:
          await c.auth.updateUser(UserAttributes(password: password.text));
          if (mounted) setState(() { mode = _Mode.login; message = 'Dein Passwort wurde geändert.'; });
          break;
      }
      if (mounted) { password.clear(); repeat.clear(); code.clear(); }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea( child: FutureBuilder<Supabase>(future: connection, builder: (context, snapshot) {
      if (snapshot.hasError) return Center(child: TextButton(onPressed: () => setState(() => connection = connect()), child: const Text('Cloud nicht verfügbar – erneut versuchen')));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final c = snapshot.data!.client;
      final user = c.auth.currentUser;
      final recovery = mode == _Mode.recovery || mode == _Mode.recoveryCode || mode == _Mode.newPassword;
      final otp = mode == _Mode.confirm || mode == _Mode.recoveryCode;
      final signedIn = user != null && !recovery;
      final label = switch (mode) { _Mode.login => 'Anmelden', _Mode.signup => 'Konto erstellen', _Mode.confirm => 'E-Mail bestätigen', _Mode.recovery => 'E-Mail senden', _Mode.recoveryCode => 'Code bestätigen', _Mode.newPassword => 'Neues Passwort speichern' };
      if (signedIn) return AccessPanel(client: c, key: ValueKey(user.id), onSignOut: () => perform(() async { await (await SharedPreferences.getInstance()).remove('notebook_lease_${user.id}'); await c.auth.signOut(); if (mounted) changeMode(_Mode.login); }));
      return Container(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Theme.of(context).colorScheme.primaryContainer, Theme.of(context).colorScheme.surface])), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
        Center(child: ClipRRect(borderRadius: BorderRadius.circular(24), child: Image.asset('assets/school_buddy.png', width: 88, height: 88))),
        const SizedBox(height: 16),
        Text('School Buddy', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
        const Text('Deine Schule. Deine Mitschriften. Immer dabei.', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (signedIn) ...[
          Text('Angemeldet als ${user.email ?? "Benutzer"}', textAlign: TextAlign.center),
          AccessPanel(client: c, key: ValueKey(user.id)),
          OutlinedButton(onPressed: busy ? null : () => perform(() async { await (await SharedPreferences.getInstance()).remove('notebook_lease_${user.id}'); await c.auth.signOut(); if (mounted) changeMode(_Mode.login); }), child: const Text('Abmelden')),
        ] else ...[
          Text(mode == _Mode.login ? 'Willkommen zurück!' : label, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          if (mode == _Mode.confirm) const Text('Gib den sechsstelligen Code aus deiner E-Mail ein oder klicke auf den Aktivierungslink. Falls du den Link auf einem anderen Gerät öffnest, melde dich danach hier an.'),
          if (mode == _Mode.recoveryCode) const Text('Gib den Code aus der Passwort-E-Mail ein oder öffne den Link im selben Browser, in dem du ihn angefordert hast.'),
          const SizedBox(height: 16),
          if (mode != _Mode.newPassword) TextField(controller: email, enabled: !busy && mode != _Mode.confirm, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'E-Mail-Adresse')),
          if (otp) const SizedBox(height: 16),
          if (otp) TextField(controller: code, enabled: !busy, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: 'Bestätigungscode')),
          if (mode == _Mode.login || mode == _Mode.signup || mode == _Mode.newPassword) const SizedBox(height: 16),
          if (mode == _Mode.login || mode == _Mode.signup || mode == _Mode.newPassword) TextField(controller: password, enabled: !busy, obscureText: true, decoration: InputDecoration(labelText: mode == _Mode.newPassword ? 'Neues Passwort' : 'Passwort')),
          if (mode == _Mode.newPassword) const SizedBox(height: 16),
          if (mode == _Mode.newPassword) TextField(controller: repeat, enabled: !busy, obscureText: true, decoration: const InputDecoration(labelText: 'Passwort wiederholen')),
          const SizedBox(height: 16),
          FilledButton(onPressed: busy || (mode == _Mode.recovery && remaining > 0) ? null : () => submit(c), child: Text(label)),
          if (otp) TextButton(onPressed: busy || remaining > 0 ? null : () => perform(() async {
            if (!email.text.trim().contains('@')) { if (mounted) setState(() => message = 'Bitte E-Mail-Adresse eingeben.'); return; }
            if (mode == _Mode.confirm) { await c.auth.resend(type: OtpType.signup, email: email.text.trim(), emailRedirectTo: callbackUrl); if (mounted) setState(() { cooldown(); message = 'Bestätigungsmail erneut angefordert.'; }); }
            else { await sendRecovery(c); }
          }), child: Text(remaining > 0 ? 'Erneut senden in $remaining s' : 'E-Mail erneut senden')),
          if (mode == _Mode.login) ...[
            TextButton(onPressed: busy ? null : () => changeMode(_Mode.signup), child: const Text('Konto erstellen')),
            TextButton(onPressed: busy ? null : () => changeMode(_Mode.recovery), child: const Text('Passwort vergessen?')),
          ] else TextButton(onPressed: busy ? null : () => changeMode(_Mode.login), child: const Text('Zur Anmeldung')),
        ],
        if (busy) const LinearProgressIndicator(),
        if (message != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(message!)),
        if (!widget.root) TextButton(onPressed: busy ? null : widget.onClose ?? () => Navigator.pop(context), child: const Text('Zurück zu meinen Schulheften')),
        ]))),
      ]))));
    })),
  );
}
