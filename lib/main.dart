import 'package:material_ui/material_ui.dart';

import 'core/store.dart';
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
  final store = SchoolStore();
  late final ready = store.open();
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'School Buddy',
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
        return NotebookScreen(store: store);
      },
    ),
  );
}
