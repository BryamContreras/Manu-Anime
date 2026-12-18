import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/catalog.dart';
import '../appearance/glass_popups.dart';
import 'airing_calendar.dart';
import 'catalog_availability.dart';
import 'catalog_widgets.dart';
import 'poster_carousel.dart';

enum CatalogSection { home, explore, schedule }

class CatalogView extends StatefulWidget {
  const CatalogView({
    required this.section,
    required this.repository,
    required this.checkEpisodeSources,
    required this.onOpenAnime,
    this.homeBanner,
    this.continueWatching,
    this.searchFocusRequest = 0,
    this.active = true,
    super.key,
  });

  final CatalogSection section;
  final CatalogRepository repository;
  final CheckCatalogEpisode checkEpisodeSources;
  final ValueChanged<Anime> onOpenAnime;
  final Widget? homeBanner;
  final Widget? continueWatching;
  final int searchFocusRequest;
  final bool active;

  @override
  State<CatalogView> createState() => _CatalogViewState();
}

class _CatalogViewState extends State<CatalogView>
    with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _availability = CatalogAvailability<int>();
  Timer? _searchDebounce;
  bool _searchPending = false;
  int? _genre;
  AnimeFormat? _format;
  int _page = 1;
  Future<CatalogPage<Anime>>? _seasonal;
  Future<CatalogPage<Anime>>? _popular;
  Future<CatalogPage<Anime>>? _results;
  Future<List<AnimeGenre>>? _genres;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadSection();
    if (widget.searchFocusRequest != 0) _requestSearchFocus();
  }

  @override
  void didUpdateWidget(CatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section ||
        oldWidget.repository != widget.repository) {
      _page = 1;
      _searchPending = false;
      _searchDebounce?.cancel();
      _availability.reset();
      _loadSection();
    } else if (widget.section == CatalogSection.explore) {
      if (oldWidget.checkEpisodeSources != widget.checkEpisodeSources) {
        _availability.reset();
      }
      if (widget.active) {
        if (!oldWidget.active && _searchPending) {
          _loadPage(1);
        } else if (!oldWidget.active ||
            oldWidget.checkEpisodeSources != widget.checkEpisodeSources) {
          _scanPage();
        }
      } else if (oldWidget.active) {
        _searchDebounce?.cancel();
        _availability.pause();
      }
    }
    if (oldWidget.searchFocusRequest != widget.searchFocusRequest) {
      _requestSearchFocus();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _availability.pause();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _requestSearchFocus() {
    if (widget.section != CatalogSection.explore) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active) _searchFocus.requestFocus();
    });
  }

  void _loadSection() {
    switch (widget.section) {
      case CatalogSection.home:
        _seasonal = widget.repository.seasonal();
        _popular = widget.repository.popular();
      case CatalogSection.explore:
        _genres = widget.repository.genres();
        _results = _searchPage(_page);
        _scanPage();
      case CatalogSection.schedule:
        break;
    }
  }

  Future<CatalogPage<Anime>> _searchPage(int page) => widget.repository.search(
    query: _search.text.trim(),
    genreId: _genre,
    format: _format,
    page: page,
  );

  void _loadPage(int page) {
    _searchDebounce?.cancel();
    setState(() {
      _page = page;
      _searchPending = false;
      _availability.reset();
      _results = _searchPage(page);
      _scanPage();
    });
  }

  void _scanPage({bool retry = false}) {
    final results = _results;
    if (!widget.active || _searchPending || results == null) return;
    unawaited(
      _availability.scan(
        results.then(
          (page) => [
            for (final anime in page.items)
              if (anime.status != AnimeStatus.upcoming)
                (key: anime.id, anime: anime, episode: 1),
          ],
        ),
        check: widget.checkEpisodeSources,
        onChanged: () {
          if (mounted) setState(() {});
        },
        retry: retry,
      ),
    );
  }

  void _queueSearch(String _) {
    _searchDebounce?.cancel();
    setState(() {
      _searchPending = true;
      _availability.pause();
      _searchDebounce = Timer(
        const Duration(milliseconds: 350),
        () => _loadPage(1),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final margin = constraints.maxWidth < 620 ? 16.0 : 32.0;
        return SingleChildScrollView(
          key: PageStorageKey(widget.section),
          padding: EdgeInsets.fromLTRB(
            margin,
            12,
            margin,
            34 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: switch (widget.section) {
                CatalogSection.home => _buildHome(),
                CatalogSection.explore => _buildExplore(),
                CatalogSection.schedule => AiringCalendar(
                  repository: widget.repository,
                  onOpenAnime: widget.onOpenAnime,
                  checkEpisodeSources: widget.checkEpisodeSources,
                  active: widget.active,
                ),
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildHome() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?widget.homeBanner,
        if (widget.continueWatching case final resume?) ...[
          resume,
          const SizedBox(height: 18),
        ],
        _PosterShelf(
          title: 'Esta temporada',
          results: _seasonal!,
          onOpen: widget.onOpenAnime,
          onRetry: () => setState(() {
            _seasonal = widget.repository.seasonal();
          }),
        ),
        const SizedBox(height: 26),
        _PosterShelf(
          title: 'Más populares',
          results: _popular!,
          onOpen: widget.onOpenAnime,
          onRetry: () => setState(() {
            _popular = widget.repository.popular();
          }),
        ),
      ],
    );
  }

  Widget _buildExplore() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Explorar', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 18),
        TextField(
          controller: _search,
          focusNode: _searchFocus,
          onChanged: _queueSearch,
          onSubmitted: (_) => _loadPage(1),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Buscar anime por nombre',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: ListenableBuilder(
              listenable: _search,
              builder: (context, _) => _search.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: 'Borrar búsqueda',
                      onPressed: () {
                        _search.clear();
                        _loadPage(1);
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final available = constraints.maxWidth;
            final genreWidth = available < 360 ? available : 250.0;
            final formatWidth = available < 360 ? available : 215.0;
            return Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: genreWidth,
                  child: FutureBuilder(
                    future: _genres,
                    builder: (context, snapshot) {
                      final genres = snapshot.data ?? const <AnimeGenre>[];
                      return _FilterControl<int>(
                        value: _genre,
                        label: 'Todos los géneros',
                        entries: [
                          for (final genre in genres) (genre.id, genre.name),
                        ],
                        onChanged: (value) {
                          _genre = value;
                          _loadPage(1);
                        },
                      );
                    },
                  ),
                ),
                SizedBox(
                  width: formatWidth,
                  child: _FilterControl<AnimeFormat>(
                    value: _format,
                    label: 'Todos los formatos',
                    entries: [
                      for (final format in AnimeFormat.values)
                        if (format != AnimeFormat.unknown)
                          (format, format.label),
                    ],
                    onChanged: (value) {
                      _format = value;
                      _loadPage(1);
                    },
                  ),
                ),
                if (_genre != null || _format != null)
                  TextButton.icon(
                    onPressed: () {
                      _format = null;
                      _genre = null;
                      _loadPage(1);
                    },
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                    label: const Text('Limpiar filtros'),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 25),
        _buildResults(
          emptyMessage: 'No hay animes que coincidan con la búsqueda.',
        ),
      ],
    );
  }

  Widget _buildResults({required String emptyMessage}) {
    if (_searchPending) return const _CatalogLoading();
    return FutureBuilder(
      future: _results,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _CatalogLoading();
        }
        if (snapshot.hasError) {
          return CatalogError(
            message: switch (snapshot.error) {
              CatalogException(:final message) => message,
              _ => 'No se pudo conectar con el catálogo.',
            },
            onRetry: () => _loadPage(_page),
          );
        }
        final result = snapshot.data;
        final visibleItems = [
          for (final anime in result?.items ?? const <Anime>[])
            if (_availability.providersFor(anime.id).isNotEmpty) anime,
        ];
        final checking = _availability.checking;
        return Column(
          children: [
            if (checking) const CatalogSourceProgress(),
            if (visibleItems.isNotEmpty)
              GridView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: visibleItems.length,
                findChildIndexCallback: (key) {
                  if (key is! ValueKey<int>) return null;
                  final index = visibleItems.indexWhere(
                    (anime) => anime.id == key.value,
                  );
                  return index == -1 ? null : index;
                },
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: CatalogPosterCard.exploreMaxCrossAxisExtent,
                  childAspectRatio: CatalogPosterCard.exploreCardAspectRatio,
                  mainAxisSpacing: 19,
                  crossAxisSpacing: CatalogPosterCard.exploreCrossAxisSpacing,
                ),
                itemBuilder: (context, index) {
                  final anime = visibleItems[index];
                  return AnimePosterCard(
                    key: ValueKey(anime.id),
                    anime: anime,
                    sourceProviders: _availability.providersFor(anime.id),
                    onTap: () => widget.onOpenAnime(anime),
                  );
                },
              )
            else if (!checking)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  result == null || result.items.isEmpty
                      ? emptyMessage
                      : _availability.hasUnverified
                      ? 'No se pudo confirmar la disponibilidad de los títulos.'
                      : 'No se encontraron títulos con servidores compatibles en esta página.',
                  textAlign: TextAlign.center,
                ),
              ),
            if (!checking && _availability.hasUnverified)
              CatalogSourceRetry(
                onPressed: () => setState(() => _scanPage(retry: true)),
              ),
            if (_page > 1 || (result?.hasNextPage ?? false))
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton.outlined(
                      tooltip: 'Página anterior',
                      onPressed: _page > 1 ? () => _loadPage(_page - 1) : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text('Página $_page'),
                    ),
                    IconButton.outlined(
                      tooltip: 'Página siguiente',
                      onPressed: (result?.hasNextPage ?? false)
                          ? () => _loadPage(_page + 1)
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

class _PosterShelf extends StatelessWidget {
  const _PosterShelf({
    required this.title,
    required this.results,
    required this.onOpen,
    required this.onRetry,
  });

  final String title;
  final Future<CatalogPage<Anime>> results;
  final ValueChanged<Anime> onOpen;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        FutureBuilder(
          future: results,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const _CatalogLoading();
            }
            if (snapshot.hasError) {
              return CatalogError(
                message: switch (snapshot.error) {
                  CatalogException(:final message) => message,
                  _ => 'No se pudo cargar esta sección.',
                },
                onRetry: onRetry,
              );
            }
            final anime = snapshot.data?.items ?? const <Anime>[];
            if (anime.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text('Todavía no hay títulos disponibles.'),
              );
            }
            return LayoutBuilder(
              builder: (context, constraints) {
                final width = CatalogPosterCard.shelfWidth(constraints.maxWidth);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (snapshot.data?.isOffline ?? false)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Último catálogo guardado',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          TextButton(
                            onPressed: onRetry,
                            child: const Text('Reintentar'),
                          ),
                        ],
                      ),
                    PosterCarousel(
                      height: width / CatalogPosterCard.exploreCardAspectRatio,
                      itemWidth: width,
                      itemCount: anime.length,
                      itemBuilder: (context, index) {
                        final item = anime[index];
                        return AnimePosterCard(
                          key: ValueKey(item.id),
                          anime: item,
                          onTap: () => onOpen(item),
                        );
                      },
                    ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _CatalogLoading extends StatelessWidget {
  const _CatalogLoading();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 140,
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

class _FilterControl<T> extends StatelessWidget {
  const _FilterControl({
    required this.value,
    required this.label,
    required this.entries,
    required this.onChanged,
  });

  final T? value;
  final String label;
  final List<(T, String)> entries;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GlassSelect<T>(
      value: value,
      label: label,
      options: [(null, label), ...entries],
      onChanged: onChanged,
      decoration: InputDecoration(
        filled: true,
        fillColor: colors.surfaceContainer,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.outlineVariant),
        ),
      ),
    );
  }
}
