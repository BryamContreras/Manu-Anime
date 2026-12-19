import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:url_launcher/url_launcher.dart';

import '../../data/anilist_catalog.dart';
import '../../data/catalog.dart';
import '../../data/synopsis_translator.dart';
import '../appearance/glass_popups.dart';
import '../media_colors.dart';
import '../player/episode_download_manager.dart';
import '../player/playback_store.dart';
import 'catalog_widgets.dart';

class AnimeDetails extends StatefulWidget {
  const AnimeDetails({
    required this.anime,
    required this.repository,
    required this.translator,
    required this.onBack,
    required this.onPlay,
    required this.onDownload,
    super.key,
  });

  final Anime anime;
  final CatalogRepository repository;
  final SynopsisTranslator translator;
  final VoidCallback onBack;
  final void Function(Anime anime, Episode episode) onDownload;
  final Future<void> Function(
    Anime anime,
    int episode, {
    required bool resume,
    required bool startFromBeginning,
  })
  onPlay;

  @override
  State<AnimeDetails> createState() => _AnimeDetailsState();
}

typedef _Continuation = ({int episode, PlaybackRecord? record});

class _AnimeDetailsState extends State<AnimeDetails> {
  late Future<Anime> _detail;
  late Future<EpisodePage> _episodes;
  late Future<_Continuation?> _continuation;
  int _page = 1;
  bool _openingEpisode = false;

  @override
  void initState() {
    super.initState();
    _detail = widget.repository.detail(widget.anime.id);
    _episodes = _episodePage(1);
    _continuation = _resumePoint();
  }

  Future<_Continuation?> _resumePoint() async {
    try {
      final anime = await _detail;
      final record = await PlaybackStore.instance.latestEpisode(
        anime.id,
        legacyAnimeId: anime.kitsuId,
      );
      final number = record?.episode?.number;
      if (record == null || number == null) return null;
      if (!record.completed) return (episode: number, record: record);
      if (anime.format != AnimeFormat.movie &&
          await widget.repository.hasPublishedEpisode(anime.id, number + 1)) {
        return (episode: number + 1, record: null);
      }
    } on Exception {
      // Episode selection remains available without saved progress.
    }
    return null;
  }

  void _loadEpisodes(int page, {bool refresh = false}) {
    setState(() {
      _page = page;
      if (refresh) _detail = widget.repository.detail(widget.anime.id);
      _episodes = _episodePage(page, refresh: refresh);
      if (refresh) _continuation = _resumePoint();
    });
  }

  Future<EpisodePage> _episodePage(int page, {bool refresh = false}) async {
    final anime = await _detail;
    if (anime.status == AnimeStatus.upcoming) {
      return EpisodePage(
        items: const [],
        page: page,
        hasNextPage: false,
        source: anime.anilistId == null ? 'Kitsu' : 'AniList',
      );
    }
    return widget.repository.episodes(anime.id, page: page, refresh: refresh);
  }

