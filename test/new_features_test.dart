// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:offline_first_cache/offline_first_cache.dart';

late Directory _testDir;

Future<void> _initHive() async {
  _testDir = await Directory.systemTemp.createTemp('new_features_test_');
  Hive.init(_testDir.path);
  if (!Hive.isAdapterRegistered(0)) {
    Hive.registerAdapter(PendingRequestAdapter());
  }
  if (!Hive.isAdapterRegistered(1)) {
    Hive.registerAdapter(CachedItemAdapter());
  }
  if (!Hive.isAdapterRegistered(2)) {
    Hive.registerAdapter(DeadLetterRequestAdapter());
  }
}

Future<void> _tearDownHive() async {
  await Hive.close();
  if (_testDir.existsSync()) {
    await _testDir.delete(recursive: true);
  }
}

void _mockConnectivity() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity'),
    (call) async {
      if (call.method == 'check') return ['wifi'];
      return null;
    },
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
    (call) async {
      if (call.method == 'listen') return null;
      if (call.method == 'cancel') return null;
      return null;
    },
  );
}

class TestMockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  TestMockAdapter(this.onFetch);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options);

  @override
  void close({bool force = false}) {}
}

class FakeConnectivity extends Fake implements Connectivity {
  final StreamController<List<ConnectivityResult>> controller;
  FakeConnectivity(this.controller);

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async =>
      [ConnectivityResult.wifi];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      controller.stream;
}

class FakeOfflineHttpClient extends Fake implements OfflineHttpClient {
  @override
  bool isOnline = true;

  @override
  int queueLength = 0;

  final controller = StreamController<OfflineEvent>.broadcast();

  @override
  Stream<OfflineEvent> get events => controller.stream;

  void emit(OfflineEvent event) {
    controller.add(event);
  }

