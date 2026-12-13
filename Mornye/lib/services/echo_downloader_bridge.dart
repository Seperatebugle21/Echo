import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mornye/controllers/extension_auth_launcher.dart';
import 'package:mornye/models/download_item.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/download_queue_provider.dart';
import 'package:mornye/providers/explore_provider.dart';
import 'package:mornye/providers/player_motion_artwork_provider.dart';
import 'package:mornye/providers/preview_player_provider.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/providers/repo_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/services/collection_suggestions.dart';
import 'package:mornye/services/echo_host.dart';
import 'package:mornye/services/extension_link_resolver.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/utils/album_track_metadata.dart';
import 'package:mornye/utils/extension_session_callback.dart';
import 'package:mornye/utils/logger.dart';
import 'package:mornye/utils/lyrics_metadata_helper.dart';

final _log = AppLogger('EchoDownloader');

/// Echo's own downloader for Mornye (Fetch → Mornye). Echo shows its own
/// screens for Mornye's sources and search; this bridge answers them from
/// the same providers Mornye's screens use, so a source added or a setting
/// changed on either side is the same one.
///
/// A song Echo downloads goes through Mornye's download queue (its sources,
/// decryption and tags). When it is done the file moves into the folder
/// Echo asked for, and Echo adds it to its own library: Mornye keeps no
/// copy and no history entry of it.
///
/// Swift calls the methods of [_channel]; this side sends `event` calls
/// back: `ready`, and the progress of each download.
class EchoDownloaderBridge {
  EchoDownloaderBridge._(this._container);

  static const _channel = MethodChannel('mornye/echo_downloader');
  static EchoDownloaderBridge? _instance;

  /// Starts answering Echo. Call once, before `runApp`.
  static void attach(ProviderContainer container) {
    if (!EchoHost.isHosted || _instance != null) return;
    final bridge = EchoDownloaderBridge._(container);
    _instance = bridge;
    _channel.setMethodCallHandler(bridge._handle);
    EchoHost.verificationGate = bridge._askVerification;
    EchoHost.verificationEnded = (extensionId, verified) => unawaited(
      bridge
          ._event({
            'type': 'verificationEnded',
            'extensionId': extensionId,
            'success': verified,
          })
          .catchError((Object _) {}),
    );
    unawaited(bridge._announceReady());
  }

  final ProviderContainer _container;
  Future<void>? _prepared;

  /// Downloads Echo started, by queue item id.
  final _downloads = <String, _EchoDownload>{};
  ProviderSubscription<DownloadQueueState>? _queueSubscription;

  // ---------------------------------------------------------------------
  // Start
  // ---------------------------------------------------------------------

  /// Asks Echo to show that [extensionId] needs a verification, on the
  /// screen it shows now; true once the user chose to verify.
  Future<bool> _askVerification(String extensionId) async {
    String name = extensionId;
    try {
      for (final ext in _container.read(extensionProvider).extensions) {
        if (ext.id == extensionId) {
          name = ext.displayName;
          break;
        }
      }
    } catch (_) {}
    final allowed = await _channel.invokeMethod<bool>('verificationRequired', {
      'extensionId': extensionId,
      'name': name,
    });
    return allowed ?? false;
  }

  /// The verification page a source is waiting on, if any.
  Future<Uri?> _pendingVerificationUri(String extensionId) async {
    final pending = await PlatformBridge.getExtensionPendingAuth(extensionId);
    final url = pending?['auth_url']?.toString().trim() ?? '';
    return url.isEmpty ? null : Uri.tryParse(url);
  }

  /// Completes a verification from the link the page showed at its end
  /// (pasted in Echo). Returns `ok`, `noCallback`, `mismatch` or `failed`.
  Future<String> _pasteVerification(String extensionId, String text) async {
    final id = extensionId.trim();
    final parsed = parseExtensionSessionGrantCallback(text);
    if (id.isEmpty || parsed == null) return 'noCallback';
    final page = await _pendingVerificationUri(id);
    final expected = page == null
        ? null
        : extensionCallbackStateFromVerificationUri(page);
    if (expected != null && parsed.state != expected) return 'mismatch';
    final success = await PlatformBridge.completeExtensionSessionGrant(
      id,
      parsed.grant,
    );
    return success ? 'ok' : 'failed';
  }

  /// Opens the source's verification page again.
  Future<bool> _openVerification(String extensionId) async {
    final page = await _pendingVerificationUri(extensionId.trim());
    if (page == null) return false;
    return launchExtensionAuthUrl(
      page,
      browserMode: _container
          .read(settingsProvider)
          .extensionVerificationBrowserMode,
    );
  }

