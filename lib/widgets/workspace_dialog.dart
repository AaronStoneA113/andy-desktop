import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../services/app_config.dart';
import '../theme/andy_theme.dart';

class WorkspaceDialog extends StatefulWidget {
  const WorkspaceDialog({
    super.key,
    required this.currentPath,
    required this.defaultWorkspace,
    this.recentPaths = const [],
    this.allowCreate = true,
    this.title = 'Workspaces',
  });

  final String currentPath;
  final String defaultWorkspace;
  final List<String> recentPaths;
  final bool allowCreate;
  final String title;

  static Future<String?> show(
    BuildContext context, {
    required String currentPath,
    required String defaultWorkspace,
    List<String> recentPaths = const [],
    bool allowCreate = true,
    String title = 'Workspaces',
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => WorkspaceDialog(
        currentPath: currentPath,
        defaultWorkspace: defaultWorkspace,
        recentPaths: recentPaths,
        allowCreate: allowCreate,
        title: title,
      ),
    );
  }

  @override
  State<WorkspaceDialog> createState() => _WorkspaceDialogState();
}

class _WorkspaceDialogState extends State<WorkspaceDialog> {
  late String _browseDir;
  late final TextEditingController _newNameCtrl;
  List<String> _quickWorkspaces = const [];
  List<Directory> _subDirs = const [];
  String? _errorText;
  bool _creating = false;
  bool _scaffoldMemory = true;
  bool _inheritDefaultRules = true;

  @override
  void initState() {
    super.initState();
    _newNameCtrl = TextEditingController();
    final startDir = Directory(widget.currentPath).existsSync()
        ? widget.currentPath
        : (Directory(widget.defaultWorkspace).existsSync()
            ? widget.defaultWorkspace
            : Directory.current.path);
    _browseDir = p.normalize(startDir);
    _loadQuickWorkspaces();
    _loadSubDirs();
  }

  @override
  void dispose() {
    _newNameCtrl.dispose();
    super.dispose();
  }

  void _loadQuickWorkspaces() {
    final seen = <String>{};
    final items = <String>[];

    void addIfExists(String raw) {
      if (raw.trim().isEmpty) return;
      final norm = p.normalize(raw);
      if (seen.contains(norm)) return;
      if (Directory(norm).existsSync()) {
        seen.add(norm);
        items.add(norm);
      }
    }

    addIfExists(widget.defaultWorkspace);
    addIfExists(widget.currentPath);
    for (final r in widget.recentPaths) {
      addIfExists(r);
    }

    final projectsDir = Directory(p.join(widget.defaultWorkspace, 'projects'));
    if (projectsDir.existsSync()) {
      try {
        final entries = projectsDir
            .listSync(followLinks: false)
            .whereType<Directory>()
            .where((d) => !p.basename(d.path).startsWith('.'))
            .toList()
          ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
        for (final d in entries) {
          addIfExists(d.path);
        }
      } catch (_) {}
    }

    setState(() => _quickWorkspaces = items);
  }

  void _loadSubDirs() {
    try {
      final dir = Directory(_browseDir);
      if (!dir.existsSync()) {
        setState(() => _subDirs = const []);
        return;
      }
      final dirs = dir
          .listSync(followLinks: false)
          .whereType<Directory>()
          .where((d) => !p.basename(d.path).startsWith('.'))
          .toList()
        ..sort((a, b) => p
            .basename(a.path)
            .toLowerCase()
            .compareTo(p.basename(b.path).toLowerCase()));
      setState(() {
        _subDirs = dirs;
        _errorText = null;
      });
    } catch (e) {
      setState(() {
        _subDirs = const [];
        _errorText = 'Cannot read directory: $e';
      });
    }
  }

  void _goUp() {
    final parent = p.dirname(_browseDir);
    if (parent == _browseDir) return;
    setState(() => _browseDir = parent);
    _loadSubDirs();
  }

  void _enterDir(String path) {
    setState(() => _browseDir = p.normalize(path));
    _loadSubDirs();
  }

  Future<void> _createWorkspace() async {
    final rawName = _newNameCtrl.text.trim();
    if (rawName.isEmpty) {
      setState(() => _errorText = 'Enter a folder name.');
      return;
    }
    if (rawName.contains('/') || rawName.contains('\\') || rawName == '..' || rawName == '.') {
      setState(() => _errorText = 'Use a simple folder name without slashes.');
      return;
    }
    setState(() {
      _creating = true;
      _errorText = null;
    });
    try {
      final target = p.join(_browseDir, rawName);
      final dir = Directory(target);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      if (_scaffoldMemory) {
        final memDir = Directory(p.join(target, 'memory'));
        if (!await memDir.exists()) {
          await memDir.create(recursive: true);
        }
        final geminiFile = File(p.join(target, 'GEMINI.md'));
        if (!await geminiFile.exists()) {
          final defaultGemini = File(
            p.join(widget.defaultWorkspace, 'GEMINI.md'),
          );
          if (_inheritDefaultRules && await defaultGemini.exists()) {
            await geminiFile.writeAsString(await defaultGemini.readAsString());
          } else {
            await geminiFile.writeAsString(
              '# Workspace Rules\n\n- Keep responses concise and practical.\n- Store persistent context in `memory/`.\n',
            );
          }
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(p.normalize(target));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _errorText = 'Failed to create folder: $e';
      });
    }
  }

