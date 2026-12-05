import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:frosty/screens/channel/video/playlist_proxy.dart';
import 'package:frosty/screens/settings/stores/settings_store.dart';
import 'package:frosty/screens/settings/widgets/settings_list_select.dart';
import 'package:frosty/screens/settings/widgets/settings_list_switch.dart';
import 'package:frosty/widgets/section_header.dart';
import 'package:frosty/widgets/settings_page_layout.dart';

/// Settings for the TTV LOL PRO-style playlist proxy (iOS native player).
class AdBlockSettings extends StatefulWidget {
  final SettingsStore settingsStore;

  const AdBlockSettings({super.key, required this.settingsStore});

  @override
  State<AdBlockSettings> createState() => _AdBlockSettingsState();
}

class _AdBlockSettingsState extends State<AdBlockSettings> {
  static const _optimized = 'Optimized';
  static const _full = 'Full';
  static final _channelRe = RegExp(r'^[a-zA-Z0-9_]{1,25}$');

  final _results = <String, ProxyTestResult>{};
  final _testing = <String>{};
  var _importing = false;

  SettingsStore get _store => widget.settingsStore;

  Future<void> _addProxy() async {
    final entry = await showDialog<String>(
      context: context,
      builder: (context) => _TextInputDialog(
        title: 'Add proxy',
        hintText: 'host:port',
        helperText:
            'HTTP proxy, optionally with credentials: user:pass@host:port. '
            'Port defaults to 3128.',
        keyboardType: TextInputType.url,
        validator: (value) {
          final error = proxyEntryError(value);
          if (error != null) return error;
          final normalized = normalizeProxyEntry(value);
          return _store.adProxyUrls.contains(normalized)
              ? 'Already in the list'
              : null;
        },
      ),
    );
    if (entry == null) return;
    _store.adProxyUrls = [..._store.adProxyUrls, normalizeProxyEntry(entry)];
  }