  Future<void> _announceReady() async {
    try {
      await _event({'type': 'ready'});
    } catch (_) {
      // Echo asks with `ping` when it missed this.
    }
  }

  /// Extensions and repositories load when Mornye's screen first shows.
  /// Echo's downloader may come first, so it loads them itself.
  Future<void> _prepare() => _prepared ??= () async {
    try {
      await _container.read(extensionProvider.notifier).ensureInitialized();
    } catch (error) {
      _log.w('Extensions did not load: $error');
    }
    try {
      await _container.read(repoProvider.notifier).initializeToDefaultPaths();
    } catch (error) {
      _log.w('Repositories did not load: $error');
    }
  }();

  Future<Object?> _handle(MethodCall call) async {
    final args = call.arguments is Map
        ? Map<String, dynamic>.from(call.arguments as Map)
        : const <String, dynamic>{};
    if (call.method == 'ping') return true;
    await _prepare();
    try {
      switch (call.method) {
        case 'overview':
          return _overview();
        case 'refresh':
          await _container.read(extensionProvider.notifier).refreshExtensions();
          await _container
              .read(repoProvider.notifier)
              .refresh(forceRefresh: true);
          return _overview();
        case 'addRepository':
          final result = await _container
              .read(repoProvider.notifier)
              .addRegistryUrl(_string(args, 'url'));
          return {
            'status': result.status.name,
            if (result.error != null) 'error': result.error,
          };
        case 'removeRepository':
          await _container
              .read(repoProvider.notifier)
              .removeRegistryUrl(_string(args, 'url'));
          return true;
        case 'install':
          return await _container
              .read(repoProvider.notifier)
              .installExtensionToDefaultPaths(
                _string(args, 'id'),
                registryUrl: args['registryUrl'] as String?,
              );
        case 'update':
          return await _container
              .read(repoProvider.notifier)
              .updateExtensionToDefaultPaths(_string(args, 'id'));
        case 'remove':
          return await _container
              .read(extensionProvider.notifier)
              .removeExtension(_string(args, 'id'));
        case 'setEnabled':
          await _container
              .read(extensionProvider.notifier)
              .setExtensionEnabled(
                _string(args, 'id'),
                args['enabled'] == true,
              );
          return true;
        case 'setSearchProvider':
          _container
              .read(settingsProvider.notifier)
              .setSearchProvider(args['id'] as String?);
          return true;
        case 'setAskQuality':
          _container
              .read(settingsProvider.notifier)
              .setAskQualityBeforeDownload(args['enabled'] == true);
          return true;
        case 'setDownloadService':
          _container
              .read(settingsProvider.notifier)
              .setDefaultService(_string(args, 'id'));
          return true;
        case 'extensionSettings':
          return await _extensionSettings(_string(args, 'id'));
        case 'saveExtensionSettings':
          return await _container
              .read(extensionProvider.notifier)
              .setExtensionSettings(
                _string(args, 'id'),
                Map<String, dynamic>.from(args['values'] as Map? ?? const {}),
              );
        case 'runExtensionAction':
          final result = await PlatformBridge.invokeExtensionAction(
            _string(args, 'id'),
            _string(args, 'action'),
          );
          return {
            'success': result['success'] != false,
            if (result['message'] != null) 'message': '${result['message']}',
            if (result['error'] != null) 'error': '${result['error']}',
          };
        case 'search':
          return await _search(
            _string(args, 'query'),
            provider: args['provider'] as String?,
            filter: args['filter'] as String?,
          );
        case 'pasteVerification':
          return await _pasteVerification(
            _string(args, 'extensionId'),
            _string(args, 'text'),
          );
        case 'openVerification':
          return await _openVerification(_string(args, 'extensionId'));
        case 'homeFeed':
          return await _homeFeed(args['provider'] as String?);
        case 'suggest':
          return await _suggest(
            args['seeds'],
            round: (args['round'] as num?)?.toInt() ?? 0,
            limit: (args['limit'] as num?)?.toInt() ?? 20,
          );
        case 'preview':
          return await _preview(_string(args, 'track'));
        case 'collection':
          return await _collection(
            kind: _string(args, 'kind'),
            id: _string(args, 'id'),
            provider: _string(args, 'provider'),
            name: args['name'] as String?,
            coverUrl: args['coverUrl'] as String?,
          );
        case 'link':
          return await _link(_string(args, 'url'));
        case 'download':
          return _download(
            trackJson: _string(args, 'track'),
            destination: _string(args, 'destination'),
            service: args['service'] as String?,
            quality: args['quality'] as String?,
          );
        case 'cancel':
          _cancel(_string(args, 'id'));
          return true;
      }
    } on PlatformException {
      rethrow;
    } catch (error, stack) {
      _log.w('${call.method} failed: $error\n$stack');
      throw PlatformException(code: 'failed', message: _message(error));
    }
    throw MissingPluginException(call.method);
  }

