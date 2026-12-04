import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:travla_customer_app/core/auth/auth_controller.dart';
import 'package:travla_customer_app/core/network/api_client.dart';

enum DocumentFileKind { pdf, image, unsupported }

class DocumentFileSource {
  const DocumentFileSource({required this.url, this.mimeType});
  final String url;
  final String? mimeType;
}

class DocumentFile {
  const DocumentFile({required this.bytes, required this.kind});
  final Uint8List bytes;
  final DocumentFileKind kind;
}

/// Downloads PDFs and images alike. Same-origin documents use the app session;
/// signed storage URLs and cross-origin redirects never receive that session.
class DocumentFileRepository {
  DocumentFileRepository(this._apiClient, {Dio? storageClient})
    : _storage =
          storageClient ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final ApiClient _apiClient;
  final Dio _storage;

  void dispose() => _storage.close();

  Future<DocumentFile> load(
    DocumentFileSource source, {
    CancelToken? cancelToken,
  }) async {
    final base = Uri.parse(
      '${_apiClient.dio.options.baseUrl.replaceFirst(RegExp(r'/+$'), '')}/',
    );
    var uri = base.resolve(source.url.trim());
    for (var redirects = 0; redirects <= 5; redirects++) {
      if (uri.scheme != 'https' && uri.scheme != 'http') {
        throw const FormatException('Unsupported document address');
      }
      final client = uri.origin == base.origin ? _apiClient.dio : _storage;
      final response = await client.get<List<int>>(
        uri.toString(),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: false,
          headers: const {'Accept': '*/*'},
          validateStatus: (status) =>
              status != null &&
              ((status >= 200 && status < 300) ||
                  [301, 302, 303, 307, 308].contains(status)),
        ),
      );
      if ([301, 302, 303, 307, 308].contains(response.statusCode)) {
        final location = response.headers.value('location');
        if (location == null) {
          throw const FormatException('Missing document redirect');
        }
        uri = uri.resolve(location);
        continue;
      }
      final bytes = Uint8List.fromList(response.data ?? const []);
      if (bytes.isEmpty) throw const FormatException('Empty document');
      return DocumentFile(
        bytes: bytes,
        kind: detectDocumentKind(
          bytes,
          mimeType: response.headers.value('content-type'),
          declaredMimeType: source.mimeType,
          path: uri.path,
        ),
      );
    }
    throw const FormatException('Too many document redirects');
  }
}

DocumentFileKind detectDocumentKind(
  Uint8List bytes, {
  String? mimeType,
  String? declaredMimeType,
  String? path,
}) {
  bool starts(List<int> prefix) =>
      bytes.length >= prefix.length &&
      List.generate(
        prefix.length,
        (i) => bytes[i] == prefix[i],
      ).every((value) => value);
  // Prefer the actual bytes over a missing/stale extension or metadata.
  if (String.fromCharCodes(bytes.take(1024)).contains('%PDF-')) {
    return DocumentFileKind.pdf;
  }
  if (starts([137, 80, 78, 71, 13, 10, 26, 10]) ||
      starts([255, 216, 255]) ||
      starts([71, 73, 70, 56]) ||
      starts([66, 77]) ||
      (bytes.length >= 12 &&
          String.fromCharCodes(bytes.take(4)) == 'RIFF' &&
          String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP')) {
    return DocumentFileKind.image;
  }
  final type = mimeType?.split(';').first.trim().toLowerCase() ?? '';
  if (type.contains('json') || type == 'text/html') {
    return DocumentFileKind.unsupported;
  }
  for (final mime in [
    type,
    declaredMimeType?.split(';').first.trim().toLowerCase() ?? '',
  ]) {
    if (mime == 'application/pdf') return DocumentFileKind.pdf;
    if (mime.startsWith('image/') && mime != 'image/svg+xml') {
      return DocumentFileKind.image;
    }
  }
  final extension = (path ?? '').toLowerCase();
  if (extension.endsWith('.pdf')) return DocumentFileKind.pdf;
  if (RegExp(r'\.(png|jpe?g|gif|webp|bmp)$').hasMatch(extension)) {
    return DocumentFileKind.image;
  }
  return DocumentFileKind.unsupported;
}

final documentFileRepositoryProvider = Provider<DocumentFileRepository>((ref) {
  final repository = DocumentFileRepository(ref.watch(apiClientProvider));
  ref.onDispose(repository.dispose);
  return repository;
});