  void close() {
    controller.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    _mockConnectivity();
    await _initHive();
  });
  tearDownAll(_tearDownHive);

  group('HTTP CacheControl Parser', () {
    test('parses max-age, stale-while-revalidate, and public/private', () {
      final cc = CacheControl.parse(
        'public, max-age=3600, stale-while-revalidate=120',
      );
      expect(cc, isNotNull);
      expect(cc!.maxAgeSeconds, equals(3600));
      expect(cc.staleWhileRevalidateSeconds, equals(120));
      expect(cc.isPublic, isTrue);
      expect(cc.noStore, isFalse);
      expect(cc.noCache, isFalse);
    });

    test('parses no-store, no-cache, and must-revalidate', () {
      final cc = CacheControl.parse('no-store, no-cache, must-revalidate');
      expect(cc, isNotNull);
      expect(cc!.noStore, isTrue);
      expect(cc.noCache, isTrue);
      expect(cc.mustRevalidate, isTrue);
      expect(cc.maxAgeSeconds, isNull);
    });

    test('computes effective TTL subtracting Age header', () {
      final cc = CacheControl.parse('max-age=600');
      expect(cc, isNotNull);
      expect(cc!.computeTtlSeconds(ageHeader: '100'), equals(500));
      // Age exceeding max-age should bottom out at 0
      expect(cc.computeTtlSeconds(ageHeader: '700'), equals(0));
    });

    test('returns null on empty or whitespace header', () {
      expect(CacheControl.parse(null), isNull);
      expect(CacheControl.parse('   '), isNull);
    });
  });

  group('OfflineFile and MultipartQueueHelper', () {
    late File tempFile;

    setUp(() {
      tempFile = File(
          '${_testDir.path}/test_upload_${DateTime.now().millisecondsSinceEpoch}.txt');
      tempFile.writeAsStringSync('Hello Offline Multipart!');
    });

    test('creates and parses queued multipart body', () {
      final offlineFile = OfflineFile(
        key: 'document',
        path: tempFile.path,
        filename: 'custom_doc.txt',
        contentType: 'text/plain',
      );
      expect(offlineFile.exists, isTrue);

      final body = MultipartQueueHelper.createQueuedBody(
        fields: {'userId': 'user_123', 'description': 'Tax Document'},
        files: [offlineFile],
      );

      expect(MultipartQueueHelper.isMultipartBody(body), isTrue);
      expect(
          body[MultipartQueueHelper.fieldsKey]['userId'], equals('user_123'));
    });

    test('rebuilds FormData successfully when file exists on disk', () async {
      final offlineFile = OfflineFile(
        key: 'file',
        path: tempFile.path,
        filename: 'file.txt',
      );

      final body = MultipartQueueHelper.createQueuedBody(
        fields: {'caption': 'Profile pic'},
        files: [offlineFile],
      );

      final formData = await MultipartQueueHelper.rebuildFormData(body);
      expect(
          formData.fields
              .any((f) => f.key == 'caption' && f.value == 'Profile pic'),
          isTrue);
      expect(formData.files.length, equals(1));
      expect(formData.files.first.key, equals('file'));
      expect(formData.files.first.value.filename, equals('file.txt'));
    });

    test('throws FileSystemException when queued file is missing', () async {
      final offlineFile = OfflineFile(
        key: 'doc',
        path: '${_testDir.path}/non_existent_file.png',
      );

      final body = MultipartQueueHelper.createQueuedBody(files: [offlineFile]);
      expect(
        () => MultipartQueueHelper.rebuildFormData(body),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('OfflineHttpClient with Cache-Control headers', () {
    int testIndex = 0;

    Future<OfflineHttpClient> buildClient(HttpClientAdapter adapter) async {
      testIndex++;
      final dio = Dio(BaseOptions(baseUrl: 'https://api.test'));
      dio.httpClientAdapter = adapter;

      final client = OfflineHttpClient(
        dio,
        logger: SilentOfflineLogger(),
        config:
            const OfflineClientConfig(defaultCacheTtl: Duration(minutes: 60)),
      );

      await client.init(
        hivePath: _testDir.path,
        encryptionKey: Uint8List(32),
        boxPrefix: 'cc_test_${testIndex}_',
      );

      return client;
    }

    test('does not cache response when Cache-Control is no-store', () async {
      final adapter = TestMockAdapter((options) async {
        return ResponseBody.fromString(
          jsonEncode({'message': 'secret'}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
            'cache-control': ['no-store, private'],
          },
        );
      });

      final client = await buildClient(adapter);
      final res = await client.get('/confidential');
      expect(res.statusCode, equals(200));
      expect(client.cacheSize, equals(0)); // no-store skipped caching!
      await client.dispose();
    });

    test('uses Cache-Control max-age as TTL', () async {
      final adapter = TestMockAdapter((options) async {
        return ResponseBody.fromString(
          jsonEncode({
            'items': [1, 2, 3]
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
            'cache-control': ['public, max-age=180'],
          },
        );
      });

      final client = await buildClient(adapter);
      final res = await client.get('/products');
      expect(res.statusCode, equals(200));
      expect(client.cacheSize, equals(1));

      final cached = client.readCache('https://api.test/products');
      expect(cached, isNotNull);
      await client.dispose();
    });

    test('postMultipart queues when network error occurs', () async {
      final tempFile = File(
        '${_testDir.path}/multipart_test_${DateTime.now().millisecondsSinceEpoch}.txt',
      )..writeAsStringSync('Multipart Offline Test');

      final offlineFile = OfflineFile(
        key: 'receipt',
        path: tempFile.path,
        filename: 'receipt.txt',
      );

      final adapter = TestMockAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });

      final client = await buildClient(adapter);
      final res = await client.postMultipart(
        '/uploads',
        fields: {'orderId': 'ord_999'},
        files: [offlineFile],
      );

      expect(res.statusCode, equals(202));
      expect(res.data['_offline_queued'], isTrue);
      expect(client.queueLength, equals(1));

      final queued = client.queueBox.values.first;
      expect(queued.body[MultipartQueueHelper.markerKey], isTrue);
      expect(
        queued.body[MultipartQueueHelper.fieldsKey]['orderId'],
        equals('ord_999'),
      );

      await client.dispose();
    });
  });

  group('Offline Widgets Tests', () {
    late FakeOfflineHttpClient mockClient;

    setUp(() {
      mockClient = FakeOfflineHttpClient();
    });

    tearDown(() {
      mockClient.close();
    });

    testWidgets('OfflineBuilder builds with initial state', (tester) async {
      mockClient.isOnline = true;
      mockClient.queueLength = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: OfflineBuilder(
            client: mockClient,
            builder: (context, isOnline, pendingCount, child) {
              return Text('Online: $isOnline, Queue: $pendingCount');
            },
          ),
        ),
      );

      expect(find.text('Online: true, Queue: 0'), findsOneWidget);
    });

    testWidgets('QueueBadge renders count and hides when 0', (tester) async {
      mockClient.queueLength = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: QueueBadge(
            client: mockClient,
            child: const Text('Action'),
          ),
        ),
      );

      expect(find.text('Action'), findsOneWidget);
      expect(find.text('0'), findsNothing);

      mockClient.queueLength = 5;
      mockClient.emit(
        RequestQueuedEvent(
          requestId: '1',
          method: 'POST',
          url: '/test',
          priority: 1,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('5'), findsOneWidget);
    });

    testWidgets('SyncStatusBanner renders offline text when offline',
        (tester) async {
      mockClient.isOnline = false;
      mockClient.queueLength = 2;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SyncStatusBanner(client: mockClient),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Offline • 2 changes queued'), findsOneWidget);
    });
  });
}