  // ---------------------------------------------------------------------
  // Sources
  // ---------------------------------------------------------------------

  Map<String, dynamic> _overview() {
    final extensions = _container.read(extensionProvider);
    final repo = _container.read(repoProvider);
    final settings = _container.read(settingsProvider);
    final installed = extensions.extensions;
    final updates = {
      for (final entry in repo.extensions)
        if (entry.hasUpdate) entry.id.toLowerCase(),
    };
    final searchable = installed
        .where((ext) => ext.enabled && ext.hasCustomSearch)
        .toList();
    final explicitSearch = settings.searchProvider?.trim() ?? '';
    final searchProvider = searchable.any((ext) => ext.id == explicitSearch)
        ? explicitSearch
        : defaultSearchExtension(installed)?.id;
    return {
      'ready': extensions.isInitialized,
      if (extensions.error != null) 'error': extensions.error,
      if (repo.error != null) 'repositoryError': repo.error,
      'searchProvider': searchProvider,
      'searchProviders': [
        for (final ext in searchable)
          {
            'id': ext.id,
            'name': ext.displayName,
            'iconPath': ext.iconPath,
            'placeholder': ext.searchBehavior?.placeholder,
            'filters': [
              for (final filter
                  in ext.searchBehavior?.filters ?? const <SearchFilter>[])
                {'id': filter.id, 'label': filter.label ?? filter.id},
            ],
          },
      ],
      'downloadService': resolveEffectiveDownloadService(
        settings.defaultService,
        extensions,
      ),
      'downloadServices': [
        for (final ext in installed)
          if (ext.enabled && ext.hasDownloadProvider)
            {
              'id': ext.id,
              'name': ext.displayName,
              'iconPath': ext.iconPath,
              'qualities': [
                for (final quality in ext.qualityOptions)
                  {
                    'id': quality.id,
                    'label': quality.label,
                    'description': ?quality.description,
                  },
              ],
            },
      ],
      'askQuality': settings.askQualityBeforeDownload,
      'defaultQuality': settings.audioQuality,
      'repositories': [
        for (final source in repo.sources)
          {
            'url': source.registryUrl,
            'name': source.name,
            'count': source.extensionCount,
            if (source.hasError) 'error': source.error,
          },
        // A repository whose catalog did not load yet still shows.
        for (final url in repo.registryUrls)
          if (!repo.sources.any((source) => source.registryUrl == url))
            {'url': url, 'name': '', 'count': 0},
      ],
      'extensions': [
        for (final ext in installed)
          {
            'id': ext.id,
            'name': ext.displayName,
            'version': ext.version,
            'description': ext.description,
            'enabled': ext.enabled,
            'iconPath': ext.iconPath,
            'status': ext.status,
            if (ext.errorMessage != null) 'error': ext.errorMessage,
            'search': ext.hasCustomSearch,
            'download': ext.hasDownloadProvider,
            'metadata': ext.hasMetadataProvider,
            'lyrics': ext.hasLyricsProvider,
            'links': ext.hasURLHandler,
            'settingsCount': ext.settings.length,
            'hasUpdate': updates.contains(ext.id.toLowerCase()),
          },
      ],
      'catalog': [
        for (final entry in repo.extensions)
          if (!entry.isInstalled)
            {
              'id': entry.id,
              'name': entry.displayName,
              'version': entry.version,
              'description': entry.description,
              'iconUrl': entry.iconUrl,
              'category': entry.category,
              'tags': entry.tags,
              'registryUrl': entry.registryUrl,
              'registryName': entry.registryName,
              'requiresNewerApp': entry.requiresNewerApp,
            },
      ],
    };
  }

  Future<Map<String, dynamic>> _extensionSettings(String id) async {
    final ext = _container
        .read(extensionProvider)
        .extensions
        .where((ext) => ext.id == id)
        .firstOrNull;
    if (ext == null) throw StateError('Unknown source $id');
    final values = await PlatformBridge.getExtensionSettings(id);
    return {
      'fields': [
        for (final setting in ext.settings)
          {
            'key': setting.key,
            'label': setting.label.isEmpty ? setting.key : setting.label,
            'type': setting.type,
            if (setting.description != null) 'description': setting.description,
            if (setting.options != null) 'options': setting.options,
            if (setting.action != null) 'action': setting.action,
            if ((values[setting.key] ?? setting.defaultValue) case final value?)
              'value': _plain(value),
          },
      ],
    };
  }

