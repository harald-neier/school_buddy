import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/shared_copy_plan.dart';
import 'package:school_buddy/core/page_origin.dart';

const first = '11111111-1111-4111-8111-111111111111';
const second = '22222222-2222-4222-8222-222222222222';
Map<String, dynamic> manifest({
  bool allowed = true,
  bool mine = false,
  String date = '2026-12-22',
  bool includeSecond = true,
  String? path,
}) => {
  'id': 'share',
  'author_name': 'Anna',
  'note_date': date,
  'allow_copy': allowed,
  'is_mine': mine,
  'pages': [
    {'page_id': first, 'storage_path': path ?? 'path1'},
    if (includeSecond) {'page_id': second, 'storage_path': 'path2'},
  ],
};

void main() {
  test('only explicitly selected pages, original order and attribution', () {
    final plan = SharedCopyPlan.fromManifest('share', manifest(), {
      second,
      first,
    });
    expect(plan.pages.map((p) => p['page_id']), [first, second]);
    expect(plan.originFor(plan.pages.first).toJson(), {
      'source_page_id': first,
      'author': 'Anna',
      'source_date': '2026-12-22',
    });
    final single = SharedCopyPlan.fromManifest('share', manifest(), {second});
    expect(single.pages.single['page_id'], second);
  });
  test('missing, disabled and own consent fail closed', () {
    expect(
      () => SharedCopyPlan.fromManifest('share', manifest(allowed: false), {
        first,
      }),
      throwsStateError,
    );
    expect(
      () => SharedCopyPlan.fromManifest('share', manifest(mine: true), {first}),
      throwsStateError,
    );
    expect(
      () => SharedCopyPlan.fromManifest(
        'share',
        manifest()..remove('allow_copy'),
        {first},
      ),
      throwsStateError,
    );
    expect(
      () => SharedCopyPlan.fromManifest('share', manifest(), {'unshared'}),
      throwsStateError,
    );
  });
  test('changes and revocation interrupt pending batch', () {
    final plan = SharedCopyPlan.fromManifest('share', manifest(), {
      first,
      second,
    });
    plan.verifyUnchanged(manifest());
    expect(
      () => plan.verifyUnchanged(manifest(allowed: false)),
      throwsStateError,
    );
    expect(
      () => plan.verifyUnchanged(manifest(includeSecond: false)),
      throwsStateError,
    );
    expect(
      () => plan.verifyUnchanged(manifest(path: 'changed')),
      throwsStateError,
    );
    expect(
      () => plan.verifyUnchanged(manifest(date: '2026-12-23')),
      throwsStateError,
    );
  });
  test('invalid origin rejected and no private fields persisted', () {
    expect(
      () => PageOrigin(
        sourcePageId: 'invalid',
        author: 'Anna',
        sourceDate: '2026-12-22',
      ),
      throwsFormatException,
    );
    expect(
      () =>
          PageOrigin(sourcePageId: first, author: '', sourceDate: '2026-12-22'),
      throwsFormatException,
    );
    expect(
      () => PageOrigin(
        sourcePageId: first,
        author: 'Anna',
        sourceDate: '2026-02-31',
      ),
      throwsFormatException,
    );
    expect(
      PageOrigin.fromJson({
        'source_page_id': first,
        'author': 'Anna',
        'source_date': '2026-12-22',
        'storage_path': 'private',
      }).toJson().keys.toSet(),
      {'source_page_id', 'author', 'source_date'},
    );
  });
}
