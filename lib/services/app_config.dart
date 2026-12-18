import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class AppConfig {
  AppConfig({
    required this.userName,
    required this.defaultWorkspace,
    this.enableAskpass = true,
    this.enableFreellmapi = false,
    this.freellmapiUrl = 'http://127.0.0.1:3001',
    this.enableOllama = false,
    this.ollamaUrl = 'http://127.0.0.1:11434',
    this.ollamaModel = 'qwen2.5:3b',
    this.enableRemote = false,
    this.remotePort = 47832,
    this.setupCompleted = false,
  });

  final String userName;
  final String defaultWorkspace;
  final bool enableAskpass;
  final bool enableFreellmapi;
  final String freellmapiUrl;
  final bool enableOllama;
  final String ollamaUrl;
  final String ollamaModel;
  final bool enableRemote;
  final int remotePort;
  final bool setupCompleted;

  static String get homeDir {
    return Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
  }

  static String get configDir {
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? homeDir;
      return p.join(appData, 'andy');
    }
    if (Platform.isMacOS) {
      return p.join(homeDir, 'Library', 'Application Support', 'andy');
    }
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    if (xdg != null && xdg.isNotEmpty) {
      return p.join(xdg, 'andy');
    }
    return p.join(homeDir, '.config', 'andy');
  }

  static String get stateDir {
    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'] ?? homeDir;
      return p.join(localAppData, 'andy', 'state');
    }
    if (Platform.isMacOS) {
      return p.join(homeDir, 'Library', 'Application Support', 'andy', 'state');
    }
    final xdg = Platform.environment['XDG_STATE_HOME'];
    if (xdg != null && xdg.isNotEmpty) {
      return p.join(xdg, 'andy');
    }
    return p.join(homeDir, '.local', 'state', 'andy');
  }

  static File get configFile => File(p.join(configDir, 'config.json'));

  static String get defaultUserLabel {
    final envUser = Platform.environment['USER'] ?? Platform.environment['USERNAME'];
    if (envUser != null && envUser.trim().isNotEmpty) {
      return envUser.trim().toUpperCase();
    }
    return 'YOU';
  }

  factory AppConfig.defaults() {
    final envWs = Platform.environment['ANDY_WORKSPACE'];
    return AppConfig(
      userName: defaultUserLabel,
      defaultWorkspace: (envWs != null && envWs.isNotEmpty) ? envWs : homeDir,
      enableAskpass: !Platform.isWindows,
    );
  }

  AppConfig copyWith({
    String? userName,
    String? defaultWorkspace,
    bool? enableAskpass,
    bool? enableFreellmapi,
    String? freellmapiUrl,
    bool? enableOllama,
    String? ollamaUrl,
    String? ollamaModel,
    bool? enableRemote,
    int? remotePort,
    bool? setupCompleted,
  }) {
    return AppConfig(
      userName: userName ?? this.userName,
      defaultWorkspace: defaultWorkspace ?? this.defaultWorkspace,
      enableAskpass: enableAskpass ?? this.enableAskpass,
      enableFreellmapi: enableFreellmapi ?? this.enableFreellmapi,
      freellmapiUrl: freellmapiUrl ?? this.freellmapiUrl,
      enableOllama: enableOllama ?? this.enableOllama,
      ollamaUrl: ollamaUrl ?? this.ollamaUrl,
      ollamaModel: ollamaModel ?? this.ollamaModel,
      enableRemote: enableRemote ?? this.enableRemote,
      remotePort: remotePort ?? this.remotePort,
      setupCompleted: setupCompleted ?? this.setupCompleted,
    );
  }

  Map<String, dynamic> toJson() => {
        'userName': userName,
        'defaultWorkspace': defaultWorkspace,
        'enableAskpass': enableAskpass,
        'enableFreellmapi': enableFreellmapi,
        'freellmapiUrl': freellmapiUrl,
        'enableOllama': enableOllama,
        'ollamaUrl': ollamaUrl,
        'ollamaModel': ollamaModel,
        'enableRemote': enableRemote,
        'remotePort': remotePort,
        'setupCompleted': setupCompleted,
      };

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final def = AppConfig.defaults();
    return AppConfig(
      userName: (json['userName'] as String?)?.trim().isNotEmpty == true
          ? (json['userName'] as String).trim()
          : def.userName,
      defaultWorkspace:
          (json['defaultWorkspace'] as String?)?.trim().isNotEmpty == true
              ? (json['defaultWorkspace'] as String).trim()
              : def.defaultWorkspace,
      enableAskpass: (json['enableAskpass'] as bool?) ?? def.enableAskpass,
      enableFreellmapi: (json['enableFreellmapi'] as bool?) ?? false,
      freellmapiUrl: (json['freellmapiUrl'] as String?) ?? def.freellmapiUrl,
      enableOllama: (json['enableOllama'] as bool?) ?? false,
      ollamaUrl: (json['ollamaUrl'] as String?) ?? def.ollamaUrl,
      ollamaModel: (json['ollamaModel'] as String?) ?? def.ollamaModel,
      enableRemote: (json['enableRemote'] as bool?) ?? false,
      remotePort: (json['remotePort'] as int?) ?? def.remotePort,
      setupCompleted: (json['setupCompleted'] as bool?) ?? false,
    );
  }

  static Future<AppConfig> load() async {
    try {
      final file = configFile;
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return AppConfig.fromJson(decoded);
        }
      }
    } catch (_) {}
    return AppConfig.defaults();
  }

  Future<void> save() async {
    final file = configFile;
    await file.parent.create(recursive: true);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(toJson()));
  }
}