  // ---------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> _search(
    String query, {
    String? provider,
    String? filter,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final extensions = _container.read(extensionProvider);
    final settings = _container.read(settingsProvider);
    final requested = provider?.trim() ?? '';
    final searchProvider = requested.isNotEmpty
        ? requested
        : (settings.searchProvider?.trim().isNotEmpty == true
              ? settings.searchProvider!.trim()
              : defaultSearchExtension(extensions.extensions)?.id);
    final ext = extensions.extensions
        .where((ext) => ext.enabled && ext.id == searchProvider)
        .firstOrNull;

    final List<Map<String, dynamic>> raw;
    if (ext != null && ext.hasCustomSearch) {
      raw = await PlatformBridge.customSearchWithExtension(
        ext.id,
        trimmed,
        // No filter is "all", as Mornye's own search does it: an extension
        // need not know a "track" filter.
        options: filter == null ? null : {'filter': filter},
        cancelPrevious: true,
      );
    } else {
      raw = await PlatformBridge.searchTracksWithMetadataProviders(
        trimmed,
        limit: 30,
        includeExtensions: settings.useExtensionProviders,
      );
    }
    final source = ext?.id;
    return [
      for (final entry in raw)
        if (_parse(() => Track.fromBackendMap(entry, source: source))
            case final track?)
          _item(track, provider: source ?? track.source ?? ''),
    ];
  }

  /// Songs like Echo's own [seeds] (title, artist, album, duration in
  /// seconds; most important first), from the source Mornye asks for its
  /// Home recommendations: related songs where it has them, else songs
  /// searched by the seeds' artists. Echo's library lives in Echo, so Echo
  /// sends the songs to start from.
  Future<List<Map<String, dynamic>>> _suggest(
    Object? seeds, {
    required int round,
    required int limit,
  }) async {
    final pool = <Track>[
      for (final (index, seed) in (seeds is List ? seeds : const []).indexed)
        if (seed is Map && (seed['title']?.toString().trim() ?? '').isNotEmpty)
          Track(
            id: 'echo-seed-$index',
            name: seed['title'].toString().trim(),
            artistName: seed['artist']?.toString().trim() ?? '',
            albumName: seed['album']?.toString().trim() ?? '',
            duration: (seed['duration'] as num?)?.toInt() ?? 0,
          ),
    ];
    if (pool.isEmpty) return const [];
    final source = collectionSuggestionSource(
      _container.read(extensionProvider),
      collectionSuggestionSeeds(pool, round: round),
    );
    if (source == null) return const [];
    final suggestions = await loadCollectionSuggestions(
      tracks: pool,
      source: source,
      round: round,
      limit: limit,
      related: (extensionId, seeds, limit) =>
          PlatformBridge.getExtensionRelatedTracks(
            extensionId,
            seeds,
            limit: limit,
          ),
      search: (extensionId, query) =>
          PlatformBridge.searchTracksWithMetadataProvider(
            extensionId,
            query,
            limit: 15,
          ),
    );
    return [
      for (final track in suggestions.tracks)
        _item(track, provider: track.source ?? source.extensionId),
    ];
  }

  Future<Map<String, dynamic>> _collection({
    required String kind,
    required String id,
    required String provider,
    String? name,
    String? coverUrl,
  }) async {
    final result = await PlatformBridge.getProviderMetadata(provider, kind, id);
    final tracks = <Map<String, dynamic>>[];
    final albums = <Map<String, dynamic>>[];
    String? title = name;
    String? subtitle;
    String? cover = coverUrl;

    if (kind == 'album') {
      final info = result['album_info'] as Map<String, dynamic>? ?? result;
      title = info['name']?.toString() ?? title;
      subtitle = (info['artists'] ?? info['artist'])?.toString();
      cover = info['cover_url']?.toString() ?? cover;
      final total = info['total_tracks'] as int?;
      for (final entry in _list(result['track_list'] ?? result['tracks'])) {
        final data = albumTrackMetadata(
          entry,
          albumName: title ?? '',
          albumId: id,
          coverUrl: cover,
          totalTracks: total,
        );
        final track = _parse(
          () => Track.fromBackendMap(
            data,
            source: provider,
          ).copyWith(id: (data['id'] ?? '').toString(), albumId: id),
        );
        if (track != null) tracks.add(_item(track, provider: provider));
      }
    } else if (kind == 'playlist') {
      final info = result['playlist_info'] as Map<String, dynamic>?;
      title = info?['name']?.toString() ?? title;
      subtitle = info?['owner']?.toString();
      cover = info?['cover_url']?.toString() ?? cover;
      for (final entry in _list(result['track_list'] ?? result['tracks'])) {
        final track = _parse(
          () => Track.fromBackendMap(
            entry,
            source: provider,
            playlistName: title,
          ).copyWith(id: (entry['id'] ?? '').toString()),
        );
        if (track != null) tracks.add(_item(track, provider: provider));
      }
    } else if (kind == 'artist') {
      final info = result['artist_info'] as Map<String, dynamic>? ?? result;
      title = info['name']?.toString() ?? title;
      cover =
          (info['images'] ?? info['header_image'] ?? info['cover_url'])
              ?.toString() ??
          cover;
      for (final entry in _list(result['top_tracks'])) {
        final track = _parse(
          () => Track.fromBackendMap(entry, source: provider),
        );
        if (track != null) tracks.add(_item(track, provider: provider));
      }
      for (final entry in _list(result['albums'])) {
        albums.add({
          'kind': (entry['album_type']?.toString() ?? '') == 'playlist'
              ? 'playlist'
              : 'album',
          'id': (entry['id'] ?? '').toString(),
          'title': (entry['name'] ?? '').toString(),
          'subtitle': (entry['release_date'] ?? entry['artists'] ?? '')
              .toString(),
          'coverUrl': entry['cover_url']?.toString(),
          'provider': provider,
        });
      }
    }
    return {
      'title': title ?? '',
      'subtitle': ?subtitle,
      'coverUrl': ?cover,
      'tracks': tracks,
      'albums': albums,
    };
  }

