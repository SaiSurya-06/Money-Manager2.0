import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_client.dart';
import '../../core/ai/ai_connection.dart';
import '../../core/ai/ai_connection_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/menu_text.dart';
import '../../widgets/common/notice.dart';
import '../../widgets/common/page_hero.dart';

/// Connect the assistant to the user's own AI account: paste a key, tap Connect.
class AiConnectionPage extends ConsumerStatefulWidget {
  const AiConnectionPage({super.key});

  @override
  ConsumerState<AiConnectionPage> createState() => _AiConnectionPageState();
}

class _AiConnectionPageState extends ConsumerState<AiConnectionPage> {
  final _key = TextEditingController();
  final _baseUrl = TextEditingController();

  /// Found from the key, or picked by the user; never assumed, so a key goes only where it belongs.
  AiProvider? _provider;
  bool _detected = false;
  bool _busy = false;
  bool _hidden = true;
  String _step = '';
  String? _error;
  List<String> _models = const [];

  @override
  void initState() {
    super.initState();
    _preloadModels();
  }

  /// An open Model menu keeps the items it opened with, so the list is read as the page opens.
  /// Quietly: on a failure the menu's own tap reads it again and says why.
  Future<void> _preloadModels() async {
    await ref.read(aiConnectionProvider.notifier).ready;
    if (!mounted) return;
    final connection = ref.read(aiConnectionProvider);
    if (connection == null) return;
    try {
      final models = await AiClient(connection).listModels();
      if (!mounted) return;
      final now = ref.read(aiConnectionProvider);
      if (now?.apiKey == connection.apiKey && now?.baseUrl == connection.baseUrl) setState(() => _models = models);
    } catch (_) {
      // no banner as the page opens
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  void _onKeyChanged(String value) {
    final found = AiProvider.detect(AiProvider.cleanKey(value));
    setState(() {
      _error = null;
      if (found != null) {
        _provider = found;
      } else if (_detected) {
        _provider = null; // the service came from the key before, not from the user
      }
      _detected = found != null;
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _key.text = text;
    _onKeyChanged(text);
  }

  Future<void> _connect() async {
    final key = AiProvider.cleanKey(_key.text);
    final provider = _provider;
    if (key.isEmpty) return setState(() => _error = 'Paste your API key first.');
    if (provider == null) {
      return setState(() => _error = 'Choose the service this key is for, so it is sent only there.');
    }
    if (key.startsWith('sk-ant-admin') || key.startsWith('sk-ant-oat')) {
      return setState(() => _error = 'This is a Claude admin key or sign-in token, not an API key. Create an API key '
          'in the Claude Console, under API keys, and paste that one.');
    }
    final base = provider == AiProvider.custom ? _baseUrl.text.trim() : provider.baseUrl;
    if (!isAllowedAiBaseUrl(base)) {
      return setState(() => _error = 'Enter the service address, starting with https://');
    }
    setState(() {
      _busy = true;
      _step = 'Checking your key…';
      _error = null;
    });
    try {
      final probe = AiConnection(providerId: provider.id, apiKey: key, model: '', baseUrl: base);
      final models = await AiClient(probe).listModels();
      final candidates = AiClient.rankModels(provider, models).take(3).toList();
      if (candidates.isEmpty) throw const AiException('No text models are available with this key.');
      if (mounted) setState(() => _step = 'Trying its models…');
      // One tiny request proves the key and a model work before anything is saved. The top
      // models are asked at once, and the best-ranked one that answers is kept. A model the key
      // cannot use (retired, not open to it, or out of free quota) gives way to the next; a key
      // problem stops at once.
      final tries = [for (final model in candidates) _answers(probe.withModel(model))];
      AiConnection? connection;
      AiException? last;
      for (var i = 0; i < candidates.length && connection == null; i++) {
        final failure = await tries[i];
        if (failure == null) {
          connection = probe.withModel(candidates[i]);
        } else if (const {401, 402}.contains(failure.status) || failure.status == null) {
          // A refused key (401), no credit (402) or no internet: no other model will answer either.
          throw failure;
        } else {
          last = failure;
        }
      }
      if (connection == null) {
        final code = last?.status;
        final said = last?.detail == null ? '' : ' ${provider.label} said: "${last!.detail}"';
        throw AiException(switch (code) {
          403 => 'The key was accepted, but it may not use these models. Check its permissions or plan with '
              '${provider.label}. (error 403)',
          408 => '${provider.label} is answering too slowly right now. Try again in a minute.',
          429 => 'This key has no free requests left on its models right now. Try again later, or check its limits. (error 429)',
          final int c when c >= 500 =>
            '${provider.label} is busy right now and none of its models answered. Try again in a minute. (error $c)',
          _ => 'The key was accepted, but none of its models answered. (error $code)',
        } + said);
      }
      await ref.read(aiConnectionProvider.notifier).save(connection);
      if (!mounted) return;
      setState(() => _models = models);
      _key.clear();
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not connect. Check the key and your internet connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Null when the model of [c] answers a one-word request, else why it did not.
  Future<AiException?> _answers(AiConnection c) async {
    try {
      await AiClient(c, timeout: const Duration(seconds: 30))
          .complete(system: 'Reply with the word OK.', user: 'OK?', allowEmpty: true);
      return null;
    } on AiException catch (e) {
      return e;
    } catch (_) {
      return const AiException('Could not reach the AI service. Check your connection and try again.');
    }
  }

  Future<void> _loadModels(AiConnection connection) async {
    setState(() => _busy = true);
    try {
      final models = await AiClient(connection).listModels();
      if (mounted) setState(() => _models = models);
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final connection = ref.watch(aiConnectionProvider);
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final muted = text.bodyMedium?.copyWith(color: palette.muted);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(flexibleSpace: const GlassBar(), title: const BarTitle('Connect your AI')),
      body: SafeArea(
        bottom: false,
        child: ListView(
          clipBehavior: Clip.none, // so the hero is also painted behind the app bar
          padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            PageHero(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PageName('Connect your AI'),
                  const SizedBox(height: 8),
                  if (connection == null)
                    Text('Without a key the assistant still works on this phone, with simpler question reading.',
                        style: muted)
                  else ...[
                    Row(
                      children: [
                        Icon(Icons.check_circle, color: palette.income),
                        const SizedBox(width: 8),
                        Expanded(child: Text('Connected to ${connection.provider.label}', style: text.titleMedium)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('Ask questions in the assistant, or add records with Quick add on the Dashboard.', style: muted),
                  ],
                ],
              ),
            ),
            // Each its own part of the list: a screen reader would read parts of one Column as a single one.
            for (final part in [
              const _PrivacyNote(),
              const SizedBox(height: 24),
              if (connection == null) ..._setup() else ..._connected(connection),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Notice(icon: Icons.error_outline, color: palette.expense, child: Text(_error!)),
              ],
            ])
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: part),
          ],
        ),
      ),
    );
  }

  List<Widget> _setup() => [
        TextField(
          controller: _key,
          obscureText: _hidden,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: _onKeyChanged,
          decoration: InputDecoration(
            labelText: 'Your API key',
            hintText: 'Paste it here',
            suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: _hidden ? 'Show key' : 'Hide key',
                icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _hidden = !_hidden),
              ),
              IconButton(tooltip: 'Paste', icon: const Icon(Icons.content_paste), onPressed: _paste),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<AiProvider>(
          value: _provider,
          isExpanded: true,
          style: Theme.of(context).textTheme.dropdown,
          hint: const Text('Choose the service'),
          decoration: InputDecoration(labelText: _detected ? 'Service (found from your key)' : 'Service'),
          items: [
            for (final p in AiProvider.all)
              DropdownMenuItem(value: p, child: MenuText(p.label)),
          ],
          onChanged: _busy
              ? null
              : (p) => setState(() {
                    _provider = p ?? _provider;
                    _detected = false; // the user's choice now
                  }),
        ),
        if (_provider == AiProvider.custom) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _baseUrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Service address',
              hintText: 'https://example.com/v1',
            ),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _busy ? null : _connect,
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.link),
          label: Text(_busy ? _step : 'Connect'),
        ),
      ];

  List<Widget> _connected(AiConnection connection) {
    final models = _models.contains(connection.model) ? _models : [connection.model, ..._models];
    return [
      DropdownButtonFormField<String>(
        value: connection.model,
        isExpanded: true,
        style: Theme.of(context).textTheme.dropdown,
        decoration: const InputDecoration(labelText: 'Model'),
        items: [for (final m in models) DropdownMenuItem(value: m, child: MenuText(m))],
        onTap: _models.isEmpty && !_busy ? () => _loadModels(connection) : null,
        onChanged: _busy
            ? null
            : (m) {
                if (m != null) ref.read(aiConnectionProvider.notifier).save(connection.withModel(m));
              },
      ),
      const SizedBox(height: 16),
      GlassmorphismCard(
        padding: EdgeInsets.zero,
        child: SwitchListTile(
          value: connection.shareFigures,
          title: const Text('Let my AI see my figures'),
          subtitle: Text(connection.shareFigures
              ? 'Answers are written by your AI from your records, with a confidence rating.'
              : 'Your AI sees only your question; answers are worked out on this phone.'),
          onChanged: _busy ? null : (on) => ref.read(aiConnectionProvider.notifier).save(connection.withSharing(on)),
        ),
      ),
      const SizedBox(height: 24),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppPalette.of(context).expense,
          iconColor: AppPalette.of(context).expense,
        ),
        onPressed: _busy
            ? null
            : () async {
                await ref.read(aiConnectionProvider.notifier).disconnect();
                if (mounted) setState(() => _models = const []);
              },
        icon: const Icon(Icons.link_off),
        label: const Text('Disconnect and delete the key'),
      ),
    ];
  }
}

