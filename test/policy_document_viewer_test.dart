import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfx/pdfx.dart';
import 'package:travla_customer_app/core/auth/secure_token_store.dart';
import 'package:travla_customer_app/core/network/api_client.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/insurance/data/insurance_repository.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';
import 'package:travla_customer_app/features/insurance/presentation/vehicle_insurance_tab.dart';
import 'package:travla_customer_app/features/vehicles/data/document_file_repository.dart';
import 'package:travla_customer_app/features/vehicles/presentation/document_viewer_screen.dart';

final _png = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x06,
  0x62,
  0x4B,
  0x47,
  0x44,
  0x00,
  0xFF,
  0x00,
  0xFF,
  0x00,
  0xFF,
  0xA0,
  0xBD,
  0xA7,
  0x93,
  0x00,
  0x00,
  0x00,
  0x09,
  0x70,
  0x48,
  0x59,
  0x73,
  0x00,
  0x00,
  0x0B,
  0x13,
  0x00,
  0x00,
  0x0B,
  0x13,
  0x01,
  0x00,
  0x9A,
  0x9C,
  0x18,
  0x00,
  0x00,
  0x00,
  0x07,
  0x74,
  0x49,
  0x4D,
  0x45,
  0x07,
  0xE6,
  0x03,
  0x10,
  0x17,
  0x07,
  0x1D,
  0x2E,
  0x5E,
  0x30,
  0x9B,
  0x00,
  0x00,
  0x00,
  0x0B,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xD7,
  0x63,
  0x60,
  0x00,
  0x02,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0xE2,
  0x26,
  0x05,
  0x9B,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _Tokens implements SecureTokenStore {
  @override
  Future<String?> read() async => 'test-session';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Transport implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  bool redirect = false;
  Uint8List bytes = _png;
  String type = 'application/octet-stream';
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return redirect
        ? ResponseBody.fromBytes(
            [],
            302,
            headers: {
              'location': ['https://storage.example.test/signed?token=opaque'],
            },
          )
        : ResponseBody.fromBytes(
            bytes,
            200,
            headers: {
              'content-type': [type],
            },
          );
  }

  @override
  void close({bool force = false}) {}
}

class _Files implements DocumentFileRepository {
  final sources = <DocumentFileSource>[];
  bool fail = false;
  bool expired = false;
  @override
  Future<DocumentFile> load(
    DocumentFileSource source, {
    CancelToken? cancelToken,
  }) async {
    sources.add(source);
    if (expired && source.url.contains('old')) {
      throw DioException(
        requestOptions: RequestOptions(path: source.url),
        response: Response(
          requestOptions: RequestOptions(path: source.url),
          statusCode: 403,
        ),
        type: DioExceptionType.badResponse,
      );
    }
    if (fail) throw Exception('offline');
    return DocumentFile(bytes: _png, kind: DocumentFileKind.image);
  }

  @override
  void dispose() {}
}

