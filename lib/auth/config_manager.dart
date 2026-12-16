import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as path;
import '../models/auth_config.dart';

/// Manages CLI configuration file
class ConfigManager {
  /// Test hook: when set, used instead of `$HOME/.ulink`.
  static String? configDirOverride;

  static String get configDir {
    final override = configDirOverride;
    if (override != null) return override;
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return path.join(home, '.ulink');
  }

  static String get configPath {
    return path.join(configDir, 'config.json');
  }

  /// Load configuration from file
  static CliConfig? loadConfig() {
    try {
      final file = File(configPath);
      if (!file.existsSync()) {
        return null;
      }

      final content = file.readAsStringSync();
      final json = jsonDecode(content) as Map<String, dynamic>;
      return CliConfig.fromJson(json);
    } catch (e) {
      return null;
    }
  }

  /// Top-level keys of config.json that [CliConfig] owns. Any other key in
  /// the file belongs to another tool (for example the MCP server's
  /// `auth_encrypted` session) and is kept on save.
  static const _cliOwnedKeys = {
    'auth',
    'projects',
    'supabaseUrl',
    'supabaseAnonKey',
  };

  /// Key the MCP server uses for its own encrypted session. The MCP prefers it
  /// over `auth` on load, so it is dropped when the CLI saves a JWT session.
  static const mcpEncryptedAuthKey = 'auth_encrypted';

