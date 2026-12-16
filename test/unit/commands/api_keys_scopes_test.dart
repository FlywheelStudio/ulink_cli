import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:ulink_cli/api/ulink_api_client.dart';
import 'package:ulink_cli/commands/api_keys_command.dart';

const _baseUrl = 'https://api.test';

void main() {
  late List<http.Request> requests;
  late Map<String, dynamic> createResponse;
  late MockClient mockClient;

  setUp(() {
    requests = [];
    createResponse = {'id': 'k1', 'name': 'app', 'key': 'secret'};
    mockClient = MockClient((request) async {
      requests.add(request);
      if (request.method == 'POST') {
        return http.Response(jsonEncode(createResponse), 201);
      }
      return http.Response(jsonEncode([]), 200);
    });
  });

  Future<T> withMock<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => mockClient);

  ULinkApiClient jwtClient() => ULinkApiClient(
      baseUrl: _baseUrl, jwtToken: 'jwt-token', configLoader: () => null);

  group('ULinkApiClient.createApiKey scopes', () {
    test('sends no scopes field by default', () async {
      await withMock(() => jwtClient().createApiKey('p1', 'app'));
      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single.body) as Map;
      expect(body, {'name': 'app'});
      expect(body.containsKey('scopes'), isFalse);
    });

    test('sends the given scopes', () async {
      await withMock(
          () => jwtClient().createApiKey('p1', 'app', scopes: ['sdk']));
      final body = jsonDecode(requests.single.body) as Map;
      expect(body, {
        'name': 'app',
        'scopes': ['sdk'],
      });
    });
  });

  group('ApiKeysCommand create', () {
    final command = ApiKeysCommand(
      baseUrl: _baseUrl,
      clientFactory: (_) => ULinkApiClient(
          baseUrl: _baseUrl, jwtToken: 'jwt-token', configLoader: () => null),
    );

    test('--sdk-only sends scopes ["sdk"]', () async {
      createResponse['scopes'] = ['sdk'];
      final result = await withMock(() => command.run(ApiKeysOptions(
          action: 'create', name: 'app', projectId: 'p1', sdkOnly: true)));
      expect(result.exitCode, 0);
      final body = jsonDecode(requests.single.body) as Map;
      expect(body['scopes'], ['sdk']);
    });

    test('without --sdk-only sends no scopes field', () async {
      final result = await withMock(() => command
          .run(ApiKeysOptions(action: 'create', name: 'app', projectId: 'p1')));
      expect(result.exitCode, 0);
      final body = jsonDecode(requests.single.body) as Map;
      expect(body.containsKey('scopes'), isFalse);
    });

    test('--sdk-only against a server without scopes still succeeds', () async {
      // createResponse has no `scopes`: an older server dropped the field.
      final result = await withMock(() => command.run(ApiKeysOptions(
          action: 'create', name: 'app', projectId: 'p1', sdkOnly: true)));
      expect(result.exitCode, 0);
    });

    group('unconfirmed SDK-only warning', () {
      late List<String> warnings;
      late ApiKeysCommand warnCommand;

      setUp(() {
        warnings = [];
        warnCommand = ApiKeysCommand(
          baseUrl: _baseUrl,
          clientFactory: (_) => ULinkApiClient(
              baseUrl: _baseUrl,
              jwtToken: 'jwt-token',
              configLoader: () => null),
          warn: warnings.add,
        );
      });

      Future<void> create({required bool sdkOnly, bool json = false}) async {
        final result = await withMock(() => warnCommand.run(ApiKeysOptions(
            action: 'create',
            name: 'app',
            projectId: 'p1',
            sdkOnly: sdkOnly,
            json: json)));
        expect(result.exitCode, 0);
      }

      test('warns when the response has no scopes', () async {
        await create(sdkOnly: true);
        expect(warnings, hasLength(1));
        expect(warnings.single, contains('did not confirm an SDK-only key'));
      });

      test('warns when the response is a full key', () async {
        createResponse['scopes'] = ['sdk', 'links'];
        await create(sdkOnly: true);
        expect(warnings, hasLength(1));
      });

      test('does not warn when the server confirms ["sdk"]', () async {
        createResponse['scopes'] = ['sdk'];
        await create(sdkOnly: true);
        expect(warnings, isEmpty);
      });

      test('does not warn without --sdk-only', () async {
        await create(sdkOnly: false);
        expect(warnings, isEmpty);
      });

      test('warns in --json mode too', () async {
        await create(sdkOnly: true, json: true);
        expect(warnings, hasLength(1));
      });
    });
  });

  group('ApiKeysCommand.scopeLabel', () {
    test('labels the known scope sets', () {
      expect(
          ApiKeysCommand.scopeLabel(['sdk', 'links']), 'Full (SDK and links)');
      expect(
          ApiKeysCommand.scopeLabel(['links', 'sdk']), 'Full (SDK and links)');
      expect(ApiKeysCommand.scopeLabel(['sdk']), 'SDK only');
      expect(ApiKeysCommand.scopeLabel(['links']), 'Links only');
    });

    test('returns null when the field is missing or not a list', () {
      expect(ApiKeysCommand.scopeLabel(null), isNull);
      expect(ApiKeysCommand.scopeLabel('sdk'), isNull);
    });

    test('shows unknown values as they are', () {
      expect(ApiKeysCommand.scopeLabel(['sdk', 'admin']), 'sdk, admin');
      expect(ApiKeysCommand.scopeLabel([]), '-');
    });
  });

  group('ApiKeysCommand.keyDetailLines', () {
    test('shows scope and last used when present', () {
      final lines = ApiKeysCommand.keyDetailLines({
        'id': 'k1',
        'prefix': 'ulk_abc',
        'createdAt': '2026-12-01T00:00:00Z',
        'scopes': ['sdk'],
        'lastUsedAt': '2026-12-15T10:00:00Z',
      });
      expect(lines, contains('scope:     SDK only'));
      expect(lines, contains('last used: 2026-12-15T10:00:00Z'));
    });

    test('prints "-" for a null lastUsedAt', () {
      final lines = ApiKeysCommand.keyDetailLines({
        'id': 'k1',
        'scopes': ['sdk', 'links'],
        'lastUsedAt': null,
      });
      expect(lines, contains('scope:     Full (SDK and links)'));
      expect(lines, contains('last used: -'));
    });

    test('omits scope and last used for an older server', () {
      final lines = ApiKeysCommand.keyDetailLines({
        'id': 'k1',
        'prefix': 'ulk_abc',
        'createdAt': '2026-12-01T00:00:00Z',
      });
      expect(lines, [
        'key:       ulk_abc…',
        'id:        k1',
        'created:   2026-12-01T00:00:00Z',
      ]);
    });
  });
}