class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const IconTile(Icons.shield_outlined),
            const SizedBox(width: 12),
            Expanded(child: Text('What your AI sees', style: text.titleMedium)),
          ]),
          const SizedBox(height: 12),
          Text(
            'When you ask a question, the app sends your question and your figures (balances, monthly '
            'totals, budgets, goals, bills, debts, recent records, what you usually spend on, and older records '
            'that match your question), and the last few questions and answers of the same chat as they were '
            'written, to the AI service you connect, and nowhere else. Nothing is sent until '
            'you ask. The matching is done on this phone. Notes are never sent, and records marked Private '
            'are sent as amounts only, and earlier answers that name them are left out. Quick add sends only the words you type. You can turn sharing off '
            'after connecting.',
            style: text.bodyMedium,
          ),
          const SizedBox(height: 12),
          Text(
            'Free plans of some AI services may use what you send to improve their AI. Check your '
            "provider's terms, or use a paid plan if that matters to you.",
            style: text.bodyMedium,
          ),
          const SizedBox(height: 12),
          Text(
            'Your key is kept in this phone\'s secure storage. It is not in backups and is deleted with "Erase all data". '
            'Your AI provider\'s own terms apply to the messages you send.',
            style: text.bodySmall,
          ),
        ],
      ),
    );
  }
}
