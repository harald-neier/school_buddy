import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/cloud_config.dart';
import 'shared_image_request.dart';

/// The share policy authorizes only the authenticated object GET operation.
/// Do not use the generic SDK endpoint, a public URL or a signed URL here.
const sharedImageMaxBytes = 20 * 1024 * 1024;

class SharedImageHttpException implements Exception {
  const SharedImageHttpException(this.statusCode);
  final int statusCode;
}

/// The caller owns [httpClient] and closes it even on failure. Only the current
/// user's JWT and public project key are sent; no URL/token is persisted.
Future<Uint8List> downloadSharedImage({
  required http.Client httpClient,
  String storageUrl = cloudStorageUrl,
  String apiKey = publishableKey,
  required String accessToken,
  required Object? path,
  required Object? pageId,
  required String nonce,
}) async {
  final target = buildSharedImageRequest(
    storageUrl: storageUrl,
    apiKey: apiKey,
    accessToken: accessToken,
    path: path,
    pageId: pageId,
    nonce: nonce,
  );
  final request = http.Request('GET', target.uri)
    ..followRedirects = false
    ..headers.addAll(target.headers);
  final response = await httpClient
      .send(request)
      .timeout(const Duration(seconds: 35));
  if (response.statusCode != 200) {
    throw SharedImageHttpException(response.statusCode);
  }
  if ((response.contentLength ?? 0) > sharedImageMaxBytes) {
    throw const SharedImageFormatException(SharedImageProblem.oversized);
  }
  final builder = await response.stream
      .fold<BytesBuilder>(BytesBuilder(copy: false), (bytes, chunk) {
        if (bytes.length + chunk.length > sharedImageMaxBytes) {
          throw const SharedImageFormatException(SharedImageProblem.oversized);
        }
        return bytes..add(chunk);
      })
      .timeout(const Duration(seconds: 35));
  if (builder.isEmpty) {
    throw const SharedImageFormatException(SharedImageProblem.emptyResponse);
  }
  return builder.takeBytes();
}