void main() {
  test(
    'Extensionless files are classified by signature, content type or supplied MIME',
    () {
      expect(
        detectDocumentKind(Uint8List.fromList(utf8.encode('%PDF-1.7\n...'))),
        DocumentFileKind.pdf,
      );
      expect(detectDocumentKind(_png), DocumentFileKind.image);
      expect(
        detectDocumentKind(
          Uint8List.fromList([0, 1]),
          declaredMimeType: 'application/pdf',
        ),
        DocumentFileKind.pdf,
      );
      expect(
        detectDocumentKind(Uint8List.fromList([0, 1]), mimeType: 'image/jpeg'),
        DocumentFileKind.image,
      );
      expect(
        detectDocumentKind(
          Uint8List.fromList(utf8.encode('<html>Login</html>')),
          mimeType: 'text/html',
          declaredMimeType: 'application/pdf',
        ),
        DocumentFileKind.unsupported,
      );
    },
  );

  test(
    'Authenticated extensionless image/PDF downloads preserve the signed query',
    () async {
      final transport = _Transport();
      final client = ApiClient(_Tokens())..dio.httpClientAdapter = transport;
      final repository = DocumentFileRepository(client);
      addTearDown(repository.dispose);
      addTearDown(() => client.dio.close());
      final image = await repository.load(
        const DocumentFileSource(
          url: '/api/v1/policies/1/document?signature=opaque',
        ),
      );
      expect(image.kind, DocumentFileKind.image);
      expect(
        transport.requests.single.headers['Authorization'],
        'Bearer test-session',
      );
      expect(
        transport.requests.single.uri.queryParameters['signature'],
        'opaque',
      );
      transport.bytes = Uint8List.fromList(utf8.encode('%PDF-1.7\n...'));
      final pdf = await repository.load(
        const DocumentFileSource(url: '/api/v1/policies/2/document'),
      );
      expect(pdf.kind, DocumentFileKind.pdf);
    },
  );

  test('Storage redirects do not receive the Travla session', () async {
    final apiTransport = _Transport()..redirect = true;
    final storageTransport = _Transport();
    final client = ApiClient(_Tokens())..dio.httpClientAdapter = apiTransport;
    final storage = Dio()..httpClientAdapter = storageTransport;
    final repository = DocumentFileRepository(client, storageClient: storage);
    addTearDown(repository.dispose);
    addTearDown(() => client.dio.close());
    await repository.load(
      const DocumentFileSource(url: '/api/v1/policies/1/document'),
    );
    expect(
      apiTransport.requests.single.headers['Authorization'],
      'Bearer test-session',
    );
    expect(
      storageTransport.requests.single.headers.containsKey('Authorization'),
      false,
    );
    expect(
      storageTransport.requests.single.uri.queryParameters['token'],
      'opaque',
    );
  });

  testWidgets(
    'Extensionless image opens in-app and a failed download can retry',
    (tester) async {
      final files = _Files()..fail = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [documentFileRepositoryProvider.overrideWithValue(files)],
          child: const MaterialApp(
            home: DocumentViewerScreen(
              url: '/signed/document',
              title: 'Certificate',
              mimeType: 'image/png',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('This document could not be opened. Please try again.'),
        findsOneWidget,
      );
      files.fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(_png),
          tester.element(find.byType(Scaffold).first),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PhotoView), findsOneWidget);
      expect(files.sources, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Expired signed link refreshes the source before retrying', (
    tester,
  ) async {
    final files = _Files()..expired = true;
    var refreshes = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [documentFileRepositoryProvider.overrideWithValue(files)],
        child: MaterialApp(
          home: DocumentViewerScreen(
            url: '/old-link',
            title: 'Certificate',
            mimeType: 'image/png',
            refreshSource: () async {
              refreshes++;
              return const DocumentFileSource(
                url: '/fresh-link',
                mimeType: 'image/png',
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(files.sources.map((source) => source.url), [
      '/old-link',
      '/fresh-link',
    ]);
    expect(find.byType(PhotoView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final expired in [false, true]) {
    testWidgets('Policy certificate opens with MIME, expired=$expired', (
      tester,
    ) async {
      final files = _Files();
      final policy = InsurancePolicy.fromJson({
        'id': 'p1',
        'vehicle_id': 'v1',
        'provider': 'Insurer',
        'policy_number': 'P001',
        'status': expired ? 'EXPIRED' : 'ACTIVE',
        'is_expired': expired,
        'has_document': true,
        'document_url': '/api/v1/insurance/policies/p1/document?signature=test',
        'document_mime': 'image/png',
        'coverage_label': 'Comprehensive',
      });
      final insurance = VehicleInsurance(
        verification: InsuranceVerification.fromJson({}),
        policies: [policy],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentFileRepositoryProvider.overrideWithValue(files),
            vehicleInsuranceProvider(
              'v1',
            ).overrideWith((ref) async => insurance),
            claimsListProvider.overrideWith((ref) async => []),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: VehicleInsuranceTab(vehicleId: 'v1'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final certificate = find.bySemanticsLabel('View insurance certificate');
      await tester.ensureVisible(certificate);
      await tester.pumpAndSettle();
      await tester.tap(certificate);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DocumentViewerScreen>(find.byType(DocumentViewerScreen))
            .mimeType,
        'image/png',
      );
      expect(find.byType(PhotoView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
