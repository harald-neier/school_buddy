import '../../core/cloud_config.dart';

// Fixed diagnostic codes; never include private paths, headers or URLs.
enum SharedImageProblem {
  missingPath,
  missingPageId,
  invalidPath,
  invalidStorageUrl,
  missingApiKey,
  missingAccessToken,
  missingNonce,
  oversized,
  emptyResponse,
}

class SharedImageFormatException extends FormatException {
  const SharedImageFormatException(this.problem)
    : super('Invalid shared image request or response');
  final SharedImageProblem problem;
}

class SharedImageRequest {
  const SharedImageRequest(this.uri, this.headers);
  final Uri uri;
  final Map<String, String> headers;
}

/// Pure request builder: use the same public config as Supabase.initialize,
/// not the SDK header map (which need not contain the API key that the SDK
/// adds to requests in its authenticated HTTP client).
SharedImageRequest buildSharedImageRequest({
  String storageUrl = cloudStorageUrl,
  String apiKey = publishableKey,
  required String accessToken,
  required Object? path,
  required Object? pageId,
  required String nonce,
}) {
  if (path is! String || path.isEmpty) {
    throw const SharedImageFormatException(SharedImageProblem.missingPath);
  }
  if (pageId is! String || pageId.isEmpty) {
    throw const SharedImageFormatException(SharedImageProblem.missingPageId);
  }
  final uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  final parts = path.split('/');
  if (parts.length != 3 ||
      !uuid.hasMatch(parts[0]) ||
      parts[1] != 'pages' ||
      !uuid.hasMatch(pageId) ||
      ![
        'jpg',
        'jpeg',
        'png',
        'webp',
      ].any((ext) => parts[2] == '$pageId.$ext')) {
    throw const SharedImageFormatException(SharedImageProblem.invalidPath);
  }
  final base = Uri.tryParse(storageUrl);
  if (base == null ||
      base.scheme != 'https' ||
      base.host.isEmpty ||
      base.userInfo.isNotEmpty ||
      base.hasQuery ||
      base.hasFragment) {
    throw const SharedImageFormatException(
      SharedImageProblem.invalidStorageUrl,
    );
  }
  if (apiKey.trim().isEmpty) {
    throw const SharedImageFormatException(SharedImageProblem.missingApiKey);
  }
  if (accessToken.trim().isEmpty) {
    throw const SharedImageFormatException(
      SharedImageProblem.missingAccessToken,
    );
  }
  if (nonce.isEmpty) {
    throw const SharedImageFormatException(SharedImageProblem.missingNonce);
  }
  final uri = base.replace(
    pathSegments: [
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      'object',
      'authenticated',
      'notebook-pages',
      ...parts,
    ],
    // Avoid reusing a URL that may still have a cached image after revocation.
    queryParameters: {'cacheNonce': nonce},
  );
  return SharedImageRequest(uri, {
    'apikey': apiKey,
    'Authorization': 'Bearer $accessToken',
  });
}
