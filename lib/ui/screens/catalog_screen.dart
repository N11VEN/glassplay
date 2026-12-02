import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/stremio_service.dart';
import '../../core/theme/glass_theme.dart';
import '../widgets/liquid_glass.dart';
import 'media_detail_screen.dart';

enum _CatalogSort {
  popular('Популярные'),
  latest('Новинки'),
  trending('В тренде'),
  rating('По рейтингу');

  final String label;
  const _CatalogSort(this.label);
}

class CatalogScreen extends StatefulWidget {
  final SettingsController settings;
  final VoidCallback onOpenSettings;
  final bool isTv;

  const CatalogScreen({
    super.key,
    required this.settings,
    required this.onOpenSettings,
    this.isTv = false,
  });

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  String _typeFilter = 'all'; // all | movie | series | anime
  _CatalogSort _sort = _CatalogSort.popular;
  String? _selectedGenre;
  int? _selectedYear;
  double? _minRating;
  bool _russianOnly = false;

  bool _loadingHome = true;
  bool _loadingFiltered = false;
  String? _error;

  List<CatalogItem> _popularMovies = const [];
  List<CatalogItem> _popularSeries = const [];
  List<CatalogItem> _popularAnime = const [];
  List<CatalogItem> _newMovies = const [];
  List<CatalogItem> _gridItems = const [];
  CatalogItem? _focusedItem;

  static const _cacheKey = 'glassplay_catalog_cache_v1';

  @override
  void initState() {
    super.initState();
    _initCatalog();
  }

  Future<void> _initCatalog() async {
    final hasCache = await _loadCachedDiscover();
    await _loadDiscover(silent: hasCache);
  }

  Future<bool> _loadCachedDiscover() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return false;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      List<CatalogItem> decodeList(String key) {
        final arr = data[key] as List<dynamic>? ?? const [];
        return arr
            .whereType<Map<String, dynamic>>()
            .map(CatalogItem.fromJson)
            .toList();
      }

