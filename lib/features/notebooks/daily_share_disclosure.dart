import 'package:material_ui/material_ui.dart';

import 'daily_share_context.dart';
import '../safety/community_safety.dart';

/// A compact, independently expandable list of received notes for one
/// date/subject/school year. Expansion state holds no foreign note content.
class DailyShareDisclosure extends StatelessWidget {
  const DailyShareDisclosure({
    super.key,
    required this.contextKey,
    required this.shares,
    required this.onOpen,
    this.showTypes = false,
    this.onModerate,
  });

  final DailyShareKey contextKey;
  final List<DailyShare> shares;
  final ValueChanged<DailyShare>? onOpen;
  final bool showTypes;
  final void Function(DailyShare, CommunityAction)? onModerate;

  @override
  Widget build(BuildContext context) {
    if (shares.isEmpty) return const SizedBox.shrink();
    final count = shares.length;
    return ExpansionTile(
      // Isolate expanded state even if the same subject appears on many days.
      // Keep it when the list is rebuilt, scrolled or periodically refreshed.
      key: PageStorageKey<DailyShareKey>(contextKey),
      initiallyExpanded: false,
      dense: true,
      enabled: onOpen != null,
      shape: const Border(),
      collapsedShape: const Border(),
      leading: const Icon(Icons.people_outline, size: 20),
      title: Text(
        '$count ${count == 1 ? 'Klassenmitschrift' : 'Klassenmitschriften'}',
      ),
      children: [
        for (final share in shares)
          ListTile(
            key: ValueKey(share.id),
            dense: true,
            leading: const Icon(Icons.description_outlined, size: 20),
            title: Text(share.author),
            subtitle: Text(
              '${share.className}${showTypes || share.typeName != null ? ' · ${share.typeName ?? 'Allgemein'}' : ''} · ${share.pageCount} ${share.pageCount == 1 ? 'Seite' : 'Seiten'}',
            ),
            trailing: onModerate == null
                ? const Icon(Icons.chevron_right)
                : CommunityMenu(onSelected: (action) => onModerate!(share, action)),
            onTap: onOpen == null ? null : () => onOpen!(share),
          ),
      ],
    );
  }
}