  // ---------------------------------------------------------------------
  // Home feed and previews
  // ---------------------------------------------------------------------

  /// The home feed Mornye shows (spotlight, top albums, playlists,
  /// artists): from `provider` when it has one, else Mornye's own choice.
  Future<Map<String, dynamic>> _homeFeed(String? provider) async {
    final extensions = _container.read(extensionProvider).extensions;
    final requested = provider?.trim() ?? '';
    final ext =
        extensions
            .where(
              (ext) => ext.enabled && ext.hasHomeFeed && ext.id == requested,
            )
            .firstOrNull ??
        _container.read(homeFeedExtensionProvider);
    if (ext == null) return {'sections': const <Object>[]};
    final sections = await readExtensionHomeFeed(ext.id);
    if (sections == null) {
      throw PlatformException(
        code: 'failed',
        message: 'The home feed could not be loaded.',
      );
    }
    return {
      'provider': ext.id,
      'providerName': ext.displayName,
      'sections': [
        for (final section in sections)
          if (section.items.isNotEmpty)
            {
              'title': section.title,
              'layout': section.isFeatured
                  ? 'featured'
                  : section.isQuickPicks
                  ? 'quick-picks'
                  : 'shelf',
              'items': [
                for (final item in section.items)
                  if (_exploreItem(item, fallbackProvider: ext.id)
                      case final mapped?)
                    mapped,
              ],
            },
      ],
    };
  }

  Map<String, dynamic>? _exploreItem(
    ExploreItem item, {
    required String fallbackProvider,
  }) {
    final provider = (item.providerId?.trim().isNotEmpty ?? false)
        ? item.providerId!.trim()
        : fallbackProvider;
    final track = _parse(
      () => Track.fromBackendMap({
        'id': item.id,
        'name': item.name,
        'artists': item.artists,
        'album_name': item.albumName ?? '',
        'album_id': ?item.albumId,
        'cover_url': ?item.coverUrl,
        'duration_ms': item.durationMs,
        'release_date': ?item.releaseDate,
        'explicit': ?item.explicit,
        'item_type': item.type,
      }, source: provider),
    );
    if (track == null || track.id.isEmpty) return null;
    return {
      ..._item(track, provider: provider),
      if (item.description case final text? when text.isNotEmpty)
        'description': text,
      if (item.heading case final text? when text.isNotEmpty) 'heading': text,
      if (item.featuredCoverUrl case final cover? when cover.isNotEmpty)
        'featuredCoverUrl': cover,
    };
  }

  /// A link that plays the song's preview, or null when it has none.
  Future<String?> _preview(String trackJson) async {
    final track = Track.fromJson(
      Map<String, dynamic>.from(jsonDecode(trackJson) as Map),
    );
    var link = track.previewUrl?.trim() ?? '';
    if (link.isEmpty) {
      link = await _container.read(previewLinkRefreshProvider)(track) ?? '';
    }
    if (link.isEmpty) return null;
    final uri = Uri.tryParse(link);
    if (uri != null && uri.scheme == deferredPreviewScheme) {
      final segments = uri.pathSegments;
      if (segments.length != 2) return null;
      final result = await PlatformBridge.invokeExtensionAction(
        segments[0],
        'resolvePreview',
        input: {'id': segments[1]},
      );
      link = result['preview_url']?.toString().trim() ?? '';
    }
    final scheme = Uri.tryParse(link)?.scheme;
    return scheme == 'https' || scheme == 'http' ? link : null;
  }