      final pm = decodeList('popularMovies');
      final ps = decodeList('popularSeries');
      final pa = decodeList('popularAnime');
      final nm = decodeList('newMovies');
      if (pm.isEmpty && ps.isEmpty && nm.isEmpty) return false;
      if (!mounted) return true;
      setState(() {
        _popularMovies = pm;
        _popularSeries = ps;
        _popularAnime = pa;
        _newMovies = nm;
        _loadingHome = false;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveCachedDiscover() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'popularMovies':
              _popularMovies.take(25).map((e) => e.toJson()).toList(),
          'popularSeries':
              _popularSeries.take(25).map((e) => e.toJson()).toList(),
          'popularAnime':
              _popularAnime.take(25).map((e) => e.toJson()).toList(),
          'newMovies': _newMovies.take(25).map((e) => e.toJson()).toList(),
        }),
      );
    } catch (_) {}
  }

  bool get _hasActiveFilters =>
      _selectedGenre != null ||
      _selectedYear != null ||
      _minRating != null ||
      _russianOnly ||
      _sort != _CatalogSort.popular ||
      _typeFilter != 'all';

  int get _activeFilterCount {
    var c = 0;
    if (_typeFilter != 'all') c++;
    if (_sort != _CatalogSort.popular) c++;
    if (_selectedGenre != null) c++;
    if (_selectedYear != null) c++;
    if (_minRating != null) c++;
    if (_russianOnly) c++;
    return c;
  }

  StremioAddon? _primaryCatalogAddon() {
    final enabled = widget.settings.settings.addons
        .where((a) => a.enabled && a.supportsResource('catalog'))
        .toList();
    if (enabled.isEmpty) return null;
    final tmdb = enabled.where(StremioService.instance.isTmdbAddon).toList();
    return tmdb.isNotEmpty ? tmdb.first : enabled.first;
  }

  Future<void> _loadDiscover({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loadingHome = true;
        _error = null;
      });
    }
    try {
      final primary = _primaryCatalogAddon();
      if (primary == null) {
        if (mounted) {
          setState(() {
            _loadingHome = false;
            _error = 'Нет активных каталогов. Включите аддон в Настройках.';
          });
        }
        return;
      }

      final isTmdb = StremioService.instance.isTmdbAddon(primary);
      final popCat = isTmdb ? 'tmdb.top' : 'top';
      final newCat = isTmdb ? 'tmdb.latest' : 'year';

      final res = await Future.wait([
        StremioService.instance
            .fetchCatalog(primary, 'movie', popCat)
            .catchError((_) => <CatalogItem>[]),
        StremioService.instance
            .fetchCatalog(primary, 'series', popCat)
            .catchError((_) => <CatalogItem>[]),
        StremioService.instance
            .fetchCatalog(primary, 'movie', newCat)
            .catchError((_) => <CatalogItem>[]),
        if (isTmdb)
          StremioService.instance
              .fetchCatalog(primary, 'series', 'tmdb.top', genre: 'мультфильм')
              .catchError((_) => <CatalogItem>[])
        else
          Future.value(<CatalogItem>[]),
      ]);
      if (!mounted) return;
      final fetchedEmpty =
          res[0].isEmpty && res[1].isEmpty && res[2].isEmpty;
      setState(() {
        if (res[0].isNotEmpty) _popularMovies = res[0];
        if (res[1].isNotEmpty) _popularSeries = res[1];
        if (res[2].isNotEmpty) _newMovies = res[2];
        if (res[3].isNotEmpty) _popularAnime = res[3];
        _loadingHome = false;
        if (fetchedEmpty &&
            _popularMovies.isEmpty &&
            _popularSeries.isEmpty &&
            _newMovies.isEmpty) {
          _error = 'Не удалось загрузить каталог. Проверьте интернет.';
        }
      });
      if (!fetchedEmpty) {
        _saveCachedDiscover();
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _loadingHome = false;
          _error = 'Ошибка каталога: $e';
        });
      }
    }
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty && !_hasActiveFilters) {
      setState(() {
        _loadingFiltered = false;
        _gridItems = const [];
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 420), () {
      _applyQueryOrFilters();
    });
  }

  Future<void> _applyQueryOrFilters() async {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty && !_hasActiveFilters) {
      setState(() {
        _loadingFiltered = false;
        _gridItems = const [];
      });
      return;
    }

    setState(() => _loadingFiltered = true);
    try {
      List<CatalogItem> items;
      if (query.isNotEmpty) {
        items = await StremioService.instance.searchCatalogs(
          widget.settings.settings.addons,
          query,
          typeFilter: (_typeFilter == 'all' || _typeFilter == 'anime')
              ? null
              : _typeFilter,
        );
      } else {
        final addon = _primaryCatalogAddon();
        if (addon == null) {
          items = const [];
        } else {
          final isTmdb = StremioService.instance.isTmdbAddon(addon);
          if (_typeFilter == 'anime' && isTmdb) {
            final animeLists = await Future.wait([
              StremioService.instance
                  .fetchCatalog(addon, 'series', 'tmdb.top', genre: 'мультфильм')
                  .catchError((_) => <CatalogItem>[]),
              StremioService.instance
                  .fetchCatalog(addon, 'movie', 'tmdb.top', genre: 'мультфильм')
                  .catchError((_) => <CatalogItem>[]),
              StremioService.instance
                  .fetchCatalog(addon, 'series', 'tmdb.language', genre: 'Japanese')
                  .catchError((_) => <CatalogItem>[]),
            ]);
            final seen = <String>{};
            items = <CatalogItem>[];
            for (final l in animeLists) {
              for (final it in l) {
                if (seen.add('${it.type}:${it.id}')) items.add(it);
              }
            }
          } else {
            final types = (_typeFilter == 'all' || _typeFilter == 'anime')
                ? const ['movie', 'series']
                : [_typeFilter];

            String catId;
            String? genreParam = _selectedGenre;
            if (isTmdb) {
              if (_russianOnly && genreParam == null) {
                catId = 'tmdb.language';
                genreParam = 'Russian';
              } else if (_selectedYear != null && genreParam == null) {
                catId = 'tmdb.year';
                genreParam = _selectedYear.toString();
              } else if (_sort == _CatalogSort.latest) {
                catId = 'tmdb.latest';
              } else if (_sort == _CatalogSort.trending && genreParam == null) {
                catId = 'tmdb.trending';
                genreParam = 'Week';
              } else {
                catId = 'tmdb.top';
              }
            } else {
              catId = _sort == _CatalogSort.latest ? 'year' : 'top';
            }

            final lists = await Future.wait(
              types.map(
                (t) => StremioService.instance
                    .fetchCatalog(addon, t, catId, genre: genreParam)
                    .catchError((_) => <CatalogItem>[]),
              ),
            );
            final seen = <String>{};
            items = <CatalogItem>[];
            for (final l in lists) {
              for (final it in l) {
                if (seen.add('${it.type}:${it.id}')) items.add(it);
              }
            }
          }
        }
      }

      // Client-side refinements for combined filters (year, rating, sort)
      items = items.where((it) {
        if (_typeFilter != 'all' && _typeFilter != 'anime' && it.type != _typeFilter) {
          return false;
        }
        if (_selectedYear != null && it.yearInt != _selectedYear) {
          return false;
        }
        if (_minRating != null) {
          final r = it.ratingDouble ?? 0.0;
          if (r < _minRating!) return false;
        }
        return true;
      }).toList();

      if (_sort == _CatalogSort.rating) {
        items.sort((a, b) =>
            (b.ratingDouble ?? 0.0).compareTo(a.ratingDouble ?? 0.0));
      } else if (_sort == _CatalogSort.latest) {
        items.sort((a, b) => (b.yearInt ?? 0).compareTo(a.yearInt ?? 0));
      }

      if (mounted) {
        setState(() {
          _gridItems = items;
          _loadingFiltered = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingFiltered = false);
    }
  }

  void _resetFilters() {
    setState(() {
      _typeFilter = 'all';
      _sort = _CatalogSort.popular;
      _selectedGenre = null;
      _selectedYear = null;
      _minRating = null;
      _russianOnly = false;
    });
    _applyQueryOrFilters();
  }

  Future<void> _openFilterSheet(GlassQualityMode mode) async {
    var tmpType = _typeFilter;
    var tmpSort = _sort;
    var tmpGenre = _selectedGenre;
    var tmpYear = _selectedYear;
    var tmpRating = _minRating;
    var tmpRussian = _russianOnly;

    await showLiquidGlassSheet(
      context: context,
      mode: mode,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final genres = tmpType == 'series'
              ? StremioService.seriesGenresRu
              : StremioService.movieGenresRu;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.72,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Фильтры каталога',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          setSheet(() {
                            tmpType = 'all';
                            tmpSort = _CatalogSort.popular;
                            tmpGenre = null;
                            tmpYear = null;
                            tmpRating = null;
                            tmpRussian = false;
                          });
                        },
                        child: const Text('Сбросить'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('Тип',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final t in const [
                        ('all', 'Все'),
                        ('movie', 'Фильмы'),
                        ('series', 'Сериалы'),
                      ])
                        ChoiceChip(
                          label: Text(t.$2),
                          selected: tmpType == t.$1,
                          onSelected: (_) {
                            setSheet(() {
                              tmpType = t.$1;
                              tmpGenre = null;
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Сортировка',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final s in _CatalogSort.values)
                        ChoiceChip(
                          label: Text(s.label),
                          selected: tmpSort == s,
                          onSelected: (_) => setSheet(() => tmpSort = s),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Жанр',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('Любой'),
                        selected: tmpGenre == null,
                        onSelected: (_) => setSheet(() => tmpGenre = null),
                      ),
                      for (final g in genres)
                        ChoiceChip(
                          label: Text(g.$2),
                          selected: tmpGenre == g.$1,
                          onSelected: (_) => setSheet(() => tmpGenre = g.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Год выхода',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('Любой'),
                        selected: tmpYear == null,
                        onSelected: (_) => setSheet(() => tmpYear = null),
                      ),
                      for (final y in StremioService.filterYears)
                        ChoiceChip(
                          label: Text('$y'),
                          selected: tmpYear == y,
                          onSelected: (_) => setSheet(() => tmpYear = y),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Рейтинг IMDb / TMDB',
                      style: TextStyle(
                          fontSize: 12.5, color: GlassColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final r in const [
                        (null, 'Любой'),
                        (6.0, '6.0+'),
                        (7.0, '7.0+'),
                        (8.0, '8.0+'),
                      ])
                        ChoiceChip(
                          label: Text(r.$2),
                          selected: tmpRating == r.$1,
                          onSelected: (_) => setSheet(() => tmpRating = r.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Только русские фильмы/сериалы'),
                    value: tmpRussian,
                    activeThumbColor: GlassColors.cyanAccent,
                    onChanged: (v) => setSheet(() => tmpRussian = v),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        setState(() {
                          _typeFilter = tmpType;
                          _sort = tmpSort;
                          _selectedGenre = tmpGenre;
                          _selectedYear = tmpYear;
                          _minRating = tmpRating;
                          _russianOnly = tmpRussian;
                        });
                        _applyQueryOrFilters();
                      },
                      child: const Text('Применить'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openItem(CatalogItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaDetailScreen(
          item: item,
          settings: widget.settings,
          onOpenAddonsSettings: widget.onOpenSettings,
          isTv: widget.isTv,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.settings.settings.glassMode;
    final hasQuery = _searchCtrl.text.trim().isNotEmpty;
    final showGrid = hasQuery || _hasActiveFilters;
    final hasStreamAddon = widget.settings.settings.addons
        .any((a) => a.enabled && a.supportsResource('stream'));

    return RefreshIndicator(
      color: GlassColors.cyanAccent,
      onRefresh: showGrid ? _applyQueryOrFilters : _loadDiscover,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
            children: [
              const Text(
                'Каталог',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                ),
              ),
              const Spacer(),
              LiquidGlassPill(
                mode: mode,
                tintColor: hasStreamAddon
                    ? GlassColors.emerald.withValues(alpha: 0.18)
                    : GlassColors.amber.withValues(alpha: 0.18),
                onTap: widget.onOpenSettings,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hasStreamAddon
                          ? Icons.extension_rounded
                          : Icons.extension_off_rounded,
                      size: 14,
                      color: hasStreamAddon
                          ? GlassColors.emerald
                          : GlassColors.amber,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      hasStreamAddon ? 'Источники активны' : 'Нужен аддон',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: hasStreamAddon
                            ? GlassColors.emerald
                            : GlassColors.amber,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Search bar + Filter button
          Row(
            children: [
              Expanded(
                child: LiquidGlassContainer(
                  mode: mode,
                  borderRadius: 18,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.search_rounded,
                          color: GlassColors.textSecondary, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: _onSearchChanged,
                          onSubmitted: (_) => _applyQueryOrFilters(),
                          decoration: const InputDecoration(
                            hintText: 'Поиск фильмов и сериалов...',
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        ),
                      ),
                      if (hasQuery)
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _onSearchChanged('');
                          },
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              LiquidGlassPill(
                mode: mode,
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
                tintColor: _activeFilterCount > 0
                    ? GlassColors.cyanAccent.withValues(alpha: 0.24)
                    : null,
                onTap: () => _openFilterSheet(mode),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.tune_rounded,
                      size: 18,
                      color: _activeFilterCount > 0
                          ? GlassColors.cyanAccent
                          : Colors.white,
                    ),
                    if (_activeFilterCount > 0) ...[
                      const SizedBox(width: 5),
                      Text(
                        '$_activeFilterCount',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: GlassColors.cyanAccent,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Quick filter strip
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in const [
                  ('all', 'Все'),
                  ('movie', 'Фильмы'),
                  ('series', 'Сериалы'),
                  ('anime', 'Аниме'),
                ]) ...[
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: _typeFilter == f.$1
                        ? GlassColors.cyanAccent.withValues(alpha: 0.22)
                        : null,
                    onTap: () {
                      setState(() {
                        _typeFilter = f.$1;
                        _selectedGenre = null;
                      });
                      _applyQueryOrFilters();
                    },
                    child: Text(
                      f.$2,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _typeFilter == f.$1
                            ? GlassColors.cyanAccent
                            : Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (_selectedGenre != null) ...[
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.violetAccent.withValues(alpha: 0.22),
                    onTap: () => _openFilterSheet(mode),
                    child: Text(_selectedGenre!,
                        style: const TextStyle(
                            fontSize: 12, color: GlassColors.violetAccent)),
                  ),
                  const SizedBox(width: 8),
                ],
                if (_selectedYear != null) ...[
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.cyanAccent.withValues(alpha: 0.22),
                    onTap: () => _openFilterSheet(mode),
                    child: Text('$_selectedYear',
                        style: const TextStyle(
                            fontSize: 12, color: GlassColors.cyanAccent)),
                  ),
                  const SizedBox(width: 8),
                ],
                if (_minRating != null) ...[
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.amber.withValues(alpha: 0.22),
                    onTap: () => _openFilterSheet(mode),
                    child: Text('★ ${_minRating!.toStringAsFixed(0)}+',
                        style: const TextStyle(
                            fontSize: 12, color: GlassColors.amber)),
                  ),
                  const SizedBox(width: 8),
                ],
                if (_hasActiveFilters)
                  LiquidGlassPill(
                    mode: mode,
                    tintColor: GlassColors.coral.withValues(alpha: 0.20),
                    onTap: _resetFilters,
                    child: const Text('Сбросить',
                        style:
                            TextStyle(fontSize: 12, color: GlassColors.coral)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
                ],
              ),
            ),
          ),

          if (showGrid) ...[
            if (_loadingFiltered)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: CircularProgressIndicator(
                        color: GlassColors.cyanAccent),
                  ),
                ),
              )
            else if (_gridItems.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: LiquidGlassContainer(
                    mode: mode,
                    padding: const EdgeInsets.all(22),
                    child: const Text(
                      'Ничего не найдено по выбранным фильтрам.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: GlassColors.textSecondary),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: widget.isTv ? 5 : 3,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.56,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _PosterCard(
                      mode: mode,
                      item: _gridItems[i],
                      onTap: () => _openItem(_gridItems[i]),
                      onFocus: (f) {
                        if (f && mounted) {
                          setState(() => _focusedItem = _gridItems[i]);
                        }
                      },
                    ),
                    childCount: _gridItems.length,
                  ),
                ),
              ),
          ] else ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.isTv &&
                        (_focusedItem ?? _popularMovies.firstOrNull) != null) ...[
                      _TvHeroSpotlight(
                        mode: mode,
                        item: _focusedItem ?? _popularMovies.first,
                        onOpen: () =>
                            _openItem(_focusedItem ?? _popularMovies.first),
                      ),
                      const SizedBox(height: 22),
                    ],
                    if (_loadingHome)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 60),
                        child: Center(
                          child: CircularProgressIndicator(
                              color: GlassColors.cyanAccent),
                        ),
                      )
                    else if (_error != null)
                      LiquidGlassContainer(
                        mode: mode,
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Text(_error!,
                                textAlign: TextAlign.center,
                                style:
                                    const TextStyle(color: GlassColors.coral)),
                            const SizedBox(height: 12),
                            LiquidGlassPill(
                              mode: mode,
                              onTap: _loadDiscover,
                              child: const Text('Повторить'),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      if (_popularMovies.isNotEmpty) ...[
                        _CatalogRow(
                          title: 'Популярные фильмы',
                          items: _popularMovies,
                          mode: mode,
                          isTv: widget.isTv,
                          onTap: _openItem,
                          onFocusItem: (it) =>
                              setState(() => _focusedItem = it),
                        ),
                        const SizedBox(height: 20),
                      ],
                      if (_popularSeries.isNotEmpty) ...[
                        _CatalogRow(
                          title: 'Популярные сериалы',
                          items: _popularSeries,
                          mode: mode,
                          isTv: widget.isTv,
                          onTap: _openItem,
                          onFocusItem: (it) =>
                              setState(() => _focusedItem = it),
                        ),
                        const SizedBox(height: 20),
                      ],
                      if (_popularAnime.isNotEmpty) ...[
                        _CatalogRow(
                          title: 'Популярное аниме',
                          items: _popularAnime,
                          mode: mode,
                          isTv: widget.isTv,
                          onTap: _openItem,
                          onFocusItem: (it) =>
                              setState(() => _focusedItem = it),
                        ),
                        const SizedBox(height: 20),
                      ],
                      if (_newMovies.isNotEmpty) ...[
                        _CatalogRow(
                          title: 'Новинки кино',
                          items: _newMovies,
                          mode: mode,
                          isTv: widget.isTv,
                          onTap: _openItem,
                          onFocusItem: (it) =>
                              setState(() => _focusedItem = it),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TvHeroSpotlight extends StatelessWidget {
  final GlassQualityMode mode;
  final CatalogItem item;
  final VoidCallback onOpen;

  const _TvHeroSpotlight({
    required this.mode,
    required this.item,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final img = item.background ?? item.poster;
    return LiquidGlassContainer(
      mode: mode,
      borderRadius: 24,
      padding: EdgeInsets.zero,
      child: SizedBox(
        height: 230,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (img != null && img.isNotEmpty)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                child: Image.network(
                  img,
                  key: ValueKey(img),
                  fit: BoxFit.cover,
                  cacheWidth: 960,
                  width: double.infinity,
                  height: double.infinity,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    GlassColors.obsidian.withValues(alpha: 0.92),
                    GlassColors.obsidian.withValues(alpha: 0.55),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      child: Column(
                        key: ValueKey(item.id),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (item.releaseInfo != null)
                                Text(
                                  item.releaseInfo!,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      color: GlassColors.textSecondary),
                                ),
                              if (item.imdbRating != null &&
                                  item.imdbRating!.isNotEmpty) ...[
                                const SizedBox(width: 12),
                                Text(
                                  '★ ${item.imdbRating}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: GlassColors.amber,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (item.description != null &&
                              item.description!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              item.description!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: GlassColors.textSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          LiquidGlassPill(
                            mode: mode,
                            tintColor:
                                GlassColors.cyanAccent.withValues(alpha: 0.28),
                            onTap: onOpen,
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.play_arrow_rounded,
                                    size: 18, color: GlassColors.cyanAccent),
                                SizedBox(width: 6),
                                Text(
                                  'Смотреть',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: GlassColors.cyanAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(flex: 4),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogRow extends StatelessWidget {
  final String title;
  final List<CatalogItem> items;
  final GlassQualityMode mode;
  final bool isTv;
  final ValueChanged<CatalogItem> onTap;
  final ValueChanged<CatalogItem>? onFocusItem;

  const _CatalogRow({
    required this.title,
    required this.items,
    required this.mode,
    required this.isTv,
    required this.onTap,
    this.onFocusItem,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: isTv ? 18.5 : 16.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: isTv ? 250 : 222,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.take(25).length,
            separatorBuilder: (_, _) => SizedBox(width: isTv ? 14 : 10),
            itemBuilder: (_, i) => SizedBox(
              width: isTv ? 136 : 118,
              child: _PosterCard(
                mode: mode,
                item: items[i],
                onTap: () => onTap(items[i]),
                onFocus: (f) {
                  if (f) onFocusItem?.call(items[i]);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PosterCard extends StatelessWidget {
  final GlassQualityMode mode;
  final CatalogItem item;
  final VoidCallback onTap;
  final ValueChanged<bool>? onFocus;

  const _PosterCard({
    required this.mode,
    required this.item,
    required this.onTap,
    this.onFocus,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: TvFocusableGlass(
        borderRadius: 16,
        focusScale: 1.06,
        onFocusChange: onFocus,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Hero(
                tag: 'poster_${item.type}_${item.id}',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: const Color(0xFF121824)),
                      if (item.poster != null && item.poster!.isNotEmpty)
                        Image.network(
                          item.poster!,
                          fit: BoxFit.cover,
                          cacheWidth: 260,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, _, _) => const Center(
                            child: Icon(Icons.movie_outlined,
                                color: GlassColors.textMuted),
                          ),
                        )
                    else
                      const Center(
                        child: Icon(Icons.movie_outlined,
                            color: GlassColors.textMuted),
                      ),
                    if (item.imdbRating != null && item.imdbRating!.isNotEmpty)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: GlassColors.amber.withValues(alpha: 0.55),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            '★ ${item.imdbRating}',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: GlassColors.amber,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
            if (item.releaseInfo != null && item.releaseInfo!.isNotEmpty)
              Text(
                item.releaseInfo!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11, color: GlassColors.textSecondary),
              ),
          ],
        ),
      ),
    );
  }
}
