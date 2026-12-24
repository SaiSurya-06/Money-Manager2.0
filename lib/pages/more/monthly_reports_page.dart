import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../../core/services/monthly_pdf_report_service.dart';
import '../../providers/auth_provider.dart';

class MonthlyReportsPage extends ConsumerWidget {
  const MonthlyReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final profileId = auth.profile?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Monthly Financial Reports')),
      body: auth.status == AuthStatus.authenticated && profileId != null
          ? _MonthlyReportBrowser(
              key: ValueKey(profileId),
              profileId: profileId,
              currency: auth.profile?.preferredCurrency ?? 'INR',
            )
          : const Center(child: Text('Sign in to view monthly reports.')),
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
          appBar: AppBar(title: Text(_title(report))),
          body: PdfPreview(
            build: (_) async => bytes,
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
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              tooltip: 'Previous month',
              onPressed: _busy
                  ? null
                  : () => setState(
                      () => _month = DateTime(_month.year, _month.month - 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Text(DateFormat.yMMMM().format(_month),
                style: Theme.of(context).textTheme.titleLarge),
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
        if (_busy) const LinearProgressIndicator(),
        if (_status != null)
          Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_status!),
              )),
        if (selected.isEmpty && !_busy)
          const ListTile(title: Text('No available report for this month')),
        for (final report in selected)
          ListTile(
            title: Text(_title(report)),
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
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed:
                  _busy ? null : () => _generate(replace: selected.isNotEmpty),
              child: Text(selected.isEmpty ? 'Generate' : 'Regenerate'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _showHistory = !_showHistory),
              child: Text(
                  _showHistory ? 'Hide report history' : 'Show report history'),
            ),
          ],
        ),
        if (_showHistory)
          for (final month in historic)
            ListTile(
              title:
                  Text(DateFormat.yMMMM().format(DateTime.parse('$month-01'))),
              selected: month == _monthKey,
              onTap: _busy
                  ? null
                  : () => setState(() => _month = DateTime.parse('$month-01')),
            ),
      ],
    );
  }
}