  Future<void> _findEpisode(Anime anime) async {
    final form = GlobalKey<FormState>();
    int? episode;
    final selected = await showGlassDialog<int>(
      context: context,
      builder: (dialogContext) {
        void find() {
          final state = form.currentState;
          if (state == null || !state.validate()) return;
          state.save();
          Navigator.of(dialogContext).pop(episode);
        }

        return AlertDialog(
          title: const Text('Buscar episodio'),
          content: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.search,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Número de episodio',
                prefixIcon: Icon(Icons.numbers_rounded),
              ),
              validator: (text) {
                final value = int.tryParse(text ?? '');
                if (value == null || value <= 0) {
                  return 'Introduce un número mayor que cero.';
                }
                return null;
              },
              onSaved: (text) => episode = int.parse(text!),
              onFieldSubmitted: (_) => find(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: find,
              child: const Text('Buscar servidores'),
            ),
          ],
        );
      },
    );
    if (!mounted || selected == null) return;
    var outsideEdition = false;
    try {
      outsideEdition = await widget.repository.isOutsideEdition(
        anime.id,
        selected,
      );
    } on Exception {
      // An unavailable catalog cannot establish a limit for manual searches.
    }
    if (!mounted) return;
    if (outsideEdition) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ese número queda fuera de los episodios confirmados para esta ficha.',
          ),
        ),
      );
      return;
    }
    await _playEpisode(anime, selected);
  }

  Future<void> _playEpisode(
    Anime fallback,
    int episode, {
    bool resume = false,
    bool startFromBeginning = false,
  }) async {
    if (_openingEpisode) return;
    _openingEpisode = true;
    try {
      Anime anime;
      try {
        anime = await _detail;
      } on CatalogException {
        anime = fallback;
      } on AniListCatalogException {
        anime = fallback;
      }
      if (mounted) {
        await widget.onPlay(
          anime,
          episode,
          resume: resume,
          startFromBeginning: startFromBeginning,
        );
        if (mounted) {
          setState(() {
            _continuation = _resumePoint();
          });
        }
      }
    } finally {
      _openingEpisode = false;
    }
  }

  Future<void> _downloadEpisode(Anime fallback, Episode episode) async {
    Anime anime;
    try {
      anime = await _detail;
    } on CatalogException {
      anime = fallback;
    } on AniListCatalogException {
      anime = fallback;
    }
    if (mounted) widget.onDownload(anime, episode);
  }

  Future<void> _openLink(String value) async {
    final uri = Uri.tryParse(value);
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.hasAuthority &&
          await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {
      // The system browser may be unavailable.
    }
    if (mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No se pudo abrir el enlace.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final padding = switch (constraints.maxWidth) {
              >= 1200 => 24.0,
              >= 650 => 16.0,
              _ => 10.0,
            };
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(padding, 12, padding, 38),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1840),
                  child: FutureBuilder(
                    future: _detail,
                    initialData: widget.anime,
                    builder: (context, snapshot) {
                      final anime = snapshot.data ?? widget.anime;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: widget.onBack,
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                size: 19,
                              ),
                              label: const Text('Volver'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          _DetailHeader(
                            anime: anime,
                            continuation: _continuation,
                            onPlay: () => _playEpisode(
                              anime,
                              1,
                              startFromBeginning: true,
                            ),
                            onContinue: (point) => _playEpisode(
                              anime,
                              point.episode,
                              resume: point.record != null,
                            ),
                          ),
                          const SizedBox(height: 10),
                          _Synopsis(
                            anime: anime,
                            translator: widget.translator,
                          ),
                          const SizedBox(height: 12),
                          _buildEpisodes(anime),
                          if (anime.watchLinks.isNotEmpty ||
                              anime.externalUrl != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Enlaces',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final link in anime.watchLinks)
                                  TextButton.icon(
                                    onPressed: () => _openLink(link.url),
                                    icon: const Icon(
                                      Icons.open_in_new_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Ver ficha en ${link.provider}',
                                    ),
                                  ),
                                if (anime.externalUrl case final source?)
                                  TextButton.icon(
                                    onPressed: () => _openLink(source),
                                    icon: const Icon(
                                      Icons.open_in_new_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      anime.anilistId != null
                                          ? 'Ver ficha en AniList'
                                          : 'Ver ficha del catálogo',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildEpisodes(Anime anime) {
    final theme = Theme.of(context);
    final isMovie = anime.format == AnimeFormat.movie;
    final upcoming = anime.status == AnimeStatus.upcoming;
    return FutureBuilder(
      future: _episodes,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final items = [
          for (final episode in snapshot.data?.items ?? const <Episode>[])
            if (episode.number > 0) episode,
        ];
        final hasNext = snapshot.data?.hasNextPage ?? false;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isMovie ? 'Reproducción' : 'Episodios',
                    style: theme.textTheme.titleLarge,
                  ),
                  if (!upcoming)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!isMovie)
                          if (constraints.maxWidth < 390)
                            IconButton(
                              tooltip: 'Buscar por número',
                              onPressed: () => _findEpisode(anime),
                              icon: const Icon(Icons.manage_search_rounded),
                            )
                          else
                            TextButton.icon(
                              onPressed: () => _findEpisode(anime),
                              icon: const Icon(Icons.manage_search_rounded),
                              label: const Text('Buscar por número'),
                            ),
                        IconButton(
                          tooltip: 'Actualizar episodios',
                          onPressed: loading
                              ? null
                              : () => _loadEpisodes(_page, refresh: true),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (upcoming)
              const Text('El estreno todavía figura como pendiente.')
            else if (loading)
              const Padding(
                padding: EdgeInsets.all(22),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (snapshot.hasError)
              CatalogError(
                message: 'No se pudo cargar la información de los episodios.',
                onRetry: () => _loadEpisodes(_page, refresh: true),
              )
            else if (items.isEmpty)
              Text(
                isMovie
                    ? 'La disponibilidad se comprueba al buscar servidores.'
                    : 'El catálogo no confirma episodios en esta página. Puedes buscar por número.',
                style: theme.textTheme.bodyMedium,
              )
            else
              _EpisodeList(
                items: items,
                anime: anime,
                onPlay: (episode) => _playEpisode(anime, episode.number),
                onDownload: (episode) => _downloadEpisode(anime, episode),
              ),
            if (!upcoming && !loading && (_page > 1 || hasNext))
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton.outlined(
                      tooltip: 'Episodios anteriores',
                      onPressed: _page > 1
                          ? () => _loadEpisodes(_page - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          'Página $_page',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    IconButton.outlined(
                      tooltip: 'Episodios siguientes',
                      onPressed: hasNext
                          ? () => _loadEpisodes(_page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader({
    required this.anime,
    required this.continuation,
    required this.onPlay,
    required this.onContinue,
  });

  final Anime anime;
  final Future<_Continuation?> continuation;
  final VoidCallback onPlay;
  final ValueChanged<_Continuation> onContinue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final typography = Theme.of(context).textTheme;
    final backdrop = scheme.brightness == Brightness.dark
        ? scheme.surface
        : const Color(0xFF101726);
    final canPlay = anime.status != AnimeStatus.upcoming;
    final actions = FutureBuilder(
      future: continuation,
      builder: (context, snapshot) => _DetailActions(
        anime: anime,
        continuation: snapshot.data,
        onPlay: onPlay,
        onContinue: onContinue,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 580;
        final narrow = constraints.maxWidth < 360;
        final posterWidth = (65 + constraints.maxWidth * .17).clamp(
          94.0,
          228.0,
        );
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimeArtwork(
                  url: anime.bannerUrl ?? anime.posterUrl,
                  alignment: Alignment.topCenter,
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.topRight,
                      colors: [
                        backdrop,
                        backdrop.withValues(alpha: .96),
                        backdrop.withValues(alpha: .38),
                      ],
                      stops: const [0, .51, 1],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(compact ? 12 : 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: posterWidth,
                          child: AspectRatio(
                            aspectRatio: .68,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: AnimeArtwork(url: anime.posterUrl),
                            ),
                          ),
                        ),
                        SizedBox(width: compact ? 12 : 22),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                anime.title,
                                style:
                                    (compact
                                            ? (narrow
                                                  ? typography.titleLarge
                                                  : typography.headlineSmall)
                                            : typography.displaySmall)
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          height: 1.1,
                                        ),
                              ),
                              if (anime.subtitle.isNotEmpty &&
                                  anime.subtitle != anime.title)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    anime.subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: typography.bodyMedium?.copyWith(
                                      color: const Color(0xFFD3D8E8),
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 10,
                                runSpacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  for (final item in [
                                    anime.format.label,
                                    if (anime.year case final year?) '$year',
                                    if (anime.episodeCount case final count?
                                        when count > 0)
                                      '$count ${count == 1 ? 'episodio informado' : 'episodios informados'}',
                                    anime.status == AnimeStatus.unknown
                                        ? 'Estado sin confirmar'
                                        : '${anime.status.label} (${anime.anilistId == null ? 'Kitsu' : 'AniList'})',
                                  ])
                                    Text(
                                      item,
                                      style: typography.labelMedium?.copyWith(
                                        color: Colors.white,
                                      ),
                                    ),
                                  if (anime.score case final score?
                                      when score > 0)
                                    Text(
                                      '★ ${score.toStringAsFixed(1)}',
                                      style: typography.labelMedium?.copyWith(
                                        color: scheme.accentOnDark,
                                      ),
                                    ),
                                ],
                              ),
                              if (!compact && anime.genres.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                _Genres(genres: anime.genres),
                              ],
                              if (!compact && canPlay) ...[
                                const SizedBox(height: 16),
                                actions,
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (compact && anime.genres.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _Genres(genres: anime.genres),
                    ],
                    if (compact && canPlay) ...[
                      const SizedBox(height: 12),
                      actions,
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DetailActions extends StatelessWidget {
  const _DetailActions({
    required this.anime,
    required this.continuation,
    required this.onPlay,
    required this.onContinue,
  });

  final Anime anime;
  final _Continuation? continuation;
  final VoidCallback onPlay;
  final ValueChanged<_Continuation> onContinue;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final filledStyle = FilledButton.styleFrom(
      backgroundColor: colors.accentOnDark,
      foregroundColor: colors.onAccentOnDark,
    );
    final startLabel = anime.format == AnimeFormat.movie
        ? 'Ver película'
        : 'Ver episodio 1';

    return Wrap(
      spacing: 9,
      runSpacing: 9,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (continuation case final point?) ...[
          FilledButton.icon(
            onPressed: () => onContinue(point),
            style: filledStyle,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              anime.format == AnimeFormat.movie
                  ? 'Continuar película'
                  : 'Continuar · Ep. ${point.episode}',
            ),
          ),
          OutlinedButton.icon(
            onPressed: onPlay,
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.accentOnDark,
              side: const BorderSide(color: Colors.white38),
            ),
            icon: const Icon(Icons.replay_rounded),
            label: Text(startLabel),
          ),
        ] else
          FilledButton.icon(
            onPressed: onPlay,
            style: filledStyle,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(startLabel),
          ),
      ],
    );
  }
}

class _Synopsis extends StatefulWidget {
  const _Synopsis({required this.anime, required this.translator});

  final Anime anime;
  final SynopsisTranslator translator;

  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis> {
  late String _original = _plainSynopsis(widget.anime.synopsis);
  String? _translated;
  String? _error;
  bool _showTranslation = false;
  bool _translating = false;
  bool _expanded = false;
  int _translationRevision = 0;

  @override
  void didUpdateWidget(covariant _Synopsis oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.anime.synopsis != oldWidget.anime.synopsis) {
      _translationRevision++;
      _original = _plainSynopsis(widget.anime.synopsis);
      _translated = null;
      _error = null;
      _showTranslation = false;
      _translating = false;
      _expanded = false;
    }
  }

  Future<void> _toggleTranslation() async {
    if (_translating) return;
    if (_translated != null) {
      setState(() => _showTranslation = !_showTranslation);
      return;
    }
    final original = _original;
    final revision = ++_translationRevision;
    setState(() {
      _translating = true;
      _error = null;
    });
    try {
      final translated = await widget.translator.translate(original);
      if (mounted && _translationRevision == revision) {
        setState(() {
          _translated = translated;
          _showTranslation = true;
        });
      }
    } on SynopsisTranslationException catch (error) {
      if (mounted && _translationRevision == revision) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted && _translationRevision == revision) {
        setState(() => _translating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = _showTranslation
        ? _translated!
        : _original.isEmpty
        ? 'Sin sinopsis disponible.'
        : _original;
    final style = theme.textTheme.bodyMedium?.copyWith(
      height: 1.55,
      color: colors.onSurfaceVariant,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 14,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Sinopsis', style: theme.textTheme.titleLarge),
                if (_original.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: _translating ? null : _toggleTranslation,
                    icon: _translating
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _showTranslation
                                ? Icons.undo_rounded
                                : Icons.translate_rounded,
                            size: 18,
                          ),
                    label: Text(switch ((_translating, _showTranslation)) {
                      (true, _) => 'Traduciendo…',
                      (_, true) => 'Ver original',
                      _ => 'Traducir',
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                var measureStyle = DefaultTextStyle.of(context).style
                    .merge(style);
                if (MediaQuery.boldTextOf(context)) {
                  measureStyle = measureStyle.copyWith(
                    fontWeight: FontWeight.bold,
                  );
                }
                final painter = TextPainter(
                  text: TextSpan(text: content, style: measureStyle),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  locale: Localizations.maybeLocaleOf(context),
                  maxLines: 2,
                  ellipsis: '…',
                )..layout(maxWidth: constraints.maxWidth);
                final canExpand = painter.didExceedMaxLines;
                painter.dispose();
                final expanded = canExpand && _expanded;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: AnimatedSize(
                        alignment: Alignment.topLeft,
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: Text(
                          content,
                          maxLines: expanded ? null : 2,
                          overflow: expanded
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                    ),
                    if (canExpand)
                      IconButton(
                        tooltip: expanded
                            ? 'Mostrar menos sinopsis'
                            : 'Ver sinopsis completa',
                        color: colors.primary,
                        onPressed: () => setState(() => _expanded = !expanded),
                        icon: Icon(
                          expanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                        ),
                      ),
                  ],
                );
              },
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 10),
              Text(error, style: TextStyle(color: colors.error)),
            ],
          ],
        ),
      ),
    );
  }
}

String _plainSynopsis(String source) {
  final output = StringBuffer();

  void write(dom.Node node) {
    if (node is dom.Text) {
      output.write(node.data);
      return;
    }
    if (node is dom.Element) {
      switch (node.localName) {
        case 'script' || 'style' || 'noscript':
          return;
        case 'br':
          output.writeln();
          return;
      }
    }
    final paragraph =
        node is dom.Element &&
        const {'p', 'div', 'li', 'blockquote'}.contains(node.localName);
    if (paragraph && output.isNotEmpty) output.write('\n\n');
    for (final child in node.nodes) {
      write(child);
    }
    if (paragraph) output.write('\n\n');
  }

  write(html.parseFragment(source));
  return output
      .toString()
      .replaceAll(RegExp(r'[ \t\u00a0]+'), ' ')
      .replaceAll(RegExp(r' *\r?\n *'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

class _Genres extends StatelessWidget {
  const _Genres({required this.genres});

  final List<AnimeGenre> genres;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.accentOnDark;
    final decoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accent.withValues(alpha: .22), accent.withValues(alpha: .08)],
      ),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: accent.withValues(alpha: .24)),
    );
    final label = theme.textTheme.labelLarge?.copyWith(
      color: Colors.white,
      fontWeight: FontWeight.w600,
    );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final genre in genres)
          DecoratedBox(
            decoration: decoration,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(genre.name, style: label),
            ),
          ),
      ],
    );
  }
}

