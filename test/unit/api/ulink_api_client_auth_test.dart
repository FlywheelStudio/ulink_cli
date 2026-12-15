import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:ulink_cli/api/ulink_api_client.dart';
import 'package:ulink_cli/models/auth_config.dart';

const _baseUrl = 'https://api.test';

CliConfig _keyOnlyConfig() => CliConfig(
      auth: AuthConfig(type: AuthType.apiKey, apiKey: 'stored-key'),
    );

CliConfig _jwtConfig() => CliConfig(
      auth: AuthConfig(
        type: AuthType.jwt,
        token: 'jwt-token',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );

void main() {
  late List<http.Request> requests;
  late MockClient mockClient;

  setUp(() {
    requests = [];
    mockClient = MockClient((request) async {
      requests.add(request);
      return http.Response(jsonEncode([]), 200);
    });
  });

  Future<T> withMock<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => mockClient);

  group('ULinkApiClient auth with a key-only session', () {
    test('getProjects fails with a sign-in message and sends no request',
        () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        configLoader: _keyOnlyConfig,
      );

      await expectLater(
        withMock(client.getProjects),
        throwsA(isA<SignInRequiredException>().having(
          (e) => e.toString(),
          'message',
          allOf(contains('Listing projects requires a signed-in user'),
              contains('ulink login')),
        )),
      );
      expect(requests, isEmpty);
    });

    test('listApiKeys with --api-key fails with a sign-in message', () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        apiKey: 'flag-key',
        configLoader: () => null,
      );

      await expectLater(
        withMock(() => client.listApiKeys('p1')),
        throwsA(isA<SignInRequiredException>()),
      );
      expect(requests, isEmpty);
    });

    test('getProjectConfig fails with a sign-in message', () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        configLoader: _keyOnlyConfig,
      );

      await expectLater(
        withMock(() => client.getProjectConfig('p1')),
        throwsA(isA<SignInRequiredException>()),
      );
      expect(requests, isEmpty);
    });

    test('getProjectDomains surfaces the sign-in error instead of []',
        () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        configLoader: _keyOnlyConfig,
      );

      await expectLater(
        withMock(() => client.getProjectDomains('p1')),
        throwsA(isA<SignInRequiredException>()),
      );
    });

    test('postVerificationResults still sends the API key', () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        configLoader: _keyOnlyConfig,
      );

      await withMock(() => client.postVerificationResults('p1', {}));

      expect(requests, hasLength(1));
      expect(
          requests.single.url.path, '/projects/p1/onboarding/cli-verification');
      expect(requests.single.headers['x-app-key'], 'stored-key');
      expect(requests.single.headers['Authorization'], isNull);
    });
  });

  group('ULinkApiClient auth with a signed-in session', () {
    test('getProjects sends the JWT, not the key, even with --api-key',
        () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        apiKey: 'flag-key',
        configLoader: _jwtConfig,
      );

      await withMock(client.getProjects);

      expect(requests, hasLength(1));
      expect(requests.single.headers['Authorization'], 'Bearer jwt-token');
      expect(requests.single.headers['x-app-key'], isNull);
    });

    test('postVerificationResults sends the JWT', () async {
      final client = ULinkApiClient(
        baseUrl: _baseUrl,
        configLoader: _jwtConfig,
      );

      await withMock(() => client.postVerificationResults('p1', {}));

      expect(requests.single.headers['Authorization'], 'Bearer jwt-token');
      expect(requests.single.headers['x-app-key'], isNull);
    });
  });
}
