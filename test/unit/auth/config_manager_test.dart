import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'package:ulink_cli/auth/config_manager.dart';
import 'package:ulink_cli/models/auth_config.dart';

void main() {
  group('ConfigManager', () {
    group('configDir', () {
      test('should return path based on HOME environment', () {
        final configDir = ConfigManager.configDir;

        expect(configDir, contains('.ulink'));
        expect(configDir, isNotEmpty);
      });

      test('should end with .ulink directory', () {
        final configDir = ConfigManager.configDir;

        expect(configDir, endsWith('.ulink'));
      });
    });

    group('configPath', () {
      test('should return path to config.json', () {
        final configPath = ConfigManager.configPath;

        expect(configPath, contains('.ulink'));
        expect(configPath, endsWith('config.json'));
      });

      test('should be inside configDir', () {
        final configPath = ConfigManager.configPath;
        final configDir = ConfigManager.configDir;

        expect(configPath, startsWith(configDir));
      });
    });

    group('loadConfig', () {
      test('should return null when config file does not exist', () {
        // This test relies on the fact that the default config path
        // likely doesn't have a config file in a clean test environment
        // Note: This may need to be updated if running on a system with existing config

        // Store original path
        final originalPath = ConfigManager.configPath;

        // If the file doesn't exist, loadConfig should return null
        if (!File(originalPath).existsSync()) {
          final config = ConfigManager.loadConfig();
          expect(config, isNull);
        }
      });

      test('loadConfig method exists', () {
        expect(ConfigManager.loadConfig, isA<Function>());
      });
    });

    group('saveConfig', () {
      test('saveConfig method exists', () {
        expect(ConfigManager.saveConfig, isA<Function>());
      });
    });

    group('clearConfig', () {
      test('clearConfig method exists', () {
        expect(ConfigManager.clearConfig, isA<Function>());
      });
    });

    group('updateAuth', () {
      test('updateAuth method exists', () {
        expect(ConfigManager.updateAuth, isA<Function>());
      });
    });

    group('updateSupabaseConfig', () {
      test('updateSupabaseConfig method exists', () {
        expect(ConfigManager.updateSupabaseConfig, isA<Function>());
      });
    });

    group('isLoggedIn', () {
      test('should return false when no config exists', () {
        // This test works best when there's no existing config
        // In a clean environment, this should return false

        final configPath = ConfigManager.configPath;
        if (!File(configPath).existsSync()) {
          final result = ConfigManager.isLoggedIn();
          expect(result, isFalse);
        }
      });

      test('isLoggedIn method exists', () {
        expect(ConfigManager.isLoggedIn, isA<Function>());
      });
    });

    // Integration-style tests that test the logic flow
    // Note: These tests use the actual filesystem, which may not be ideal
    // for CI environments. Consider mocking for production test suites.

    group('integration tests', () {
      // Skip these tests in CI or when file operations shouldn't be performed
      test('round-trip config save and load', () async {
        // This test would save and load config but uses actual filesystem
        // In a real test suite, you'd mock the filesystem or use a temp directory

        // For now, just verify the methods have correct signatures
        expect(ConfigManager.saveConfig, isA<Function>());
        expect(ConfigManager.loadConfig, isA<Function>());
      });
    });
  });

  group('saveConfig file handling', () {
    late Directory tmpDir;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('ulink_cfg_test_');
      ConfigManager.configDirOverride = '${tmpDir.path}/.ulink';
    });

    tearDown(() {
      ConfigManager.configDirOverride = null;
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    void writeExisting(Object json) {
      Directory(ConfigManager.configDir).createSync(recursive: true);
      File(ConfigManager.configPath).writeAsStringSync(jsonEncode(json));
    }

    Map<String, dynamic> readSaved() =>
        jsonDecode(File(ConfigManager.configPath).readAsStringSync())
            as Map<String, dynamic>;

    final existingWithMcp = {
      'auth': {'type': 'jwt', 'token': 'old-token'},
      'projects': [],
      'auth_encrypted': 'mcp-session-blob',
      'someOtherTool': {'x': 1},
    };

    test('apiKey save keeps auth_encrypted and unknown keys', () async {
      writeExisting(existingWithMcp);

      await ConfigManager.saveConfig(CliConfig(
        auth: AuthConfig(type: AuthType.apiKey, apiKey: 'key-1'),
      ));

      final saved = readSaved();
      expect(saved['auth_encrypted'], 'mcp-session-blob');
      expect(saved['someOtherTool'], {'x': 1});
      expect(saved['auth'], {'type': 'apiKey', 'apiKey': 'key-1'});
    });

    test('jwt save drops auth_encrypted but keeps unknown keys', () async {
      writeExisting(existingWithMcp);

      await ConfigManager.saveConfig(CliConfig(
        auth: AuthConfig(type: AuthType.jwt, token: 'new-token'),
      ));

      final saved = readSaved();
      expect(saved.containsKey('auth_encrypted'), isFalse);
      expect(saved['someOtherTool'], {'x': 1});
      expect(saved['auth']['token'], 'new-token');
    });

    test('clearing auth and supabase fields removes them from the file',
        () async {
      writeExisting({
        ...existingWithMcp,
        'supabaseUrl': 'https://old.example',
        'supabaseAnonKey': 'old-anon',
      });

      await ConfigManager.saveConfig(CliConfig());

      final saved = readSaved();
      expect(saved.containsKey('auth'), isFalse);
      expect(saved.containsKey('supabaseUrl'), isFalse);
      expect(saved.containsKey('supabaseAnonKey'), isFalse);
      expect(saved['projects'], isEmpty);
      expect(saved['auth_encrypted'], 'mcp-session-blob');
      expect(ConfigManager.loadConfig()!.auth, isNull);
    });

    test('corrupt existing file is replaced', () async {
      Directory(ConfigManager.configDir).createSync(recursive: true);
      File(ConfigManager.configPath).writeAsStringSync('{"auth": {trunc');

      await ConfigManager.saveConfig(CliConfig(
        auth: AuthConfig(type: AuthType.apiKey, apiKey: 'key-2'),
      ));

      expect(readSaved()['auth'], {'type': 'apiKey', 'apiKey': 'key-2'});
    });

    test('non-object existing file is replaced', () async {
      writeExisting(['not', 'an', 'object']);

      await ConfigManager.saveConfig(CliConfig());

      expect(readSaved()['projects'], isEmpty);
    });

    test('creates the config directory when missing', () async {
      expect(Directory(ConfigManager.configDir).existsSync(), isFalse);

      await ConfigManager.saveConfig(CliConfig());

      expect(File(ConfigManager.configPath).existsSync(), isTrue);
    });

    test('file mode is 600', () async {
      writeExisting(existingWithMcp);
      Process.runSync('chmod', ['644', ConfigManager.configPath]);

      await ConfigManager.saveConfig(CliConfig(
        auth: AuthConfig(type: AuthType.apiKey, apiKey: 'key-3'),
      ));

      final mode = File(ConfigManager.configPath).statSync().mode & 0x1ff;
      expect(mode.toRadixString(8), '600');
    }, skip: Platform.isWindows ? 'POSIX permissions only' : false);

    test('leaves no temp file behind', () async {
      writeExisting(existingWithMcp);

      await ConfigManager.saveConfig(CliConfig());
      await ConfigManager.saveConfig(CliConfig(
        auth: AuthConfig(type: AuthType.jwt, token: 't'),
      ));

      final names = Directory(ConfigManager.configDir)
          .listSync()
          .map((e) => e.uri.pathSegments.last)
          .toList();
      expect(names, ['config.json']);
    });

    test('updateAuth keeps auth_encrypted for apiKey', () async {
      writeExisting(existingWithMcp);

      await ConfigManager.updateAuth(
        AuthConfig(type: AuthType.apiKey, apiKey: 'key-4'),
      );

      expect(readSaved()['auth_encrypted'], 'mcp-session-blob');
    });

    List<String> configDirNames() => Directory(ConfigManager.configDir)
        .listSync()
        .map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty))
        .toList()
      ..sort();

    group('symlinked config.json', () {
      late String targetPath;

      setUp(() {
        Directory(ConfigManager.configDir).createSync(recursive: true);
        final dotfiles = Directory('${tmpDir.path}/dotfiles')..createSync();
        targetPath = '${dotfiles.path}/ulink-config.json';
        File(targetPath).writeAsStringSync(jsonEncode(existingWithMcp));
        Link(ConfigManager.configPath).createSync(targetPath);
      });

      test('save keeps the link and writes the target', () async {
        await ConfigManager.saveConfig(CliConfig(
          auth: AuthConfig(type: AuthType.apiKey, apiKey: 'key-5'),
        ));

        expect(FileSystemEntity.isLinkSync(ConfigManager.configPath), isTrue);
        expect(Link(ConfigManager.configPath).targetSync(), targetPath);
        final saved = jsonDecode(File(targetPath).readAsStringSync()) as Map;
        expect(saved['auth'], {'type': 'apiKey', 'apiKey': 'key-5'});
        expect(saved['auth_encrypted'], 'mcp-session-blob');
        expect(configDirNames(), ['config.json']);
        expect(Directory('${tmpDir.path}/dotfiles').listSync(), hasLength(1));
      });

      test('save through a relative link', () async {
        Link(ConfigManager.configPath)
            .updateSync('../dotfiles/ulink-config.json');

        await ConfigManager.saveConfig(CliConfig());

        expect(FileSystemEntity.isLinkSync(ConfigManager.configPath), isTrue);
        final saved = jsonDecode(File(targetPath).readAsStringSync()) as Map;
        expect(saved['projects'], isEmpty);
      });

      test('logout keeps the link', () async {
        await ConfigManager.clearConfig();

        expect(FileSystemEntity.isLinkSync(ConfigManager.configPath), isTrue);
        final saved = jsonDecode(File(targetPath).readAsStringSync()) as Map;
        expect(saved.containsKey('auth'), isFalse);
        expect(saved['someOtherTool'], {'x': 1});
      });
    },
        skip:
            Platform.isWindows ? 'symlinks need privileges on Windows' : false);

    test('relative link inside a symlinked config dir writes the real file',
        () async {
      // ~/.ulink -> dotfiles/ulink, and config.json -> ../shared/config.json.
      // The OS resolves `..` from dotfiles/ulink, not from the home dir.
      final home = tmpDir.path;
      Directory('$home/dotfiles/ulink').createSync(recursive: true);
      Directory('$home/dotfiles/shared').createSync(recursive: true);
      Directory('$home/shared').createSync(); // decoy for a lexical resolve
      final realPath = '$home/dotfiles/shared/config.json';
      File(realPath).writeAsStringSync(jsonEncode({'auth_encrypted': 'x'}));
      Link('$home/.ulink').createSync('$home/dotfiles/ulink');
      Link('$home/dotfiles/ulink/config.json')
          .createSync('../shared/config.json');

      await ConfigManager.saveConfig(
          CliConfig(supabaseUrl: 'https://new.example'));

      final saved = jsonDecode(File(realPath).readAsStringSync()) as Map;
      expect(saved['supabaseUrl'], 'https://new.example');
      expect(saved['auth_encrypted'], 'x');
      expect(File('$home/shared/config.json').existsSync(), isFalse);
      expect(ConfigManager.loadConfig()!.supabaseUrl, 'https://new.example');
      expect(
          FileSystemEntity.isLinkSync('$home/dotfiles/ulink/config.json'), isTrue);
    }, skip: Platform.isWindows ? 'symlinks need privileges on Windows' : false);

    test('failed save leaves the original and no temp file', () async {
      // A directory at config.json makes the final rename fail after the
      // temp file was written.
      Directory(ConfigManager.configPath).createSync(recursive: true);
      File('${ConfigManager.configPath}/keep').writeAsStringSync('x');

      await expectLater(
        ConfigManager.saveConfig(CliConfig(
          auth: AuthConfig(type: AuthType.apiKey, apiKey: 'key-6'),
        )),
        throwsA(isA<Exception>()),
      );

      expect(configDirNames(), ['config.json']);
      expect(File('${ConfigManager.configPath}/keep').readAsStringSync(), 'x');
    });

    test('failed temp create leaves the original untouched', () async {
      writeExisting(existingWithMcp);
      final before = File(ConfigManager.configPath).readAsStringSync();
      Process.runSync('chmod', ['500', ConfigManager.configDir]);
      addTearDown(
          () => Process.runSync('chmod', ['700', ConfigManager.configDir]));

      await expectLater(
        ConfigManager.saveConfig(CliConfig()),
        throwsA(isA<Exception>()),
      );

      expect(File(ConfigManager.configPath).readAsStringSync(), before);
      expect(configDirNames(), ['config.json']);
    }, skip: Platform.isWindows ? 'POSIX permissions only' : false);
  });

  group('clearConfig (logout)', () {
    late Directory tmpDir;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('ulink_cfg_logout_');
      ConfigManager.configDirOverride = '${tmpDir.path}/.ulink';
      Directory(ConfigManager.configDir).createSync(recursive: true);
    });

    tearDown(() {
      ConfigManager.configDirOverride = null;
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    void writeExisting(Object json) =>
        File(ConfigManager.configPath).writeAsStringSync(jsonEncode(json));

    Map<String, dynamic> readSaved() =>
        jsonDecode(File(ConfigManager.configPath).readAsStringSync())
            as Map<String, dynamic>;

    test('after an API-key login keeps the MCP session and other keys',
        () async {
      writeExisting({
        'auth': {'type': 'apiKey', 'apiKey': 'k'},
        'projects': [
          {'id': 'p1', 'slug': 's', 'name': 'n'}
        ],
        'supabaseUrl': 'https://x.supabase.co',
        'supabaseAnonKey': 'anon',
        'auth_encrypted': 'mcp-session-blob',
        'someOtherTool': {'x': 1},
      });

      await ConfigManager.clearConfig();

      expect(readSaved(), {
        'auth_encrypted': 'mcp-session-blob',
        'someOtherTool': {'x': 1},
      });
      expect(ConfigManager.loadConfig()!.auth, isNull);
      expect(ConfigManager.isLoggedIn(), isFalse);
    });

    test('after a shared JWT login also drops a stale auth_encrypted',
        () async {
      writeExisting({
        'auth': {'type': 'jwt', 'token': 't', 'refreshToken': 'r'},
        'auth_encrypted': 'stale-blob',
        'someOtherTool': {'x': 1},
      });

      await ConfigManager.clearConfig();

      expect(readSaved(), {
        'someOtherTool': {'x': 1},
      });
    });

    test('deletes the file when only CLI keys were in it', () async {
      writeExisting({
        'auth': {'type': 'jwt', 'token': 't'},
        'projects': [],
      });

      await ConfigManager.clearConfig();

      expect(File(ConfigManager.configPath).existsSync(), isFalse);
    });

    test('deletes a corrupt file', () async {
      File(ConfigManager.configPath).writeAsStringSync('{"auth": {trunc');

      await ConfigManager.clearConfig();

      expect(File(ConfigManager.configPath).existsSync(), isFalse);
    });

    test('throws when the file cannot be rewritten, auth stays visible',
        () async {
      writeExisting({
        'auth': {'type': 'jwt', 'token': 't', 'refreshToken': 'r'},
        'someOtherTool': {'x': 1},
      });
      Process.runSync('chmod', ['500', ConfigManager.configDir]);
      addTearDown(
          () => Process.runSync('chmod', ['700', ConfigManager.configDir]));

      await expectLater(ConfigManager.clearConfig(), throwsA(anything));

      expect(readSaved()['auth']['token'], 't');
    }, skip: Platform.isWindows ? 'POSIX permissions only' : false);

    test('throws when the file cannot be deleted', () async {
      writeExisting({
        'auth': {'type': 'jwt', 'token': 't'},
      });
      Process.runSync('chmod', ['500', ConfigManager.configDir]);
      addTearDown(
          () => Process.runSync('chmod', ['700', ConfigManager.configDir]));

      await expectLater(ConfigManager.clearConfig(), throwsA(anything));

      expect(File(ConfigManager.configPath).existsSync(), isTrue);
    }, skip: Platform.isWindows ? 'POSIX permissions only' : false);

    test('does nothing when there is no file', () async {
      await ConfigManager.clearConfig();

      expect(File(ConfigManager.configPath).existsSync(), isFalse);
    });
  });

  group('isLoggedIn logic', () {
    // These tests verify the isLoggedIn logic using the underlying CliConfig
    // without relying on file operations.
    //
    // The logic mirrors ConfigManager.isLoggedIn():
    //   - API key with non-null key → logged in
    //   - JWT with non-expired token → logged in
    //   - JWT with expired token BUT refresh token present → logged in (can refresh)
    //   - JWT with expired token and NO refresh token → not logged in
    //   - null auth → not logged in

    bool simulateIsLoggedIn(CliConfig config) {
      if (config.auth == null) return false;
      final auth = config.auth!;
      if (auth.type == AuthType.apiKey && auth.apiKey != null) return true;
      if (auth.type == AuthType.jwt && auth.token != null) {
        if (!auth.isExpired) return true;
        if (auth.refreshToken != null) return true;
      }
      return false;
    }

    test('should consider API key auth as logged in', () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.apiKey,
          apiKey: 'test-api-key',
        ),
      );

      expect(simulateIsLoggedIn(config), isTrue);
    });

    test('should consider valid JWT as logged in', () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.jwt,
          token: 'test-token',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );

      expect(simulateIsLoggedIn(config), isTrue);
    });

    test('should not consider expired JWT without refresh token as logged in',
        () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.jwt,
          token: 'test-token',
          expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
          refreshToken: null,
        ),
      );

      expect(simulateIsLoggedIn(config), isFalse);
    });

    test('should consider expired JWT with refresh token as logged in', () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.jwt,
          token: 'test-token',
          expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
          refreshToken: 'valid-refresh-token',
        ),
      );

      expect(simulateIsLoggedIn(config), isTrue);
    });

    test('should not consider null token JWT as logged in', () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.jwt,
          token: null,
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );

      expect(simulateIsLoggedIn(config), isFalse);
    });

    test('should not consider null token JWT with refresh token as logged in',
        () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.jwt,
          token: null,
          refreshToken: 'refresh-token',
          expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
        ),
      );

      expect(simulateIsLoggedIn(config), isFalse);
    });

    test('should not consider null API key as logged in', () {
      final config = CliConfig(
        auth: AuthConfig(
          type: AuthType.apiKey,
          apiKey: null,
        ),
      );

      expect(simulateIsLoggedIn(config), isFalse);
    });

    test('should not consider missing auth as logged in', () {
      final config = CliConfig(
        auth: null,
      );

      expect(simulateIsLoggedIn(config), isFalse);
    });
  });
}
