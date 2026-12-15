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

      await _writeAtomically(configPath, jsonEncode(merged));
    } catch (e) {
      throw Exception('Failed to save config: $e');
    }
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

  static Future<void> _writeAtomically(String targetPath, String content) async {
    final tmp = File(
      '$targetPath.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      // Create the temp file empty and restrict it to the owner (600) before
      // it holds any tokens.
      tmp.createSync(exclusive: true);
      _restrictPermissions(tmp.path);
      await tmp.writeAsString(content, flush: true);
      try {
        await tmp.rename(targetPath);
      } on FileSystemException {
        if (!Platform.isWindows) rethrow;
        // Fallback for Windows if replacing an existing file is refused:
        // remove the target and retry.
        final target = File(targetPath);
        if (target.existsSync()) target.deleteSync();
        await tmp.rename(targetPath);
      }
    } catch (e) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      rethrow;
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

  /// Clear configuration (logout)
  static Future<void> clearConfig() async {
    try {
      final file = File(configPath);
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (e) {
      // Ignore errors when clearing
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
