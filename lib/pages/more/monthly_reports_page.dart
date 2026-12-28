import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../../core/services/monthly_pdf_report_service.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/notice.dart';
import '../../widgets/common/page_hero.dart';

class MonthlyReportsPage extends ConsumerWidget {
  const MonthlyReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final profileId = auth.profile?.id;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(flexibleSpace: const GlassBar(), title: const Text('Monthly Financial Reports')),
      body: auth.status == AuthStatus.authenticated && profileId != null
          ? _MonthlyReportBrowser(
              key: ValueKey(profileId),
              profileId: profileId,
              currency: auth.profile?.preferredCurrency ?? 'INR',
            )
          : const EmptyState('Sign in to view monthly reports.', icon: Icons.lock_outline),
    );
  }
}

class _MonthlyReportBrowser extends StatefulWidget {
  const _MonthlyReportBrowser({
    super.key,
    required this.profileId,
    required this.currency,
  });

  final int profileId;
  final String currency;

  @override
  State<_MonthlyReportBrowser> createState() => _MonthlyReportBrowserState();
}

class _MonthlyReportBrowserState extends State<_MonthlyReportBrowser> {
  final _service = MonthlyPdfReportService.instance;
  late DateTime _month;
  List<MonthlyReportRecord> _history = [];
  bool _busy = true;
  bool _showHistory = false;
  String? _status;

  String get _monthKey => DateFormat('yyyy-MM').format(_month);

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month - 1);
    _load();
  }

  Future<void> _load() async {
    try {
      final history = await _service.getReportHistory(widget.profileId);
      if (mounted) setState(() => _history = history);
    } catch (_) {
      if (mounted) {
        setState(() => _status = 'Could not load reports. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generate({bool replace = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = replace ? 'Regenerating report…' : 'Generating report…';
    });
    try {
      final generated = await _service.generateReportsForMonth(
        widget.profileId,
        _monthKey,
        forceRegenerate: replace,
        currency: widget.currency,
      );
      if (!mounted) return;
      setState(() {
        _history = [
          ..._history.where((report) => report.reportingMonth != _monthKey),
          ...generated,
        ];
        _status =
            replace ? 'Monthly report updated.' : 'Monthly report available.';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _status = replace
            ? 'Could not update the report. Your previous report was kept.'
            : 'Could not generate the report. Check available storage and retry.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useAsset(MonthlyReportRecord report, String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (action == 'Share') {
        await _service.shareReport(widget.profileId, report);
        return;
      }
      final bytes = await _service.readReport(widget.profileId, report);
      if (!mounted) return;
      if (action == 'Print') {
        await Printing.layoutPdf(onLayout: (_) async => bytes);
        return;
      }
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(title: Text(_title(report))),
          body: PdfPreview(
            build: (_) async => bytes,
            scrollViewDecoration: const BoxDecoration(), // the page's own light, not the preview's grey
            allowPrinting: false,
            allowSharing: false,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
          ),
        ),
      ));
    } catch (_) {
      if (!mounted) return;
      setState(() => _status =
          'Could not ${action.toLowerCase()} this PDF. Recheck or regenerate the monthly report.');
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _title(MonthlyReportRecord report) =>
      report.reportType == 'income_expense'
          ? 'Income & Expense'
          : 'Budget Performance';

  @override
  Widget build(BuildContext context) {
    final selected =
        _history.where((report) => report.reportingMonth == _monthKey);
    final historic = _history
        .map((report) => report.reportingMonth)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    final now = DateTime.now();
    // A month that has not started has nothing to report.
    final atCurrentMonth = !_month.isBefore(DateTime(now.year, now.month));
    final text = Theme.of(context).textTheme;
    final failed = _status?.startsWith('Could not') ?? false;
    return ListView(
      clipBehavior: Clip.none, // the hero and what scrolls up are seen through the bar
      padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        PageHero(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 24), // the last arrow's own padding makes up the margin
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(DateFormat.yMMMM().format(_month), style: text.headlineMedium),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous month',
                    onPressed: _busy
                        ? null
                        : () => setState(
                            () => _month = DateTime(_month.year, _month.month - 1)),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    onPressed: _busy || atCurrentMonth
                        ? null
                        : () => setState(
                            () => _month = DateTime(_month.year, _month.month + 1)),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              // Its room stays when it goes, so nothing below it jumps.
              Container(
                height: 8,
                margin: const EdgeInsets.only(top: 8, right: 12),
                child: _busy
                    ? const LinearProgressIndicator(borderRadius: BorderRadius.all(Radius.circular(4)))
                    : null,
              ),
              if (_status != null && !failed)
                Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8, right: 12),
                      child: Text(_status!, style: text.bodyMedium),
                    )),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (failed) ...[
                Semantics(
                  liveRegion: true,
                  child: Notice(
                    icon: Icons.error_outline,
                    color: AppPalette.of(context).expense,
                    child: Text(_status!),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (selected.isEmpty)
                Visibility(
                  visible: !_busy,
                  maintainSize: true, // or the buttons below jump up by its height while a report is made
                  maintainAnimation: true,
                  maintainState: true,
                  child: const EmptyState('No available report for this month', icon: Icons.picture_as_pdf_outlined),
                )
              else
                GlassmorphismCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, report) in selected.indexed) ...[
                        if (i > 0) const Divider(indent: 72),
                        ListTile(
                          contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4), // the menu pads itself
                          leading: const IconTile(Icons.picture_as_pdf_outlined),
                          title: Text(_title(report), style: text.titleSmall),
                          onTap: _busy ? null : () => _useAsset(report, 'Open'),
                          trailing: PopupMenuButton<String>(
                            enabled: !_busy,
                            tooltip: 'Actions for ${_title(report)}',
                            onSelected: (action) => _useAsset(report, action),
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'Open', child: Text('Open')),
                              PopupMenuItem(value: 'Share', child: Text('Share')),
                              PopupMenuItem(value: 'Print', child: Text('Print')),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed:
                    _busy ? null : () => _generate(replace: selected.isNotEmpty),
                child: Text(selected.isEmpty ? 'Generate' : 'Regenerate'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _showHistory = !_showHistory),
                child: Text(
                    _showHistory ? 'Hide report history' : 'Show report history'),
              ),
              if (_showHistory && historic.isNotEmpty) ...[
                const SizedBox(height: 8),
                GlassmorphismCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, month) in historic.indexed) ...[
                        if (i > 0) const Divider(indent: 16),
                        ListTile(
                          title:
                              Text(DateFormat.yMMMM().format(DateTime.parse('$month-01'))),
                          selected: month == _monthKey,
                          onTap: _busy
                              ? null
                              : () => setState(() => _month = DateTime.parse('$month-01')),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