  /// A pasted link that one of the sources recognizes.
  Future<Map<String, dynamic>> _link(String url) async {
    final result = await ExtensionLinkResolver.handle(url);
    if (result == null) return {'kind': 'none'};
    final type = result['type'] as String?;
    final provider = result['extension_id'] as String? ?? '';
    if (type == 'track' && result['track'] is Map) {
      final track = _parse(
        () => Track.fromBackendMap(
          Map<String, dynamic>.from(result['track'] as Map),
          source: provider,
        ),
      );
      return {
        'kind': 'tracks',
        'tracks': [if (track != null) _item(track, provider: provider)],
      };
    }
    if ((type == 'album' || type == 'playlist') && result['tracks'] is List) {
      final name = result['name']?.toString();
      return {
        'kind': type,
        'title': name ?? '',
        if (result['cover_url'] != null)
          'coverUrl': result['cover_url'].toString(),
        'tracks': [
          for (final entry in _list(result['tracks']))
            if (_parse(
                  () => Track.fromBackendMap(
                    entry,
                    source: provider,
                    playlistName: type == 'playlist' ? name : null,
                  ),
                )
                case final track?)
              _item(track, provider: provider),
        ],
      };
    }
    if (type == 'artist' && result['artist'] is Map) {
      final artist = Map<String, dynamic>.from(result['artist'] as Map);
      return {
        'kind': 'artist',
        'id': (artist['id'] ?? '').toString(),
        'title': (artist['name'] ?? '').toString(),
        'provider': provider,
      };
    }
    return {'kind': 'none'};
  }

  /// One result as Echo shows it. `track` is the whole track, which Echo
  /// hands back to download it.
  Map<String, dynamic> _item(Track track, {required String provider}) {
    final type = track.itemType?.toLowerCase();
    final kind = switch (type) {
      'album' || 'single' || 'ep' || 'compilation' => 'album',
      'playlist' => 'playlist',
      'artist' => 'artist',
      _ => 'track',
    };
    return {
      'kind': kind,
      'id': track.id,
      'title': track.name,
      'artist': track.artistName,
      'album': track.albumName,
      if (track.coverUrl case final cover? when cover.isNotEmpty)
        'coverUrl': cover,
      'durationMs': track.duration * 1000,
      if (track.explicit == true) 'explicit': true,
      if (track.audioQuality case final quality? when quality.isNotEmpty)
        'quality': quality,
      if (track.releaseDate case final date? when date.isNotEmpty)
        'releaseDate': date,
      'totalTracks': ?track.totalTracks,
      if (track.previewUrl case final preview? when preview.isNotEmpty)
        'previewUrl': preview,
      'provider': provider,
      if (kind == 'track') 'track': jsonEncode(track.toJson()),
    };
  }

  // ---------------------------------------------------------------------
  // Downloads
  // ---------------------------------------------------------------------

  Map<String, dynamic> _download({
    required String trackJson,
    required String destination,
    String? service,
    String? quality,
  }) {
    final track = Track.fromJson(
      Map<String, dynamic>.from(jsonDecode(trackJson) as Map),
    );
    final extensions = _container.read(extensionProvider);
    final settings = _container.read(settingsProvider);
    // The source the song was found in downloads it when it can.
    final own = extensions.extensions
        .where(
          (ext) =>
              ext.enabled && ext.hasDownloadProvider && ext.id == track.source,
        )
        .firstOrNull;
    // The source picked in Echo, else the song's own, else the default.
    final picked = service?.trim() ?? '';
    final chosen =
        extensions.extensions.any(
          (ext) => ext.enabled && ext.hasDownloadProvider && ext.id == picked,
        )
        ? picked
        : own?.id ??
              resolveEffectiveDownloadService(
                settings.defaultService,
                extensions,
              );
    if (chosen.isEmpty) {
      throw PlatformException(
        code: 'noDownloadSource',
        message: 'No source can download songs yet.',
      );
    }
    _listen();
    final id = _container
        .read(downloadQueueProvider.notifier)
        .addToQueue(
          track,
          chosen,
          qualityOverride: (quality?.isNotEmpty ?? false) ? quality : null,
        );
    _downloads[id] = _EchoDownload(destination, DateTime.now());
    // Echo only asks for a song while it runs (also in the background, with
    // its own continued-processing task). A queue that iOS paused when an
    // earlier grace period ended would otherwise leave this song queued
    // until Echo returns to the foreground. A pause the user chose stays.
    _container
        .read(downloadQueueProvider.notifier)
        .resumeAfterIosBackgroundExpiration();
    return {'id': id, 'service': chosen};
  }

