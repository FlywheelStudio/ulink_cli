import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../api/ulink_api_client.dart';
import '../config/project_config_manager.dart';
import '../utils/console_style.dart';

/// Options for `ulink api-keys <list|create|revoke>`.
class ApiKeysOptions {
  /// One of: list, create, revoke.
  final String action;

  /// Explicit project id. If null it is resolved from the directory config,
  /// then by auto-selecting the only project the user has.
  final String? projectId;

  /// Project directory used to look up the saved project id (default '.').
  final String projectPath;

  /// Key name (create only).
  final String? name;

  /// Mark the new key for client SDK use only (create only). When false no
  /// scopes are sent and the API creates a full key.
  final bool sdkOnly;

  /// Key id to revoke (revoke only).
  final String? keyId;

  /// Optional API-key override (rarely useful — key management needs a user).
  final String? apiKey;

  /// Emit machine-readable JSON instead of a table.
  final bool json;

  /// Print usage and exit.
  final bool help;

  ApiKeysOptions({
    required this.action,
    this.projectId,
    this.projectPath = '.',
    this.name,
    this.sdkOnly = false,
    this.keyId,
    this.apiKey,
    this.json = false,
    this.help = false,
  });
}

class ApiKeysRunResult {
  final int exitCode;
  ApiKeysRunResult(this.exitCode);
}

/// Manage a project's ULink client SDK API keys from the CLI.
class ApiKeysCommand {
  final String baseUrl;

  /// Builds the API client. Tests inject one; the default reads the saved
  /// login.
  final ULinkApiClient Function(String? apiKey) _clientFactory;

  /// Prints a warning. Defaults to stderr; tests inject one to capture it.
  final void Function(String message) _warn;

  ApiKeysCommand({
    required this.baseUrl,
    ULinkApiClient Function(String? apiKey)? clientFactory,
    void Function(String message)? warn,
  })  : _clientFactory = clientFactory ??
            ((apiKey) => ULinkApiClient(baseUrl: baseUrl, apiKey: apiKey)),
        _warn = warn ??
            ((message) => stderr.writeln(ConsoleStyle.warning(message)));

  Future<ApiKeysRunResult> run(ApiKeysOptions o) async {
    if (o.help) {
      _printUsage();
      return ApiKeysRunResult(0);
    }

    final client = _clientFactory(o.apiKey);

    try {
      switch (o.action) {
        case 'list':
          return await _list(client, o);
        case 'create':
          return await _create(client, o);
        case 'revoke':
          return await _revoke(client, o);
        default:
          _printUsage();
          return ApiKeysRunResult(2);
      }
    } catch (e) {
      stderr.writeln(ConsoleStyle.error('Error: $e'));
      return ApiKeysRunResult(1);
    }
  }

  Future<ApiKeysRunResult> _list(
      ULinkApiClient client, ApiKeysOptions o) async {
    final projectId = await _resolveProjectId(client, o);
    if (projectId == null) return ApiKeysRunResult(2);

    final keys = await client.listApiKeys(projectId);

    if (o.json) {
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(keys));
      return ApiKeysRunResult(0);
    }

    if (keys.isEmpty) {
      stdout.writeln(ConsoleStyle.dim(
          'No API keys for this project. Create one: ulink api-keys create --name "<name>"'));
      return ApiKeysRunResult(0);
    }

