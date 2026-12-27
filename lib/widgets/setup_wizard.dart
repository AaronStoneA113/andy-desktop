import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../services/app_config.dart';
import '../theme/andy_theme.dart';
import 'workspace_dialog.dart';

class SetupWizardDialog extends StatefulWidget {
  const SetupWizardDialog({
    super.key,
    required this.initialConfig,
  });

  final AppConfig initialConfig;

  @override
  State<SetupWizardDialog> createState() => _SetupWizardDialogState();
}

class _SetupWizardDialogState extends State<SetupWizardDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _workspaceCtrl;
  late final TextEditingController _ollamaModelCtrl;
  late final TextEditingController _remotePortCtrl;
  late final TextEditingController _freellmapiKeyCtrl;

  late bool _enableAskpass;
  late bool _enableFreellmapi;
  late bool _enableOllama;
  late bool _enableRemote;
  bool _scaffoldMemory = false;

  bool _checking = true;
  bool _saving = false;
  bool _hasAgy = false;
  bool _hasDocker = false;
  bool _hasOllama = false;
  bool _hasTailscale = false;
  bool _hasClipboardTool = false;

  @override
  void initState() {
    super.initState();
    final c = widget.initialConfig;
    _nameCtrl = TextEditingController(text: c.userName);
    _workspaceCtrl = TextEditingController(text: c.defaultWorkspace);
    _ollamaModelCtrl = TextEditingController(text: c.ollamaModel);
    _remotePortCtrl = TextEditingController(text: '${c.remotePort}');
    _freellmapiKeyCtrl = TextEditingController();
    _enableAskpass = c.enableAskpass;
    _enableFreellmapi = c.enableFreellmapi;
    _enableOllama = c.enableOllama;
    _enableRemote = c.enableRemote;
    _runChecks();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _workspaceCtrl.dispose();
    _ollamaModelCtrl.dispose();
    _remotePortCtrl.dispose();
    _freellmapiKeyCtrl.dispose();
    super.dispose();
  }

  Future<bool> _cmdExists(String cmd) async {
    try {
      final res = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        [cmd],
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _runChecks() async {
    setState(() => _checking = true);
    final results = await Future.wait([
      _cmdExists('agy'),
      _cmdExists('docker'),
      _cmdExists('ollama'),
      _cmdExists('tailscale'),
      if (Platform.isLinux)
        Future.wait([_cmdExists('xclip'), _cmdExists('wl-paste')])
            .then((v) => v[0] || v[1])
      else
        Future.value(true),
    ]);
    if (!mounted) return;
    setState(() {
      _hasAgy = results[0];
      _hasDocker = results[1];
      _hasOllama = results[2];
      _hasTailscale = results[3];
      _hasClipboardTool = results[4];
      _checking = false;
    });
  }

  void _applyCorePreset() {
    setState(() {
      _enableAskpass = !Platform.isWindows;
      _enableFreellmapi = false;
      _enableOllama = false;
      _enableRemote = false;
      _scaffoldMemory = false;
    });
  }

  void _applyFullPreset() {
    setState(() {
      _enableAskpass = !Platform.isWindows;
      _enableFreellmapi = true;
      _enableOllama = true;
      _enableRemote = true;
      _scaffoldMemory = true;
    });
  }

  Future<void> _pickDefaultWorkspace() async {
    final current = _workspaceCtrl.text.trim();
    final initial = current.isNotEmpty && Directory(current).existsSync()
        ? current
        : AppConfig.homeDir;
    final path = await WorkspaceDialog.show(
      context,
      currentPath: initial,
      defaultWorkspace: widget.initialConfig.defaultWorkspace,
      title: 'Select Default Workspace',
    );
    if (path != null && path.isNotEmpty && mounted) {
      setState(() => _workspaceCtrl.text = path);
    }
  }

  Future<void> _saveAndClose() async {
    setState(() => _saving = true);
    final port = int.tryParse(_remotePortCtrl.text.trim()) ?? 47832;
    final workspace = _workspaceCtrl.text.trim().isEmpty
        ? AppConfig.homeDir
        : _workspaceCtrl.text.trim();
    final updated = widget.initialConfig.copyWith(
      userName: _nameCtrl.text.trim().isEmpty
          ? AppConfig.defaultUserLabel
          : _nameCtrl.text.trim(),
      defaultWorkspace: workspace,
      enableAskpass: _enableAskpass,
      enableFreellmapi: _enableFreellmapi,
      enableOllama: _enableOllama,
      ollamaModel: _ollamaModelCtrl.text.trim().isEmpty
          ? 'qwen2.5:3b'
          : _ollamaModelCtrl.text.trim(),
      enableRemote: _enableRemote,
      remotePort: port,
      setupCompleted: true,
    );
    await updated.save();

    final apiKey = _freellmapiKeyCtrl.text.trim();
    if (_enableFreellmapi && apiKey.isNotEmpty) {
      final keyFile = File(p.join(AppConfig.stateDir, 'freellmapi_key'));
      await keyFile.parent.create(recursive: true);
      await keyFile.writeAsString(apiKey);
      if (!Platform.isWindows) {
        try {
          await Process.run('chmod', ['600', keyFile.path]);
        } catch (_) {}
      }
    }

    if (_scaffoldMemory) {
      final wsDir = Directory(workspace);
      if (await wsDir.exists()) {
        final memDir = Directory(p.join(workspace, 'memory'));
        if (!await memDir.exists()) {
          await memDir.create(recursive: true);
        }
        final geminiFile = File(p.join(workspace, 'GEMINI.md'));
        if (!await geminiFile.exists()) {
          await geminiFile.writeAsString(
            '# Workspace Rules\n\n- Keep responses concise and practical.\n- Store persistent context in `memory/`.\n',
          );
        }
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop(updated);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AndyColors.bgApp,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AndyColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                children: [
                  _buildPresetBar(),
                  const SizedBox(height: 14),
                  _buildModuleCard(
                    title: '1. Core Profile & Workspace',
                    why:
                        'Sets your default project folder and display name. Andy connects to the `agy` CLI over stdio.',
                    badge: _checking
                        ? 'Checking...'
                        : (_hasAgy ? 'agy detected' : 'agy missing'),
                    badgeOk: _hasAgy,
                    child: Column(
                      children: [
                        _buildField('Display Name', _nameCtrl),
                        const SizedBox(height: 10),
                        _buildField(
                          'Default Workspace',
                          _workspaceCtrl,
                          suffixIcon: IconButton(
                            tooltip: 'Browse folder',
                            onPressed: _pickDefaultWorkspace,
                            icon: const Icon(
                              Icons.folder_open_outlined,
                              color: AndyColors.accent,
                              size: 18,
                            ),
                          ),
                        ),
                        if (Platform.isLinux && !_checking && !_hasClipboardTool)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'Tip: Install xclip or wl-clipboard for Ctrl+V image paste.',
                              style: TextStyle(
                                color: AndyColors.accent,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!Platform.isWindows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildToggleCard(
                        title: '2. Inline Sudo Bridge (andy-askpass)',
                        why:
                            'Renders admin password prompts inline inside Andy instead of hanging in the background, and clears sudo credentials on exit.',
                        badge: 'Recommended',
                        badgeOk: true,
                        value: _enableAskpass,
                        onChanged: (v) => setState(() => _enableAskpass = v),
                      ),
                    ),
                  _buildToggleCard(
                    title: '3. Cloud Quota Fallback (FreeLLMAPI)',
                    why:
                        'Automatically routes to free cloud APIs on 127.0.0.1:3001 when Antigravity hits a rate or quota limit.',
                    badge: _hasDocker ? 'Docker ready' : 'Docker optional',
                    badgeOk: _hasDocker,
                    value: _enableFreellmapi,
                    onChanged: (v) => setState(() => _enableFreellmapi = v),
                    extra: _enableFreellmapi
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildField(
                                  'API Key (optional, saved locally with chmod 600)',
                                  _freellmapiKeyCtrl,
                                  obscure: true,
                                ),
                                const SizedBox(height: 8),
                                const SelectableText(
                                  '1. Get a free key at build.nvidia.com (NVIDIA NIM) or console.groq.com.\n'
                                  '2. Run FreeLLMAPI on 127.0.0.1:3001 (docker compose up -d).',
                                  style: TextStyle(
                                    color: AndyColors.textMuted,
                                    fontSize: 11.5,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 12),
                  _buildToggleCard(
                    title: '4. Offline Local Fallback (Ollama)',
                    why:
                        'Keeps chat working 100% offline and private on your own hardware when internet or APIs are unavailable.',
                    badge: _hasOllama ? 'Ollama ready' : 'Ollama not found',
                    badgeOk: _hasOllama,
                    value: _enableOllama,
                    onChanged: (v) => setState(() => _enableOllama = v),
                    extra: _enableOllama
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildField('Ollama Model', _ollamaModelCtrl),
                                const SizedBox(height: 8),
                                const SelectableText(
                                  '1. Install: curl -fsSL https://ollama.com/install.sh | sh\n'
                                  '2. Pull model: ollama pull qwen2.5:3b',
                                  style: TextStyle(
                                    color: AndyColors.textMuted,
                                    fontSize: 11.5,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 12),
                  _buildToggleCard(
                    title: '5. Mobile Remote Control (Web UI + Tailscale)',
                    why:
                        'Monitor builds, approve commands, and message Andy from your phone over a private Tailscale mesh without exposing public ports.',
                    badge: _hasTailscale
                        ? 'Tailscale detected'
                        : 'Localhost only',
                    badgeOk: _hasTailscale,
                    value: _enableRemote,
                    onChanged: (v) => setState(() => _enableRemote = v),
                    extra: _enableRemote
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: _buildField('Remote Port', _remotePortCtrl),
                          )
                        : null,
                  ),
                  const SizedBox(height: 12),
                  _buildToggleCard(
                    title: '6. Workspace Memory & Rules Scaffold',
                    why:
                        'Creates a starter GEMINI.md and memory/ folder in your workspace if missing so /memory and /handoff work immediately.',
                    badge: 'Optional',
                    badgeOk: true,
                    value: _scaffoldMemory,
                    onChanged: (v) => setState(() => _scaffoldMemory = v),
                  ),
                ],
              ),
            ),
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 14, 14),
      decoration: const BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(bottom: BorderSide(color: AndyColors.border)),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome, color: AndyColors.accent, size: 18),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Andy Setup Pipeline',
              style: TextStyle(
                color: AndyColors.textHeading,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Re-check environment',
            onPressed: _checking ? null : _runChecks,
            icon: const Icon(Icons.refresh, color: AndyColors.textMuted, size: 18),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, color: AndyColors.textMuted, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildPresetBar() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _applyCorePreset,
            style: OutlinedButton.styleFrom(
              foregroundColor: AndyColors.textReply,
              side: const BorderSide(color: AndyColors.border),
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
            child: const Text('Core Only (Fastest)'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton(
            onPressed: _applyFullPreset,
            style: OutlinedButton.styleFrom(
              foregroundColor: AndyColors.accent,
              side: const BorderSide(color: AndyColors.accent),
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
            child: const Text('Full Stack'),
          ),
        ),
      ],
    );
  }

  Widget _buildModuleCard({
    required String title,
    required String why,
    required String badge,
    required bool badgeOk,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AndyColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: AndyColors.textHeading,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _buildBadge(badge, badgeOk),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            why,
            style: const TextStyle(
              color: AndyColors.textMuted,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _buildToggleCard({
    required String title,
    required String why,
    required String badge,
    required bool badgeOk,
    required bool value,
    required ValueChanged<bool> onChanged,
    Widget? extra,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: value ? AndyColors.accent.withValues(alpha: 0.45) : AndyColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: AndyColors.textHeading,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _buildBadge(badge, badgeOk),
              const SizedBox(width: 8),
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: AndyColors.accent,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            why,
            style: const TextStyle(
              color: AndyColors.textMuted,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          ?extra,
        ],
      ),
    );
  }

  Widget _buildBadge(String label, bool ok) {
    final color = ok ? AndyColors.accent : AndyColors.textDim;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildField(
    String label,
    TextEditingController controller, {
    bool obscure = false,
    Widget? suffixIcon,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      style: const TextStyle(color: AndyColors.textUser, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: AndyColors.textMuted, fontSize: 12),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: AndyColors.bgCode,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AndyColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AndyColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AndyColors.accent),
        ),
      ),
    );
  }

  Widget _buildFooter() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      decoration: const BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
        border: Border(top: BorderSide(color: AndyColors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text(
              'Cancel',
              style: TextStyle(color: AndyColors.textMuted),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _saving ? null : _saveAndClose,
            style: FilledButton.styleFrom(
              backgroundColor: AndyColors.accent,
              foregroundColor: AndyColors.buttonDarkText,
            ),
            child: Text(_saving ? 'Saving...' : 'Save & Apply'),
          ),
        ],
      ),
    );
  }
}
