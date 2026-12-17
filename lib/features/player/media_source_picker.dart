import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../appearance/glass_popups.dart';

const videoTypes = XTypeGroup(
  label: 'Archivos de video',
  extensions: ['mp4', 'mkv', 'webm', 'mov', 'm4v', 'avi', 'ts', 'm3u8'],
  mimeTypes: [
    'video/*',
    'application/vnd.apple.mpegurl',
    'application/x-mpegurl',
  ],
  uniformTypeIdentifiers: ['public.movie', 'public.audiovisual-content'],
  webWildCards: ['video/*'],
);

const subtitleTypes = XTypeGroup(
  label: 'Archivos de subtítulos',
  extensions: ['srt', 'vtt', 'ass', 'ssa'],
  mimeTypes: ['text/*', 'application/x-subrip', 'application/octet-stream'],
  uniformTypeIdentifiers: ['public.text', 'public.data'],
  webWildCards: ['text/*'],
);

Uri? parseVideoUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (uri.userInfo.isNotEmpty || uri.hasFragment) return null;
  return uri;
}

bool isRemoteVideo(String source) => parseVideoUrl(source) != null;

String mediaSourceLabel(String source) {
  final url = parseVideoUrl(source);
  if (url != null) return url.host;
  final name = source.split(RegExp(r'[/\\]')).last;
  return name.isEmpty ? 'Archivo local' : name;
}

Future<Uri?> showVideoUrlDialog(
  BuildContext context, {
  bool forDownload = false,
}) => showGlassDialog<Uri>(
  context: context,
  builder: (context) => _VideoUrlDialog(forDownload: forDownload),
);

class _VideoUrlDialog extends StatefulWidget {
  const _VideoUrlDialog({required this.forDownload});

  final bool forDownload;

  @override
  State<_VideoUrlDialog> createState() => _VideoUrlDialogState();
}

class _VideoUrlDialogState extends State<_VideoUrlDialog> {
  final _controller = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState?.validate() != true) return;
    Navigator.pop(context, parseVideoUrl(_controller.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.forDownload ? 'Descargar video' : 'Abrir enlace'),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.forDownload
                    ? 'Pega el enlace directo a un archivo de video.'
                    : 'Pega el enlace directo a un video o a una lista HLS.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: _controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Enlace del video',
                  hintText: 'https://…',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
                validator: (value) => parseVideoUrl(value ?? '') == null
                    ? 'Introduce una dirección HTTP o HTTPS válida.'
                    : null,
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.forDownload ? 'Descargar' : 'Reproducir'),
        ),
      ],
    );
  }
}