  /// Save configuration to file.
  ///
  /// Keeps top-level keys the CLI does not model, and writes atomically
  /// (temp file in the same directory, then rename) so a concurrent reader
  /// never sees a partial file.
  static Future<void> saveConfig(CliConfig config) async {
    try {
      // Ensure directory exists
      final dir = Directory(configDir);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }

      final merged = <String, dynamic>{};
      final existing = _readExistingJson();
      if (existing != null) {
        existing.forEach((key, value) {
          if (!_cliOwnedKeys.contains(key)) merged[key] = value;
        });
      }
      if (config.auth?.type == AuthType.jwt) {
        merged.remove(mcpEncryptedAuthKey);
      }
      merged.addAll(config.toJson());

      await _writeAtomically(_resolveLinks(configPath), jsonEncode(merged));
    } catch (e) {
      throw Exception('Failed to save config: $e');
    }
  }

  /// Follows [filePath] through any symlinks to the file they point at, so a
  /// rename replaces that file and keeps the link (for example a config.json
  /// linked from a dotfiles repo). The target does not need to exist.
  static String _resolveLinks(String filePath) {
    var current = filePath;
    // Bound the walk so a link loop cannot hang the CLI.
    for (var hops = 0; hops < 40; hops++) {
      if (!FileSystemEntity.isLinkSync(current)) return current;
      final target = Link(current).targetSync();
      if (path.isAbsolute(target)) {
        current = target;
      } else {
        // Resolve `..` against the link's real directory, as the OS does. A
        // lexical normalize is wrong when the directory itself is reached
        // through a symlink (for example ~/.ulink -> ~/dotfiles/ulink).
        final dir = Directory(path.dirname(current));
        final realDir =
            dir.existsSync() ? dir.resolveSymbolicLinksSync() : dir.path;
        current = path.join(realDir, target);
      }
    }
    throw FileSystemException('Too many levels of symbolic links', filePath);
  }

  /// Returns the current config file as a JSON object, or null if it is
  /// missing, unreadable or not a JSON object.
  static Map<String, dynamic>? _readExistingJson() {
    try {
      final file = File(configPath);
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static int _tmpCounter = 0;

  static Future<void> _writeAtomically(String targetPath, String content) async {
    final tmp = File(
      '$targetPath.$pid.${DateTime.now().microsecondsSinceEpoch}.${_tmpCounter++}.tmp',
    );
    // Set once this call has created the temp file, so a failure never
    // deletes a file it did not create; cleared once the rename consumed it.
    var ownsTmp = false;
    try {
      // Create the temp file empty and restrict it to the owner (600) before
      // it holds any tokens.
      tmp.createSync(exclusive: true);
      ownsTmp = true;
      _restrictPermissions(tmp.path);
      await tmp.writeAsString(content, flush: true);
      // File.rename replaces an existing target on every platform (on Windows
      // it uses MoveFileEx with MOVEFILE_REPLACE_EXISTING). There is no
      // delete-then-rename fallback: it could lose the config if the retry
      // also failed. On failure the original file is untouched.
      await tmp.rename(targetPath);
      ownsTmp = false;
    } finally {
      if (ownsTmp) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
    }
  }

  static void _restrictPermissions(String filePath) {
    if (Platform.isLinux || Platform.isMacOS) {
      try {
        Process.runSync('chmod', ['600', filePath]);
      } catch (e) {
        // If chmod fails, continue - file permissions may not be critical
      }
    }
  }

  /// Clear the CLI's configuration (logout).
  ///
  /// Removes the keys the CLI owns ([_cliOwnedKeys]) and keeps the rest, so
  /// another tool's data in the shared file survives. When the CLI was signed
  /// in with a JWT that the MCP server shares, removing `auth` removes that
  /// session from disk, so MCP processes started afterwards are signed out (a
  /// running one keeps its tokens in memory and may write them back on its
  /// next refresh). Any `auth_encrypted` is then dropped as well, because the
  /// MCP ignores it while that JWT exists and it would otherwise come back as
  /// a stale session. After an API-key login the MCP's own `auth_encrypted`
  /// session is kept. The file is deleted when nothing else is left in it.
  ///
  /// Throws when the file cannot be rewritten or deleted, so logout does not
  /// report success while the tokens are still on disk.
  static Future<void> clearConfig() async {
    final isLink = FileSystemEntity.isLinkSync(configPath);
    if (!isLink && !File(configPath).existsSync()) return;

    final existing = _readExistingJson();
    final rest = <String, dynamic>{};
    if (existing != null) {
      final auth = existing['auth'];
      final sharedJwt = auth is Map && auth['type'] == 'jwt';
      existing.forEach((key, value) {
        if (_cliOwnedKeys.contains(key)) return;
        if (sharedJwt && key == mcpEncryptedAuthKey) return;
        rest[key] = value;
      });
    }

    if (rest.isEmpty && !isLink) {
      await File(configPath).delete();
    } else {
      await _writeAtomically(_resolveLinks(configPath), jsonEncode(rest));
    }
  }

  /// Update auth in config
  static Future<void> updateAuth(AuthConfig auth) async {
    final config = loadConfig() ?? CliConfig();
    final updatedConfig = CliConfig(
      auth: auth,
      projects: config.projects,
      supabaseUrl: config.supabaseUrl,
      supabaseAnonKey: config.supabaseAnonKey,
    );
    await saveConfig(updatedConfig);
  }

  /// Update Supabase configuration
  static Future<void> updateSupabaseConfig({
    String? url,
    String? anonKey,
  }) async {
    final config = loadConfig() ?? CliConfig();
    final updatedConfig = CliConfig(
      auth: config.auth,
      projects: config.projects,
      supabaseUrl: url ?? config.supabaseUrl,
      supabaseAnonKey: anonKey ?? config.supabaseAnonKey,
    );
    await saveConfig(updatedConfig);
  }

  /// Check if user is logged in
  /// Returns true if token is valid OR if a refresh token is available
  static bool isLoggedIn() {
    final config = loadConfig();
    if (config?.auth == null) return false;

    final auth = config!.auth!;
    if (auth.type == AuthType.apiKey && auth.apiKey != null) {
      return true;
    }

    if (auth.type == AuthType.jwt && auth.token != null) {
      if (!auth.isExpired) return true;
      // Token expired but refresh token available — still considered logged in
      if (auth.refreshToken != null) return true;
    }

    return false;
  }
}
