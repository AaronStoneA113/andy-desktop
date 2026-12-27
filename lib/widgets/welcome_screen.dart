import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../state/chat_controller.dart';
import '../theme/andy_theme.dart';
import 'brand_icons.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.controller,
    required this.onSelectStarter,
  });

  final ChatController controller;
  final ValueChanged<String> onSelectStarter;

  static const _starters = <(String, String)>[
    ('Check git diff', '/diff'),
    ('Plan a feature', '/plan '),
    ('Summarize recent notes', 'Summarize my recent notes in memory/.'),
    ('Check connected devices', 'Check connected adb devices right now.'),
  ];

  @override
  Widget build(BuildContext context) {
    final folderName = p.basename(controller.cwd);
    final isOffline = !controller.isOnline && !controller.isConnecting;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AntigravityLogo(
                size: 40,
                isWorking: controller.isConnecting || controller.isBusy,
              ),
              const SizedBox(height: 18),
              const Text(
                'Hey Roy, what are we building?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AndyColors.textUser,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Folder: $folderName  ·  ${controller.selectedModel.label}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: AndyColors.textMuted,
                ),
              ),
              if (isOffline) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AndyColors.bgSurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AndyColors.redSoftBorder),
                  ),
                  child: Text(
                    controller.connectionError != null
                        ? 'Antigravity offline: ${controller.connectionError}'
                        : 'Antigravity is offline. Click + New Chat or send a message to reconnect.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AndyColors.red,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: _starters.map((item) {
                  return _StarterChip(
                    label: item.$1,
                    onTap: () => onSelectStarter(item.$2),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StarterChip extends StatefulWidget {
  const _StarterChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_StarterChip> createState() => _StarterChipState();
}

class _StarterChipState extends State<_StarterChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered ? AndyColors.bgUser : AndyColors.bgSurface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _hovered ? AndyColors.accent : AndyColors.border,
            ),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 12.5,
              color: _hovered ? AndyColors.textUser : AndyColors.textReply,
            ),
          ),
        ),
      ),
    );
  }
}
