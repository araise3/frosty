import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:frosty/utils/diagnostics.dart';
import 'package:frosty/utils/diagnostics_upload.dart';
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
            const _UploadSection(),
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

/// Fork: automatic upload of each launch's log to a private GitHub repo.
class _UploadSection extends StatelessWidget {
  const _UploadSection();

  Future<void> _editRepo(BuildContext context) async {
    final upload = DiagnosticsUpload.instance;
    final value = await _prompt(
      context,
      title: 'Log repository',
      hint: 'owner/frosty-diagnostics',
      initial: upload.repo.value,
    );
    if (value != null) await upload.setRepo(value);
  }

  Future<void> _editToken(BuildContext context) async {
    final upload = DiagnosticsUpload.instance;
    final value = await _prompt(
      context,
      title: 'GitHub access token',
      hint: 'github_pat_…',
      obscure: true,
      help:
          'A fine-grained token limited to the log repository with '
          '"Contents: Read and write". Stored in the keychain.',
      removable: upload.hasToken.value,
    );
    if (value != null) await upload.setToken(value);
  }

  Future<void> _uploadNow(BuildContext context) async {
    final error = await DiagnosticsUpload.instance.upload();
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error ?? 'Log uploaded')));
  }

  /// Returns the entered text, '' to remove, or null when cancelled.
  static Future<String?> _prompt(
    BuildContext context, {
    required String title,
    required String hint,
    String initial = '',
    bool obscure = false,
    String? help,
    bool removable = false,
  }) {
    // Not disposed: the dialog still uses it during its closing animation.
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: obscure,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(hintText: hint),
            ),
            if (help != null) ...[
              const SizedBox(height: 12),
              Text(help, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
        actions: [
          if (removable)
            TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Remove'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final upload = DiagnosticsUpload.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        upload.repo,
        upload.hasToken,
        upload.autoUpload,
        upload.status,
      ]),
      builder: (context, _) => Column(
        children: [
          const SectionHeader('Upload to GitHub'),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('Repository'),
            subtitle: Text(
              upload.repo.value.isEmpty ? 'Not set' : upload.repo.value,
            ),
            onTap: () => _editRepo(context),
          ),
          ListTile(
            leading: const Icon(Icons.key_rounded),
            title: const Text('Access token'),
            subtitle: Text(upload.hasToken.value ? 'Saved' : 'Not set'),
            onTap: () => _editToken(context),
          ),
          SwitchListTile.adaptive(
            secondary: const Icon(Icons.cloud_upload_outlined),
            title: const Text('Upload automatically'),
            subtitle: const Text(
              'Every 5 minutes while there is news, and when leaving the app',
            ),
            value: upload.autoUpload.value,
            onChanged: upload.hasToken.value ? upload.setAutoUpload : null,
          ),
          ListTile(
            leading: const Icon(Icons.upload_rounded),
            title: const Text('Upload now'),
            subtitle: upload.status.value == null
                ? null
                : Text(upload.status.value!),
            enabled: upload.hasToken.value,
            onTap: () => _uploadNow(context),
          ),
        ],
      ),
    );
  }
}