  String _shortPath(String full) {
    final home = AppConfig.homeDir;
    if (home.isNotEmpty && full.startsWith(home)) {
      final rel = full.substring(home.length);
      return rel.isEmpty ? '~' : '~$rel';
    }
    return full;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AndyColors.bgApp,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AndyColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  if (_quickWorkspaces.isNotEmpty) ...[
                    const Text(
                      'Existing Workspaces',
                      style: TextStyle(
                        color: AndyColors.textHeading,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _quickWorkspaces.map((ws) {
                        final isCurrent =
                            p.normalize(ws) == p.normalize(widget.currentPath);
                        final isDefault =
                            p.normalize(ws) == p.normalize(widget.defaultWorkspace);
                        final label = isDefault
                            ? '${p.basename(ws)} (Default)'
                            : p.basename(ws);
                        return Tooltip(
                          message: _shortPath(ws),
                          child: InkWell(
                            onTap: () => Navigator.of(context).pop(ws),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? AndyColors.accent.withValues(alpha: 0.14)
                                    : AndyColors.bgSurface,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: isCurrent
                                      ? AndyColors.accent
                                      : AndyColors.border,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isDefault
                                        ? Icons.home_work_outlined
                                        : Icons.folder_outlined,
                                    size: 13.5,
                                    color: isCurrent
                                        ? AndyColors.accent
                                        : AndyColors.textMuted,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isCurrent
                                          ? AndyColors.textUser
                                          : AndyColors.textReply,
                                      fontWeight: isCurrent
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Browse Folders',
                          style: TextStyle(
                            color: AndyColors.textHeading,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).pop(_browseDir),
                        icon: const Icon(Icons.check, size: 15),
                        label: const Text('Select This Folder'),
                        style: TextButton.styleFrom(
                          foregroundColor: AndyColors.accent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AndyColors.bgSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AndyColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Parent folder',
                              onPressed: _goUp,
                              icon: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 16,
                                color: AndyColors.textMuted,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            Expanded(
                              child: Text(
                                _shortPath(_browseDir),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AndyColors.textUser,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 8, color: AndyColors.border),
                        if (_subDirs.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'No subfolders here.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AndyColors.textDim,
                                fontSize: 12,
                              ),
                            ),
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 180),
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: _subDirs.length,
                              itemBuilder: (context, index) {
                                final dir = _subDirs[index];
                                return InkWell(
                                  onTap: () => _enterDir(dir.path),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.folder_outlined,
                                          size: 15,
                                          color: AndyColors.accent,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            p.basename(dir.path),
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: AndyColors.textReply,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ),
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 16,
                                          color: AndyColors.textDim,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (widget.allowCreate) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Create New Workspace',
                      style: TextStyle(
                        color: AndyColors.textHeading,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Creates inside: ${_shortPath(_browseDir)}',
                      style: const TextStyle(
                        color: AndyColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _newNameCtrl,
                            onSubmitted: (_) => _createWorkspace(),
                            style: const TextStyle(
                              color: AndyColors.textUser,
                              fontSize: 13,
                            ),
                            decoration: InputDecoration(
                              hintText: 'new-project-name',
                              hintStyle: const TextStyle(
                                color: AndyColors.textDim,
                                fontSize: 12.5,
                              ),
                              filled: true,
                              fillColor: AndyColors.bgCode,
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(
                                  color: AndyColors.border,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(
                                  color: AndyColors.border,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(
                                  color: AndyColors.accent,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _creating ? null : _createWorkspace,
                          icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                          label: const Text('Create'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AndyColors.accent,
                            foregroundColor: AndyColors.bgApp,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () =>
                          setState(() => _scaffoldMemory = !_scaffoldMemory),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: Checkbox(
                                value: _scaffoldMemory,
                                onChanged: (v) => setState(
                                  () => _scaffoldMemory = v ?? true,
                                ),
                                activeColor: AndyColors.accent,
                                checkColor: AndyColors.bgApp,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'Scaffold starter GEMINI.md & memory/',
                              style: TextStyle(
                                color: AndyColors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_scaffoldMemory &&
                        File(p.join(widget.defaultWorkspace, 'GEMINI.md'))
                            .existsSync())
                      InkWell(
                        onTap: () => setState(
                          () => _inheritDefaultRules = !_inheritDefaultRules,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 20,
                                height: 20,
                                child: Checkbox(
                                  value: _inheritDefaultRules,
                                  onChanged: (v) => setState(
                                    () => _inheritDefaultRules = v ?? true,
                                  ),
                                  activeColor: AndyColors.accent,
                                  checkColor: AndyColors.bgApp,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                'Inherit rules from Default Workspace GEMINI.md',
                                style: TextStyle(
                                  color: AndyColors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  if (_errorText != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _errorText!,
                      style: const TextStyle(
                        color: AndyColors.red,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
      decoration: const BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        border: Border(bottom: BorderSide(color: AndyColors.border)),
      ),
      child: Row(
        children: [
          const Icon(Icons.folder_outlined, color: AndyColors.accent, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              style: const TextStyle(
                color: AndyColors.textHeading,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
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
}
