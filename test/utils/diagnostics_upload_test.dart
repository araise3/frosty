import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/utils/diagnostics_upload.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

void main() {
  group('diagnosticsLogPath', () {
    test('uses launch time and build number', () {
      expect(
        diagnosticsLogPath(
          DateTime(2026, 12, 5, 8, 3, 9),
          'Frosty 5.2.10 (10) on iPhone15,2, iOS 18.1',
        ),
        'logs/2026-12-05/080309-10.log',
      );
    });

    test('falls back to dev without a build number', () {
      expect(
        diagnosticsLogPath(DateTime(2026, 1, 2, 3, 4, 5), ''),
        'logs/2026-01-02/030405-dev.log',
      );
    });
  });

  group('defaultDiagnosticsRepo', () {
    test('derives the owner from the update feed', () {
      expect(
        defaultDiagnosticsRepo(
          'https://raw.githubusercontent.com/araise3/frosty/altstore/source.json',
        ),
        'araise3/frosty-diagnostics',
      );
    });

    test('null for other or missing feeds', () {
      expect(defaultDiagnosticsRepo(''), isNull);
      expect(defaultDiagnosticsRepo('https://example.com/a/b'), isNull);
    });
  });

  group('putGitHubFile', () {
    const url =
        'https://api.github.com/repos/me/logs/contents/logs/2026-12-05/a.log';
    late Dio dio;
    late DioAdapter adapter;

    Map<String, dynamic> body(String? sha) => {
      'message': 'Diagnostics logs/2026-12-05/a.log',
      'content': base64Encode(utf8.encode('hello')),
      'sha': ?sha,
    };

    Future<String> put({String? sha}) => putGitHubFile(
      dio: dio,
      repo: 'me/logs',
      token: 't0ken',
      path: 'logs/2026-12-05/a.log',
      content: 'hello',
      sha: sha,
    );

    setUp(() {
      dio = Dio();
      adapter = DioAdapter(dio: dio);
    });

    test('creates the file and returns its sha', () async {
      adapter.onPut(
        url,
        (server) => server.reply(201, {
          'content': {'sha': 'new'},
        }),
        data: body(null),
      );
      expect(await put(), 'new');
    });

    test('updates with the previous sha', () async {
      adapter.onPut(
        url,
        (server) => server.reply(200, {
          'content': {'sha': 'v2'},
        }),
        data: body('v1'),
      );
      expect(await put(sha: 'v1'), 'v2');
    });

    test('fetches the current sha and retries when stale', () async {
      adapter
        ..onPut(
          url,
          (server) => server.reply(409, {'message': 'conflict'}),
          data: body('stale'),
        )
        ..onGet(url, (server) => server.reply(200, {'sha': 'current'}))
        ..onPut(
          url,
          (server) => server.reply(200, {
            'content': {'sha': 'v3'},
          }),
          data: body('current'),
        );
      expect(await put(sha: 'stale'), 'v3');
    });

    test('rethrows other errors', () async {
      adapter.onPut(
        url,
        (server) => server.reply(401, {'message': 'Bad credentials'}),
        data: body(null),
      );
      await expectLater(
        put(),
        throwsA(
          isA<DioException>().having(
            (e) => describeUploadError(e),
            'description',
            'token rejected (401)',
          ),
        ),
      );
    });
  });

  test('describeUploadError never includes the token', () {
    final error = DioException(
      requestOptions: RequestOptions(
        path: '/',
        headers: {'Authorization': 'Bearer secret'},
      ),
      response: Response(
        requestOptions: RequestOptions(path: '/'),
        statusCode: 404,
      ),
    );
    expect(describeUploadError(error), isNot(contains('secret')));
    expect(describeUploadError(error), contains('404'));
  });
}