  void _cancel(String id) {
    final download = _downloads.remove(id);
    if (download == null) return;
    final queue = _container.read(downloadQueueProvider.notifier);
    queue.cancelItem(id);
    queue.dismissItem(id);
  }

  void _listen() {
    _queueSubscription ??= _container.listen<DownloadQueueState>(
      downloadQueueProvider,
      (_, next) => _queueChanged(next),
    );
  }

  void _queueChanged(DownloadQueueState state) {
    if (_downloads.isEmpty) return;
    for (final entry in _downloads.entries.toList()) {
      final download = entry.value;
      // Being handed to Echo: moving the file makes Mornye drop the song
      // from its queue, which is not a failure.
      if (download.finishing) continue;
      final item = state.lookup.byItemId[entry.key];
      if (item == null) {
        // Dismissed in Mornye's own queue.
        _downloads.remove(entry.key);
        unawaited(_event({'type': 'failed', 'id': entry.key, 'error': ''}));
        continue;
      }
      switch (item.status) {
        case DownloadStatus.queued:
        case DownloadStatus.downloading:
        case DownloadStatus.finalizing:
          // Waiting for a source's verification shows as its own stage,
          // so Echo can say so instead of standing still.
          final stage =
              item.status == DownloadStatus.downloading &&
                  item.errorType == DownloadErrorType.verificationRequired
              ? 'verifying'
              : item.status.name;
          final progress = item.status == DownloadStatus.finalizing
              ? 1.0
              : item.progress.clamp(0.0, 1.0);
          // Sends a change of at least a percent, so Echo's rows do not
          // redraw for every received block.
          if (stage == download.stage &&
              (progress - download.progress).abs() < 0.01) {
            continue;
          }
          download.stage = stage;
          download.progress = progress;
          unawaited(
            _event({
              'type': 'progress',
              'id': entry.key,
              'stage': stage,
              'progress': progress,
              'speed': item.speedMBps,
              'bytes': item.bytesReceived,
              'total': item.bytesTotal,
            }),
          );
        // Skipped with a file: Mornye already had the song, so Echo gets
        // a copy of it.
        case DownloadStatus.completed:
        case DownloadStatus.skipped when (item.filePath ?? '').isNotEmpty:
          download.finishing = true;
          unawaited(_finish(entry.key, item, download));
        case DownloadStatus.failed:
        case DownloadStatus.skipped:
          _downloads.remove(entry.key);
          _container.read(downloadQueueProvider.notifier).dismissItem(item.id);
          unawaited(
            _event({
              'type': 'failed',
              'id': entry.key,
              'error': item.error ?? '',
            }),
          );
      }
    }
  }

  /// Hands the finished file to Echo: moved when this download wrote it,
  /// copied when it was a song Mornye already had.
  Future<void> _finish(
    String id,
    DownloadItem item,
    _EchoDownload download,
  ) async {
    try {
      final path = item.filePath;
      if (path == null || path.isEmpty || path.contains('://')) {
        throw StateError('Mornye did not report where the file is');
      }
      final source = File(path);
      if (!await source.exists()) throw StateError('The file is missing');
      // Read before the file moves: its sidecar stays behind.
      final lyrics = await _lyricsOf(path, item.track);
      final folder = Directory(download.destination);
      await folder.create(recursive: true);
      final name = path.split(Platform.pathSeparator).last;
      final target = File(
        '${folder.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}-$name',
      );
      final written = await source.lastModified();
      final isNew = !written.isBefore(
        download.started.subtract(const Duration(seconds: 5)),
      );
      if (isNew) {
        try {
          await source.rename(target.path);
        } on FileSystemException {
          await source.copy(target.path);
          await source.delete();
        }
      } else {
        await source.copy(target.path);
      }
      final motion = await _motionArtworkOf(item.track, target.path);
      _downloads.remove(id);
      await _event({
        'type': 'done',
        'id': id,
        'path': target.path,
        'lyrics': ?lyrics,
        'motionArtwork': ?motion?.path,
        'motionRatio': ?motion?.ratio,
      });
      _container.read(downloadQueueProvider.notifier).dismissItem(id);
      // Tidying Mornye's records afterwards: Echo has the file already.
      if (isNew) {
        try {
          await _forget(path);
        } catch (error) {
          _log.w('Could not tidy Mornye after a download: $error');
        }
      }
    } catch (error) {
      _downloads.remove(id);
      _container.read(downloadQueueProvider.notifier).dismissItem(id);
      await _event({'type': 'failed', 'id': id, 'error': _message(error)});
    }
  }

