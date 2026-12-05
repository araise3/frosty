import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:frosty/utils/diagnostics.dart';
import 'package:frosty/widgets/section_header.dart';
import 'package:frosty/widgets/settings_page_layout.dart';

/// Fork: shows the on-device diagnostics log (ad proxy, low latency,
/// quality switches, stalls) and copies it for sharing.
class DiagnosticsSettings extends StatelessWidget {
  const DiagnosticsSettings({super.key});

  /// Lines shown on screen; the copy and the file contain the whole log.
  static const _visibleLines = 300;

  Future<void> _copy(BuildContext context) async {
    final diagnostics = Diagnostics.instance;
    await Clipboard.setData(ClipboardData(text: diagnostics.export()));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied ${diagnostics.entries.length} lines')),
    );
  }

  Future<void> _clear(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear diagnostics?'),
        content: const Text('This deletes the recorded log.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true) await Diagnostics.instance.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: Diagnostics.instance.changes,
      builder: (context, _, _) {
        final entries = Diagnostics.instance.entries;
        final visible = entries.reversed.take(_visibleLines).toList();
        return SettingsPageLayout(
          children: [
            const SectionHeader('Diagnostics', isFirst: true),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                Platform.isIOS
                    ? 'Records ad proxy, low latency, quality switch and '
                          'stall events. Saved as ${Diagnostics.fileName} in '
                          'Files → On My iPhone → Frosty, and in iTunes / '
                          'Finder file sharing on a computer. Tokens and '
                          'proxy passwords are removed.'
                    : 'Records ad proxy, low latency, quality switch and '
                          'stall events. Tokens and proxy passwords are '
                          'removed.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy log'),
              subtitle: Text('${entries.length} lines'),
              onTap: () => _copy(context),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Clear log'),
              onTap: () => _clear(context),
            ),
            SectionHeader('Latest ${visible.length} lines (newest first)'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SelectableText(
                visible.join('\n'),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: Platform.isIOS ? 'Menlo' : 'monospace',
                  fontSize: 11,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
