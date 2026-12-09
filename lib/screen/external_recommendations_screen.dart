import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ticket_app/data/ai_place_recommendations.dart';
import 'package:ticket_app/data/japan_external_places.dart';
import 'package:ticket_app/data/travel_catalog.dart';
import 'package:ticket_app/functions/recommend_places.dart';
import 'package:ticket_app/l10n/app_localizations.dart';
import 'package:ticket_app/model/travel_place.dart';
import 'package:ticket_app/screen/travel_place_sheet.dart';
import 'package:ticket_app/state/saved_places_controller.dart';

class ExternalRecommendationsScreen extends ConsumerStatefulWidget {
  const ExternalRecommendationsScreen({
    super.key,
    required this.center,
    required this.bounds,
  });

  final LatLng center;
  final LatLngBounds bounds;

  @override
  ConsumerState<ExternalRecommendationsScreen> createState() =>
      _ExternalRecommendationsScreenState();
}

class _Loaded {
  const _Loaded(this.external, this.ai, this.aiError);
  final ExternalPlacesResult external;
  final List<AiPlaceRecommendation>? ai;
  final Object? aiError;
}

class _ExternalRecommendationsScreenState
    extends ConsumerState<ExternalRecommendationsScreen> {
  late Future<_Loaded> _future;
  bool _showAi = false;
  bool _aiLoading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _showAi = false;
    _aiLoading = false;
    _future = _fetch();
    // FutureBuilder が次のフレームで購読する前に失敗する場合がある。
    // 元の Future のエラーは FutureBuilder で画面に表示する。
    _future.ignore();
  }

  Future<_Loaded> _fetch() async {
    final catalog = ref.read(travelCatalogProvider).places;
    final result = await const JapanExternalPlacesRepository().fetch(
      center: widget.center,
      bounds: widget.bounds,
      excludedNames: catalog.map((place) => place.nameJa).toSet(),
    );
    return _Loaded(result, null, null);
  }

  Future<void> _selectAi() async {
    if (_aiLoading) return;
    setState(() => _showAi = true);
    if (aiRecommendationUrl.isEmpty) return;
    final loaded = await _future;
    if (!mounted || loaded.ai != null) return;
    final catalog = ref.read(travelCatalogProvider).places;
    final saved = ref.read(savedPlacesProvider);
    final candidates = loaded.external.places
        .where((place) => !saved.containsKey(place.id))
        .toList();
    if (candidates.isEmpty) return;
    setState(() => _aiLoading = true);
    try {
      final ai = await const AiPlaceRecommendationsRepository().recommend(
        candidates: candidates,
        catalog: catalog,
        savedPlaces: saved,
      );
      if (mounted) {
        setState(
            () => _future = Future.value(_Loaded(loaded.external, ai, null)));
      }
    } catch (error) {
      if (mounted) {
        setState(() =>
            _future = Future.value(_Loaded(loaded.external, null, error)));
      }
    } finally {
      if (mounted) setState(() => _aiLoading = false);
    }
  }

  String _reason(AppLocalizations l10n, RecommendationReason reason) =>
      switch (reason) {
        RecommendationReason.nearSaved => l10n.recommendation_near_saved,
        RecommendationReason.favoriteTheme =>
          l10n.recommendation_favorite_theme,
        RecommendationReason.wantToGoTheme => l10n.recommendation_want_theme,
        RecommendationReason.sharedTheme => l10n.recommendation_shared_theme,
        RecommendationReason.surprise => l10n.recommendation_surprise,
        RecommendationReason.featured => l10n.recommendation_featured,
      };

  Future<void> _open(TravelPlace place) async {
    await showTravelPlaceSheet(context, curated: place);
    if (mounted) setState(_load);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final catalog = ref.watch(travelCatalogProvider);
    final saved = ref.watch(savedPlacesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.external_pilot_title)),
      body: FutureBuilder<_Loaded>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(l10n.external_pilot_loading),
              ]),
            );
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            final mustChangeMap =
                error is MapTooWideException || error is OutsideJapanException;
            final message = switch (error) {
              OutsideJapanException() => l10n.external_outside_japan,
              MapTooWideException() => l10n.external_zoom_in,
              _ => l10n.external_pilot_error,
            };
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(message, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: mustChangeMap
                        ? () => Navigator.of(context).pop()
                        : () => setState(_load),
                    child: Text(
                        mustChangeMap ? l10n.close : l10n.external_pilot_retry),
                  ),
                ]),
              ),
            );
          }
          final loaded = snapshot.data!;
          final candidates = loaded.external.places
              .where((place) => !saved.containsKey(place.id))
              .toList();
          final baseline = recommendPlaces(
            catalog: candidates,
            preferenceCatalog: [...catalog.places, ...candidates],
            savedPlaces: saved,
            limit: 5,
            rotation: 0,
          );
          final ai = loaded.ai;
          final shown = _showAi
              ? (ai?.map((item) => item.place).toList() ?? <TravelPlace>[])
              : baseline.map((item) => item.place).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            children: [
              Text(l10n.external_pilot_intro,
                  style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 12),
              Text(l10n.external_pilot_counts(
                  loaded.external.rawCount, candidates.length)),
              if (loaded.external.successfulSearches <
                  loaded.external.totalSearches)
                Text(l10n.external_pilot_partial(
                    loaded.external.successfulSearches,
                    loaded.external.totalSearches)),
              const SizedBox(height: 12),
              Wrap(spacing: 8, children: [
                ChoiceChip(
                  label: Text(l10n.external_rules_tab),
                  selected: !_showAi,
                  onSelected: (_) => setState(() => _showAi = false),
                ),
                ChoiceChip(
                  label: Text(l10n.external_ai_tab),
                  selected: _showAi,
                  onSelected: (_) => _selectAi(),
                ),
              ]),
              if (_showAi && _aiLoading) const LinearProgressIndicator(),
              if (_showAi && aiRecommendationUrl.isEmpty)
                Text(l10n.external_ai_unconfigured),
              if (_showAi && !_aiLoading && loaded.aiError != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.external_ai_error),
                    TextButton(
                      onPressed: _selectAi,
                      child: Text(l10n.external_pilot_retry),
                    ),
                  ],
                ),
              if (_showAi && ai != null)
                Text(l10n.external_ai_note,
                    style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              if (shown.isNotEmpty)
                SizedBox(
                  height: 210,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: GoogleMap(
                      initialCameraPosition:
                          CameraPosition(target: widget.center, zoom: 11),
                      myLocationButtonEnabled: false,
                      zoomControlsEnabled: false,
                      mapToolbarEnabled: false,
                      markers: {
                        for (final place in shown)
                          Marker(
                            markerId: MarkerId(place.id),
                            position: place.position,
                            onTap: () => _open(place),
                          ),
                      },
                    ),
                  ),
                ),
              if (shown.isEmpty && (!_showAi || ai != null))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 30),
                  child: Text(l10n.external_pilot_empty),
                ),
              for (var index = 0; index < shown.length; index++) ...[
                const SizedBox(height: 10),
                Card(
                  child: ListTile(
                    leading: CircleAvatar(child: Text('${index + 1}')),
                    title: Text(shown[index].name(context)),
                    subtitle: Text(
                      '${_showAi && ai != null ? ai[index].reason : _reason(l10n, baseline[index].reason)}\n${shown[index].teaser(context)}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(shown[index]),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(l10n.external_pilot_source_note,
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          );
        },
      ),
    );
  }
}