  /// The album's animated cover, when Mornye saved one with the download:
  /// copied beside [songPath] for Echo, which keeps its own copy.
  Future<({String path, double? ratio})?> _motionArtworkOf(
    Track track,
    String songPath,
  ) async {
    try {
      final store = _container.read(motionArtworkStoreProvider);
      final artists = <String>{
        track.artistName,
        if ((track.albumArtist ?? '').trim().isNotEmpty) track.albumArtist!,
      };
      for (final artist in artists) {
        final artwork = await store.find((
          album: track.albumName,
          artist: artist,
        ));
        if (artwork == null) continue;
        final source = File.fromUri(Uri.parse(artwork.source));
        if (!await source.exists()) continue;
        final copy = await source.copy('$songPath.motion.mp4');
        return (path: copy.path, ratio: artwork.aspectRatio);
      }
    } catch (error) {
      _log.w('No animated cover for Echo: ${error.runtimeType}');
    }
    return null;
  }

  /// The song's lyrics for Echo: Mornye's `.lrc` beside the file, else the
  /// lyrics Mornye embedded, else Mornye's own lyrics search. Synced lyrics
  /// keep Apple Music's word timing (enhanced LRC) when Mornye has it.
  Future<String?> _lyricsOf(String path, Track track) async {
    String? usable(String? text) {
      if (text == null || !hasUsableLyricsContent(text)) return null;
      if (isInstrumentalLyricsMarker(text)) return null;
      return text;
    }

    try {
      final dot = path.lastIndexOf('.');
      if (dot > 0) {
        final sidecar = File('${path.substring(0, dot)}.lrc');
        if (await sidecar.exists()) {
          final text = usable(await sidecar.readAsString());
          if (text != null) return text;
        }
      }
    } catch (error) {
      _log.d('No lyrics file beside $path: $error');
    }
    try {
      final metadata = await PlatformBridge.readFileMetadata(path);
      final text = usable(metadata['lyrics']?.toString());
      if (text != null) return text;
    } catch (error) {
      _log.d('Could not read lyrics in $path: $error');
    }
    try {
      final found = await PlatformBridge.getLyricsLRC(
        track.id,
        track.name,
        track.artistName,
        filePath: path,
        durationMs: track.duration * 1000,
      ).timeout(const Duration(seconds: 20));
      return usable(found);
    } catch (error) {
      _log.d('No lyrics found for ${track.name}: $error');
      return null;
    }
  }

  /// Removes Mornye's record of a file Echo took, and the lyrics and the
  /// folder Mornye left with it when they are all that remain.
  Future<void> _forget(String path) async {
    final history = _container.read(downloadHistoryProvider.notifier);
    // The history entry may be written just after the queue reports done.
    for (var attempt = 0; attempt < 4; attempt++) {
      final entry = await history.getByFilePathAsync(path);
      if (entry != null) {
        await history.removeFromHistory(entry.id);
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 750));
    }
    final dot = path.lastIndexOf('.');
    if (dot > 0) {
      final lyrics = File('${path.substring(0, dot)}.lrc');
      if (await lyrics.exists()) await lyrics.delete();
    }
    final parent = File(path).parent;
    try {
      final remaining = await parent.list().toList();
      final onlyCovers = remaining.every(
        (entry) =>
            entry is File &&
            RegExp(
              r'(cover|folder)\.(jpe?g|png|webp)$',
              caseSensitive: false,
            ).hasMatch(entry.path),
      );
      if (onlyCovers) await parent.delete(recursive: true);
    } catch (_) {
      // The folder stays.
    }
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  Future<void> _event(Map<String, dynamic> event) =>
      _channel.invokeMethod<void>('event', event);

  static String _string(Map<String, dynamic> args, String key) {
    final value = args[key];
    if (value is String && value.isNotEmpty) return value;
    throw PlatformException(code: 'badArguments', message: 'Missing $key');
  }

  static List<Map<String, dynamic>> _list(Object? value) => [
    if (value is List)
      for (final entry in value)
        if (entry is Map) Map<String, dynamic>.from(entry),
  ];

  static T? _parse<T>(T Function() parse) {
    try {
      return parse();
    } catch (error) {
      _log.w('Skipped a result: $error');
      return null;
    }
  }

  /// A value the platform channel can carry.
  static Object? _plain(Object? value) => switch (value) {
    null || bool() || num() || String() => value,
    List() => [for (final entry in value) _plain(entry)],
    Map() => {
      for (final entry in value.entries) '${entry.key}': _plain(entry.value),
    },
    _ => value.toString(),
  };

  static String _message(Object error) {
    if (error is PlatformException) return error.message ?? error.code;
    final text = error.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }
}

class _EchoDownload {
  _EchoDownload(this.destination, this.started);

  final String destination;
  final DateTime started;
  String stage = '';
  double progress = -1;
  bool finishing = false;
}
