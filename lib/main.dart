import 'package:material_ui/material_ui.dart';

import 'features/account/account_screen.dart';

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
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'School Buddy',
    initialRoute: '/',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff315c9b)),
      useMaterial3: true,
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    ),
    home: AccountScreen(recovery: authPage && Uri.base.path == '/auth/reset-password', onClose: () => setState(() => authPage = false), root: true),
  );
}
