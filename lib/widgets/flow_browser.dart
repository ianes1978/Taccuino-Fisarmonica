import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart';

import '../theme.dart';

Uri? browserAddress(String input) {
  final link =
      RegExp(r'^\[[^\]]*\]\((https?://[^\s]+)\)$').firstMatch(input.trim());
  final text = link?[1] ?? input.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null ||
      !['https', 'http'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.host.contains('%')) {
    return null;
  }
  return uri;
}

/// Consultazione accanto al campo di importazione. Il documento in bozza
/// rimane nell'editor Flutter, indipendente dalla navigazione.
class FlowBrowser extends StatefulWidget {
  const FlowBrowser({super.key, required this.onClose, required this.tr});
  final VoidCallback onClose;
  final String Function(String, String, String) tr;

  @override
  State<FlowBrowser> createState() => _FlowBrowserState();
}

class _FlowBrowserState extends State<FlowBrowser> {
  final _address = TextEditingController();
  final _web = WebviewController();
  final List<StreamSubscription<dynamic>> _listeners = [];
  bool _ready = false;
  bool _loading = false;
  bool _initialized = false;
  HistoryChanged _history = const HistoryChanged(false, false);
  String? _error;
  String get _failed => widget.tr(
      'Pagina non disponibile', 'Page unavailable', 'Página indisponível');

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      if (await WebviewController.getWebViewVersion() == null) {
        throw StateError('WebView2');
      }
      if (!mounted) return;
      await _web.initialize();
      _initialized = true;
      if (!mounted) {
        await _web.dispose();
        return;
      }
      await _web.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      if (!mounted) return;
      _listeners.add(_web.url.listen((value) {
        if (!mounted || value == 'about:blank') return;
        _address.text = value;
      }));
      _listeners.add(_web.loadingState.listen((value) {
        if (mounted) {
          setState(() {
            _loading = value == LoadingState.loading;
            if (_loading) _error = null;
          });
        }
      }));
      _listeners.add(_web.historyChanged.listen((value) {
        if (mounted) setState(() => _history = value);
      }));
      _listeners.add(_web.onLoadError.listen((value) {
        if (mounted) setState(() => _error = _failed);
      }));
      setState(() => _ready = true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = widget.tr('WebView2 non disponibile',
            'WebView2 unavailable', 'WebView2 indisponível'));
      }
    }
  }

  Future<void> _navigate() async {
    final uri = browserAddress(_address.text);
    if (uri == null) {
      setState(() => _error = widget.tr('Controlla l’indirizzo',
          'Check the address', 'Verifique o endereço'));
      return;
    }
    setState(() => _error = null);
    FocusScope.of(context).unfocus();
    try {
      await _web.loadUrl(uri.toString());
    } catch (_) {
      if (mounted) setState(() => _error = _failed);
    }
  }

  @override
  void dispose() {
    for (final listener in _listeners) {
      listener.cancel();
    }
    if (_initialized) _web.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    return Column(children: [
      Row(children: [
        IconButton(
            tooltip: tr('Indietro', 'Back', 'Voltar'),
            icon: const Icon(Icons.arrow_back),
            onPressed: _history.canGoBack ? _web.goBack : null),
        IconButton(
            tooltip: tr('Avanti', 'Forward', 'Avançar'),
            icon: const Icon(Icons.arrow_forward),
            onPressed: _history.canGoForward ? _web.goForward : null),
        IconButton(
            tooltip: tr('Ricarica', 'Reload', 'Recarregar'),
            icon: const Icon(Icons.refresh),
            onPressed: _ready ? _web.reload : null),
        const Spacer(),
        IconButton(
            tooltip: tr('Chiudi browser', 'Close browser', 'Fechar navegador'),
            icon: const Icon(Icons.close),
            onPressed: widget.onClose),
      ]),
      TextField(
          controller: _address,
          autofocus: true,
          keyboardType: TextInputType.url,
          onSubmitted: _ready ? (_) => _navigate() : null,
          decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              hintText: tr('Incolla un indirizzo web', 'Paste a web address',
                  'Cole o endereço'),
              suffixIcon: IconButton(
                  tooltip: tr('Apri', 'Open', 'Abrir'),
                  onPressed: _ready ? _navigate : null,
                  icon: const Icon(Icons.arrow_forward)))),
      if (_loading || (!_ready && _error == null))
        const LinearProgressIndicator(minHeight: 2),
      if (_error != null)
        Text(_error!, style: const TextStyle(color: Palette.bassRed)),
      const SizedBox(height: 8),
      Expanded(
          child: _ready
              ? Webview(_web,
                  permissionRequested: (_, __, ___) =>
                      WebviewPermissionDecision.deny)
              : const SizedBox()),
    ]);
  }
}
