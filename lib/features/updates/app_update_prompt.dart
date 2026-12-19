import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../appearance/glass_popups.dart';
import 'app_update_service.dart';

class AppUpdatePrompt extends StatefulWidget {
  const AppUpdatePrompt({
    required this.builder,
    this.service,
    this.openDownload,
    super.key,
  });

  final Widget Function(BuildContext, Future<void> Function()) builder;
  final AppUpdateService? service;
  final Future<bool> Function(Uri)? openDownload;

  @override
  State<AppUpdatePrompt> createState() => _AppUpdatePromptState();
}

class _AppUpdatePromptState extends State<AppUpdatePrompt> {
  late final _service = widget.service ?? AppUpdateService();
  bool _readingStoredState = true;
  bool _manualCheck = false;
  Future<void>? _pendingCheck;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    final required = await _service.requiredAtStartup();
    if (!mounted) return;
    setState(() => _readingStoredState = false);
    if (required != null) {
      await _showUpdate(required, recheckOnOpen: true);
    } else {
      await _check();
    }
  }

  Future<void> _checkManually() {
    _manualCheck = true;
    return _check();
  }

  Future<void> _check() => _pendingCheck ??= _checkAndShow().whenComplete(() {
    _pendingCheck = null;
    _manualCheck = false;
  });

  Future<void> _checkAndShow() async {
    final result = await _service.check();
    if (!mounted) return;
    switch (result.status) {
      case AppUpdateStatus.available:
      case AppUpdateStatus.required:
        await _showUpdate(result);
      case AppUpdateStatus.current:
      case AppUpdateStatus.unavailable:
        if (!_manualCheck) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.status == AppUpdateStatus.current
                  ? 'Ya tienes la versión más reciente.'
                  : 'No se pudo buscar actualizaciones. Inténtalo de nuevo.',
            ),
          ),
        );
    }
  }

  Future<void> _showUpdate(
    AppUpdateResult result, {
    bool recheckOnOpen = false,
  }) => showGlassDialog<void>(
    context: context,
    barrierDismissible: result.status != AppUpdateStatus.required,
    builder: (_) => _UpdateDialog(
      result: result,
      checkAgain: _service.check,
      recheckOnOpen: recheckOnOpen,
      openDownload:
          widget.openDownload ??
          (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
    ),
  );

  @override
  Widget build(BuildContext context) => _readingStoredState
      ? const Scaffold(body: Center(child: CircularProgressIndicator()))
      : widget.builder(context, _checkManually);
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.result,
    required this.checkAgain,
    required this.recheckOnOpen,
    required this.openDownload,
  });

  final AppUpdateResult result;
  final Future<AppUpdateResult> Function() checkAgain;
  final bool recheckOnOpen;
  final Future<bool> Function(Uri) openDownload;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  static final _downloadPage = Uri.https('manu-anime.pages.dev', '/');
  late AppUpdateResult _result = widget.result;
  bool _checking = false;
  bool _opening = false;
  String? _feedback;

  bool get _required => _result.status == AppUpdateStatus.required;

  @override
  void initState() {
    super.initState();
    if (widget.recheckOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_checking) unawaited(_recheck());
      });
    }
  }

  Future<void> _download() async {
    setState(() {
      _opening = true;
      _feedback = null;
    });
    var opened = false;
    try {
      opened = await widget.openDownload(_downloadPage);
    } catch (_) {
      // The browser may be unavailable on this device.
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      if (!opened) _feedback = 'No se pudo abrir la página de descarga.';
    });
  }

  Future<void> _recheck() async {
    setState(() {
      _checking = true;
      _feedback = null;
    });
    final checked = await widget.checkAgain();
    if (!mounted) return;
    if (checked.status == AppUpdateStatus.current) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _checking = false;
      if (checked.status == AppUpdateStatus.required) _result = checked;
      if (!checked.releaseConfirmed) {
        _feedback = 'No se pudo buscar actualizaciones. Inténtalo de nuevo.';
      }
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_required,
    child: AlertDialog(
      scrollable: true,
      icon: Icon(
        _required
            ? Icons.system_update_rounded
            : Icons.system_update_alt_rounded,
      ),
      title: Text(
        _required ? 'Actualización obligatoria' : 'Nueva versión disponible',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _required
                ? 'Descarga e instala la nueva versión para seguir usando Manu Anime.'
                : 'Ya puedes descargar una nueva versión de Manu Anime.',
          ),
          const SizedBox(height: 12),
          Text('Versión instalada ${_result.installedVersion}'),
          Text('Versión disponible ${_result.latestVersion}'),
          if (_checking || _feedback != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(_checking ? 'Comprobando versión…' : _feedback!),
            ),
          ],
        ],
      ),
      actions: [
        if (_required)
          TextButton(
            onPressed: _checking || _opening ? null : _recheck,
            child: const Text('Volver a comprobar'),
          )
        else
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Más tarde'),
          ),
        FilledButton.icon(
          onPressed: _opening || _checking ? null : _download,
          icon: const Icon(Icons.download_rounded),
          label: const Text('Descargar'),
        ),
      ],
    ),
  );
}
