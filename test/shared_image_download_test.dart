import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_buddy/core/cloud_config.dart';
import 'package:school_buddy/features/notebooks/shared_image_download.dart';
import 'package:school_buddy/features/notebooks/shared_image_request.dart';

const owner = '00000000-0000-4000-8000-000000000001';
const page = '00000000-0000-4000-8000-000000000002';
const path = '$owner/pages/$page.jpg';

Future<Uint8List> fetch(
  http.Client client, {
  String imagePath = path,
  String storageUrl = 'https://test.example/storage/v1/',
  String nonce = 'unique-test-nonce',
}) => downloadSharedImage(
  httpClient: client,
  storageUrl: storageUrl,
  apiKey: 'public-test-key',
  accessToken: 'viewer-test-token',
  path: imagePath,
  pageId: page,
  nonce: nonce,
);

void main() {
  test(
    'production downloader uses the login configuration without SDK headers',
    () async {
      final client = MockClient((req) async {
        expect(req.url.origin, Uri.parse(projectUrl).origin);
        expect(
          req.url.path,
          '/storage/v1/object/authenticated/notebook-pages/$path',
        );
        expect(req.headers['apikey'], publishableKey);
        expect(req.headers['authorization'], 'Bearer viewer-test-token');
        return http.Response.bytes([1, 2, 3], 200);
      });
      addTearDown(client.close);
      expect(
        await downloadSharedImage(
          httpClient: client,
          accessToken: 'viewer-test-token',
          path: path,
          pageId: page,
          nonce: 'production-regression-test',
        ),
        [1, 2, 3],
      );
    },
  );

  test('missing key and malformed metadata have distinct diagnostics', () {
    expect(
      () => buildSharedImageRequest(
        apiKey: '',
        accessToken: 'token',
        path: path,
        pageId: page,
        nonce: 'n',
      ),
      throwsA(
        isA<SharedImageFormatException>().having(
          (e) => e.problem,
          'problem',
          SharedImageProblem.missingApiKey,
        ),
      ),
    );
    expect(
      () => buildSharedImageRequest(
        accessToken: 'token',
        path: null,
        pageId: page,
        nonce: 'n',
      ),
      throwsA(
        isA<SharedImageFormatException>().having(
          (e) => e.problem,
          'problem',
          SharedImageProblem.missingPath,
        ),
      ),
    );
    expect(
      () => buildSharedImageRequest(
        accessToken: 'token',
        path: path,
        pageId: 123,
        nonce: 'n',
      ),
      throwsA(
        isA<SharedImageFormatException>().having(
          (e) => e.problem,
          'problem',
          SharedImageProblem.missingPageId,
        ),
      ),
    );
  });

  test(
    'uses the exact authenticated GET with the viewer JWT and nonce',
    () async {
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.scheme, 'https');
        expect(req.url.host, 'test.example');
        expect(
          req.url.path,
          '/storage/v1/object/authenticated/notebook-pages/$path',
        );
        expect(req.url.queryParameters, {'cacheNonce': 'unique-test-nonce'});
        expect(req.headers['authorization'], 'Bearer viewer-test-token');
        expect(req.headers['apikey'], 'public-test-key');
        expect(req.followRedirects, isFalse);
        return http.Response.bytes([1, 2, 3], 200);
      });
      addTearDown(client.close);
      expect(await fetch(client), [1, 2, 3]);
    },
  );

  test('denials retain the HTTP code without returning any bytes', () async {
    for (final code in [302, 400, 401, 403, 404, 500]) {
      final client = MockClient(
        (_) async => http.Response('private details', code),
      );
      try {
        await expectLater(
          fetch(client),
          throwsA(
            isA<SharedImageHttpException>().having(
              (error) => error.statusCode,
              'status',
              code,
            ),
          ),
        );
      } finally {
        client.close();
      }
    }
  });

  test('rejects invalid paths before sending any request', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected HTTP request'),
    );
    addTearDown(client.close);
    for (final badPath in [
      '$owner/pages/other.jpg',
      '$owner/pages/../$page.jpg',
      '$owner/pages/$page.jpg?x=y',
      '$owner/pages/$page.pdf',
    ]) {
      await expectLater(
        fetch(client, imagePath: badPath),
        throwsFormatException,
      );
    }
    await expectLater(
      fetch(client, storageUrl: 'http://test.example/storage/v1'),
      throwsFormatException,
    );
  });

  test('empty and oversized image responses are rejected', () async {
    final empty = MockClient((_) async => http.Response.bytes([], 200));
    addTearDown(empty.close);
    await expectLater(fetch(empty), throwsFormatException);
    final huge = MockClient(
      (_) async => http.Response.bytes(Uint8List(sharedImageMaxBytes + 1), 200),
    );
    addTearDown(huge.close);
    await expectLater(fetch(huge), throwsFormatException);
  });
}
