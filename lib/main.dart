import 'package:material_ui/material_ui.dart';

import 'core/store.dart';
import 'features/account/account_screen.dart';
import 'features/notebooks/screens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SchoolBuddy());
}

class SchoolBuddy extends StatefulWidget {
  const SchoolBuddy({super.key});
  @override
  State<SchoolBuddy> createState() => _SchoolBuddyState();
}

class _SchoolBuddyState extends State<SchoolBuddy> {
  bool authPage = Uri.base.path == '/auth/callback' || Uri.base.path == '/auth/reset-password';
  late final SchoolStore store;
  late final Future<void> ready = _openStore();

  Future<void> _openStore() async {
    store = SchoolStore();
    await store.open();
  }
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'School Buddy',
    initialRoute: '/',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff315c9b)),
      useMaterial3: true,
    ),
    home: FutureBuilder<void>(
      future: ready,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(child: Text('Datenbankfehler: ${snapshot.error}')),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (authPage) return AccountScreen(recovery: Uri.base.path == '/auth/reset-password', onClose: () => setState(() => authPage = false));
        return NotebookScreen(store: store);
      },
    ),
  );
}