    stdout.writeln(ConsoleStyle.infoBold('API keys (${keys.length})'));
    stdout.writeln(ConsoleStyle.dim('─' * 50));
    for (final k in keys) {
      final name = _field(k, const ['name', 'label']) ?? '(unnamed)';
      stdout.writeln(ConsoleStyle.bold('  $name'));
      for (final line in keyDetailLines(k)) {
        stdout.writeln(ConsoleStyle.dim('    $line'));
      }
    }
    stdout.writeln(ConsoleStyle.dim('─' * 50));
    stdout.writeln(ConsoleStyle.dim(
        'The full key value is shown only once, at creation time.'));
    return ApiKeysRunResult(0);
  }

  Future<ApiKeysRunResult> _create(
      ULinkApiClient client, ApiKeysOptions o) async {
    final name = o.name?.trim();
    if (name == null || name.isEmpty) {
      stderr.writeln(ConsoleStyle.error(
          'A name is required: ulink api-keys create --name "<name>"'));
      return ApiKeysRunResult(2);
    }

    final projectId = await _resolveProjectId(client, o);
    if (projectId == null) return ApiKeysRunResult(2);

    final created = await client.createApiKey(projectId, name,
        scopes: o.sdkOnly ? const ['sdk'] : null);

    // The API drops body fields it does not know, so a server without key
    // scopes creates a full key and returns no `scopes`. Say so instead of
    // letting the user ship a key they think is SDK-only.
    if (o.sdkOnly && scopeLabel(created['scopes']) != 'SDK only') {
      _warn(
          'Warning: the server did not confirm an SDK-only key. It may not '
          'support key scopes yet and may have created a full key instead. '
          'Revoke this key if you need an SDK-only key.');
    }

    if (o.json) {
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(created));
      return ApiKeysRunResult(0);
    }

    final secret = _field(created, const [
      'key',
      'apiKey',
      'appKey',
      'value',
      'token',
      'secret',
      'plainTextKey',
      'fullKey',
    ]);

    stdout.writeln(ConsoleStyle.success('✓ Created API key "$name"'));
    final scope = scopeLabel(created['scopes']);
    if (scope != null) stdout.writeln(ConsoleStyle.dim('  scope: $scope'));
    stdout.writeln('');
    if (secret != null) {
      stdout.writeln(ConsoleStyle.warningBold(
          'Copy this key now — it is shown only once and cannot be retrieved again:'));
      stdout.writeln(ConsoleStyle.bold('  $secret'));
      stdout.writeln('');
      stdout.writeln(ConsoleStyle.dim(
          'Use it to initialize the SDK (e.g. UlinkSDK.initialize(apiKey: ...)).'));
    } else {
      // Schema did not expose a recognizable secret field — show the whole
      // object so the key is never silently dropped.
      stdout.writeln(ConsoleStyle.warning(
          'Could not identify the key field in the response; full response below:'));
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(created));
    }
    return ApiKeysRunResult(0);
  }

  Future<ApiKeysRunResult> _revoke(
      ULinkApiClient client, ApiKeysOptions o) async {
    final keyId = o.keyId?.trim();
    if (keyId == null || keyId.isEmpty) {
      stderr.writeln(ConsoleStyle.error(
          'A key id is required: ulink api-keys revoke <keyId>'));
      return ApiKeysRunResult(2);
    }

    final projectId = await _resolveProjectId(client, o);
    if (projectId == null) return ApiKeysRunResult(2);

    await client.revokeApiKey(keyId, projectId);
    stdout.writeln(ConsoleStyle.success('✓ Revoked API key $keyId'));
    stdout.writeln(ConsoleStyle.dim(
        'Any app still shipping this key will stop authenticating.'));
    return ApiKeysRunResult(0);
  }

  /// Resolve the project id: explicit flag, then saved directory config, then
  /// auto-select when the account has exactly one project. Returns null (after
  /// printing guidance) when it cannot be resolved unambiguously.
  Future<String?> _resolveProjectId(
      ULinkApiClient client, ApiKeysOptions o) async {
    if (o.projectId != null && o.projectId!.isNotEmpty) return o.projectId;

    final saved =
        ProjectConfigManager.loadProjectId(path.absolute(o.projectPath));
    if (saved != null) return saved;

    final projects = await client.getProjects();
    if (projects.isEmpty) {
      stderr.writeln(ConsoleStyle.error(
          'No projects found. Create one at https://ulink.ly first.'));
      return null;
    }
    if (projects.length == 1) return projects.first.id;

    stderr.writeln(ConsoleStyle.warning(
        'Multiple projects found — pass --project-id <id>:'));
    for (final p in projects) {
      stderr.writeln('  ${p.name}  ${ConsoleStyle.dim('(${p.id})')}');
    }
    return null;
  }

  /// Detail lines for one key in `list` output (without the name line).
  ///
  /// `scopes` and `lastUsedAt` were added to the API later. When a field is
  /// missing (older server) its line is left out; a null `lastUsedAt` prints
  /// "-" because usage tracking started after some keys were last used.
  static List<String> keyDetailLines(Map<String, dynamic> k) {
    final lines = <String>[];
    final prefix =
        _field(k, const ['prefix', 'keyPrefix', 'masked', 'preview']);
    final id = _field(k, const ['id', 'keyId', 'uuid']);
    final created = _field(k, const ['createdAt', 'created_at', 'createdOn']);
    final scope = scopeLabel(k['scopes']);
    if (prefix != null) lines.add('key:       $prefix…');
    if (id != null) lines.add('id:        $id');
    if (scope != null) lines.add('scope:     $scope');
    if (created != null) lines.add('created:   $created');
    if (k.containsKey('lastUsedAt')) {
      lines.add('last used: ${_field(k, const ['lastUsedAt']) ?? '-'}');
    }
    return lines;
  }

  /// Human label for a key's `scopes`, or null when the field is missing or
  /// not a list. Unknown scope values are shown as they are.
  static String? scopeLabel(Object? scopes) {
    if (scopes is! List) return null;
    final set = scopes.map((e) => e.toString()).toSet();
    if (set.length == 2 && set.containsAll(const ['sdk', 'links'])) {
      return 'Full (SDK and links)';
    }
    if (set.length == 1 && set.first == 'sdk') return 'SDK only';
    if (set.length == 1 && set.first == 'links') return 'Links only';
    if (set.isEmpty) return '-';
    return scopes.join(', ');
  }

  /// First present, non-empty value among [keys] in [map], as a string.
  static String? _field(Map<String, dynamic> map, List<String> keys) {
    for (final k in keys) {
      final v = map[k];
      if (v != null && v.toString().isNotEmpty) return v.toString();
    }
    return null;
  }

  void _printUsage() {
    stdout.writeln('Manage a project\'s Ulinkly client SDK API keys.\n');
    stdout.writeln('Usage:');
    stdout.writeln(
        '  ulink api-keys list    [--project-id <id>] [-p <dir>] [--json]');
    stdout.writeln(
        '  ulink api-keys create  --name "<name>" [--sdk-only] [--project-id <id>] [-p <dir>] [--json]');
    stdout.writeln(
        '  ulink api-keys revoke  <keyId> [--project-id <id>] [-p <dir>]\n');
    stdout.writeln('Notes:');
    stdout.writeln('  - Requires a signed-in user: run "ulink login" first.');
    stdout.writeln('  - The full key value is shown only once, when created.');
    stdout.writeln(
        '  - By default a key can use the client SDK and manage links. Pass');
    stdout.writeln(
        '    --sdk-only for a key you ship inside an app. Scopes cannot be');
    stdout
        .writeln('    changed later: create a new key and revoke the old one.');
  }
}