  Future<void> _importPac() async {
    final input = await showDialog<_PacImport>(
      context: context,
      builder: (context) => const _PacImportDialog(),
    );
    if (input == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _importing = true);
    try {
      final result = await PlaylistProxy.importPac(input.url);
      final proxies = [
        for (final proxy in result.proxies)
          withProxyCredentials(proxy, input.username, input.password),
      ];
      final previousUrls = _store.adProxyUrls;
      final previousFullMode = _store.adProxyFullMode;
      final previousTokenRequests = _store.adProxyTokenRequests;
      _store
        ..adProxyUrls = proxies
        ..adProxyFullMode = true
        ..adProxyTokenRequests = true;
      if (mounted) setState(_results.clear);

      final count = result.proxies.length;
      final skipped = result.unsupported > 0
          ? ', skipped ${result.unsupported} unsupported'
          : '';
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Imported $count ${count == 1 ? 'proxy' : 'proxies'}$skipped',
          ),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _store
              ..adProxyUrls = previousUrls
              ..adProxyFullMode = previousFullMode
              ..adProxyTokenRequests = previousTokenRequests,
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is FormatException ? e.message : "Couldn't load the PAC file: $e",
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _removeProxy(int index) {
    final removed = _store.adProxyUrls[index];
    _store.adProxyUrls = [..._store.adProxyUrls]..removeAt(index);
    setState(() => _results.remove(removed));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("Removed '${maskProxyEntry(removed)}'"),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            final urls = [..._store.adProxyUrls];
            urls.insert(index.clamp(0, urls.length), removed);
            _store.adProxyUrls = urls;
          },
        ),
      ),
    );
  }

  void _reorderProxy(int oldIndex, int newIndex) {
    // onReorderItem already adjusts newIndex for the removed item.
    final urls = [..._store.adProxyUrls];
    urls.insert(newIndex, urls.removeAt(oldIndex));
    _store.adProxyUrls = urls;
  }

  Future<void> _testAll() async {
    final urls = [..._store.adProxyUrls];
    setState(() {
      _testing.addAll(urls);
      for (final url in urls) {
        _results.remove(url);
      }
    });
    await Future.wait(
      urls.map((url) async {
        final result = await PlaylistProxy.testProxy(url);
        if (!mounted) return;
        setState(() {
          _testing.remove(url);
          _results[url] = result;
        });
      }),
    );
  }

  Future<void> _addChannel() async {
    final channel = await showDialog<String>(
      context: context,
      builder: (context) => _TextInputDialog(
        title: 'Whitelist channel',
        hintText: 'Channel name',
        helperText:
            'Streams from this channel load directly, without the '
            'proxy (e.g. channels you are subscribed to).',
        validator: (value) {
          final login = _normalizeChannel(value);
          if (!_channelRe.hasMatch(login)) return 'Invalid channel name';
          return _store.adProxyWhitelistedChannels.contains(login)
              ? 'Already whitelisted'
              : null;
        },
      ),
    );
    if (channel == null) return;
    _store.adProxyWhitelistedChannels = [
      ..._store.adProxyWhitelistedChannels,
      _normalizeChannel(channel),
    ];
  }

  void _removeChannel(int index) {
    _store.adProxyWhitelistedChannels = [..._store.adProxyWhitelistedChannels]
      ..removeAt(index);
  }

  /// Accepts `name`, `@name` or a twitch.tv URL.
  static String _normalizeChannel(String value) {
    var login = value.trim();
    if (login.contains('twitch.tv/')) {
      login = login.split('twitch.tv/').last.split(RegExp('[/?#]')).first;
    }
    return login.replaceFirst(RegExp('^@'), '').toLowerCase();
  }

  Widget? _proxyStatus(BuildContext context, String url) {
    final colorScheme = Theme.of(context).colorScheme;
    if (_testing.contains(url)) return const Text('Testing…');
    final result = _results[url];
    if (result == null) return null;
    if (result.ok) {
      return Text(
        'Reachable · ${result.latency!.inMilliseconds} ms',
        style: TextStyle(color: colorScheme.primary),
      );
    }
    return Text(
      result.error!,
      style: TextStyle(color: colorScheme.error),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        final urls = _store.adProxyUrls;
        final channels = _store.adProxyWhitelistedChannels;

        return SettingsPageLayout(
          children: [
            const SectionHeader('Ad blocking', isFirst: true),
            SettingsListSwitch(
              title: 'Block ads via proxy',
              subtitle: const Text(
                'Routes stream playlist requests through a proxy in an '
                'ad-free country, like TTV LOL PRO. Video itself stays on a '
                'direct connection. Native player only.',
              ),
              value: _store.adProxyEnabled,
              onChanged: (value) => _store.adProxyEnabled = value,
            ),
            if (_store.adProxyEnabled) ...[
              const SectionHeader('Proxies'),
              if (urls.isEmpty)
                const ListTile(
                  leading: Icon(Icons.info_outline_rounded),
                  title: Text('No proxies'),
                  subtitle: Text('Streams load directly until you add one.'),
                ),
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                padding: EdgeInsets.zero,
                itemCount: urls.length,
                onReorderItem: _reorderProxy,
                itemBuilder: (context, index) {
                  final url = urls[index];
                  return ListTile(
                    key: ValueKey(url),
                    leading: ReorderableDragStartListener(
                      index: index,
                      child: const Icon(Icons.drag_handle_rounded),
                    ),
                    title: Text(maskProxyEntry(url)),
                    subtitle: _proxyStatus(context, url),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => _removeProxy(index),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('Add proxy'),
                onTap: _addProxy,
              ),
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Import from PAC file'),
                subtitle: const Text('Use the proxies from a PAC URL.'),
                enabled: !_importing,
                trailing: _importing
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2,
                        ),
                      )
                    : null,
                onTap: _importPac,
              ),
              ListTile(
                leading: const Icon(Icons.network_check_rounded),
                title: const Text('Test proxies'),
                subtitle: const Text('Checks each proxy can reach Twitch.'),
                enabled: urls.isNotEmpty && _testing.isEmpty,
                trailing: _testing.isEmpty
                    ? null
                    : const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2,
                        ),
                      ),
                onTap: _testAll,
              ),
              ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text('Reset to default'),
                subtitle: Text(PlaylistProxy.defaultProxies.join(', ')),
                onTap: () {
                  _store.adProxyUrls = PlaylistProxy.defaultProxies;
                  setState(_results.clear);
                },
              ),
              ValueListenableBuilder<String?>(
                valueListenable: PlaylistProxy.instance.lastUserCountry,
                builder: (context, country, _) => ListTile(
                  leading: const Icon(Icons.public_rounded),
                  title: const Text('Last stream country'),
                  subtitle: Text(
                    country == null
                        ? 'Watch a stream to see which country Twitch '
                              'thinks you are in.'
                        : '$country — if this is your own country, the '
                              'proxy isn\'t being used.',
                  ),
                ),
              ),
              const SectionHeader('Mode'),
              SettingsListSelect(
                selectedOption: _store.adProxyFullMode ? _full : _optimized,
                options: const [_optimized, _full],
                onChanged: (option) => _store.adProxyFullMode = option == _full,
              ),
              ListTile(
                subtitle: Text(
                  _store.adProxyFullMode
                      ? 'Every playlist refresh goes through the proxy. Uses '
                            'more proxy bandwidth; try it if ads still get '
                            'through.'
                      : 'Only the first request to each playlist goes through '
                            'the proxy, and ads that slip through are swapped '
                            'for a fresh playlist. Lightest on the proxy.',
                ),
              ),
              SettingsListSwitch(
                title: 'Proxy token requests',
                subtitle: const Text(
                  'Also sends the stream access token request '
                  '(gql.twitch.tv) through the proxy, as the TTV LOL PRO '
                  'PAC files do.',
                ),
                value: _store.adProxyTokenRequests,
                onChanged: (value) => _store.adProxyTokenRequests = value,
              ),
              const SectionHeader('Whitelisted channels'),
              for (final (index, channel) in channels.indexed)
                ListTile(
                  leading: const Icon(Icons.verified_user_outlined),
                  title: Text(channel),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _removeChannel(index),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('Whitelist channel'),
                subtitle: const Text('Load these channels without the proxy.'),
                onTap: _addChannel,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Single-field input dialog that owns its controller and validates on
/// submit. Pops with the entered text, or null when cancelled.
typedef _PacImport = ({Uri url, String username, String password});

/// Asks for a PAC URL plus optional credentials. TTV LOL PRO's sponsor
/// ("restricted") proxies answer 407 without the credentials from the
/// sponsor wiki; the PAC file itself doesn't contain them.
class _PacImportDialog extends StatefulWidget {
  const _PacImportDialog();

  @override
  State<_PacImportDialog> createState() => _PacImportDialogState();
}

class _PacImportDialogState extends State<_PacImportDialog> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  String? _urlError;
  String? _credentialsError;
  var _obscure = true;

  void _submit() {
    final uri = Uri.tryParse(_url.text.trim());
    final urlValid =
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
    final username = _username.text.trim();
    final password = _password.text;
    String? credentialsError;
    if (username.isNotEmpty || password.isNotEmpty) {
      credentialsError = username.isEmpty || password.isEmpty
          ? 'Enter both username and password'
          : proxyEntryError('$username:$password@example.org:1');
    }
    setState(() {
      _urlError = urlValid ? null : 'Enter the PAC file URL';
      _credentialsError = credentialsError;
    });
    if (!urlValid || credentialsError != null) return;
    Navigator.pop<_PacImport>(context, (
      url: uri,
      username: username,
      password: password,
    ));
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Import PAC file'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _url,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'PAC URL',
                hintText: 'https://…/proxy.pac',
                errorText: _urlError,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _username,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Username (optional)',
              ),
            ),
            TextField(
              controller: _password,
              autocorrect: false,
              enableSuggestions: false,
              obscureText: _obscure,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Password (optional)',
                errorText: _credentialsError,
                errorMaxLines: 2,
                helperText:
                    'Sponsor proxies need the credentials from the '
                    'TTV LOL PRO sponsor wiki. Replaces the proxy list and '
                    'turns on Full mode and token proxying, like the PAC.',
                helperMaxLines: 4,
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Import')),
      ],
    );
  }
}

class _TextInputDialog extends StatefulWidget {
  final String title;
  final String hintText;
  final String? helperText;
  final TextInputType? keyboardType;
  final String? Function(String value) validator;

  const _TextInputDialog({
    required this.title,
    required this.hintText,
    required this.validator,
    this.helperText,
    this.keyboardType,
  });

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  final _controller = TextEditingController();
  String? _error;

  void _submit() {
    final error = widget.validator(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: widget.keyboardType,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: widget.hintText,
          helperText: widget.helperText,
          helperMaxLines: 3,
          errorText: _error,
          errorMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}