class _EpisodeList extends StatelessWidget {
  const _EpisodeList({
    required this.items,
    required this.anime,
    required this.onPlay,
    required this.onDownload,
  });

  final List<Episode> items;
  final Anime anime;
  final ValueChanged<Episode> onPlay;
  final ValueChanged<Episode> onDownload;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final thumbnailWidth = constraints.maxWidth < 460 ? 112.0 : 128.0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          for (final episode in items)
            _EpisodeCard(
              key: ValueKey(episode.number),
              anime: anime,
              episode: episode,
              thumbnailWidth: thumbnailWidth,
              onPlay: () => onPlay(episode),
              onDownload: () => onDownload(episode),
            ),
        ],
      );
    },
  );
}

class _EpisodeCard extends StatelessWidget {
  const _EpisodeCard({
    required this.anime,
    required this.episode,
    required this.thumbnailWidth,
    required this.onPlay,
    required this.onDownload,
    super.key,
  });

  final Anime anime;
  final Episode episode;
  final double thumbnailWidth;
  final VoidCallback onPlay;
  final VoidCallback onDownload;

  String _duration(int minutes) {
    if (minutes < 60) return '${minutes}m';
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    return remainder == 0 ? '${hours}h' : '${hours}h ${remainder}m';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isMovie = anime.format == AnimeFormat.movie;
    final number = episode.number;
    final label = isMovie ? 'Película' : 'Episodio $number';
    final episodeTitle = episode.namedTitle;
    return Material(
      color: colors.surfaceContainer,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPlay,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 4, 6),
          child: Row(
            children: [
              SizedBox(
                width: thumbnailWidth,
                height: thumbnailWidth * 9 / 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimeArtwork(
                        url: episode.thumbnailUrl,
                        cacheWidth:
                            (thumbnailWidth *
                                    MediaQuery.devicePixelRatioOf(context))
                                .round(),
                      ),
                      if (episode.lengthMinutes case final minutes?
                          when minutes > 0)
                        PositionedDirectional(
                          start: 3,
                          bottom: 3,
                          end: 3,
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: CatalogPosterBadge(
                                child: Text(_duration(minutes)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (episodeTitle != null)
                      Text(
                        episodeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              ListenableBuilder(
                listenable: EpisodeDownloadManager.instance,
                builder: (context, _) {
                  final downloading = EpisodeDownloadManager.instance.isActive(
                    anime.id,
                    number,
                    legacyAnimeId: anime.kitsuId,
                  );
                  return IconButton(
                    tooltip: downloading
                        ? 'Descarga en curso'
                        : isMovie
                        ? 'Descargar película'
                        : 'Descargar episodio $number',
                    onPressed: downloading ? null : onDownload,
                    icon: Icon(
                      downloading
                          ? Icons.downloading_rounded
                          : Icons.download_for_offline_outlined,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
