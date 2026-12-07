import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Mornye runs inside Echo on iOS (as an embedded Flutter module), so it
/// shares Echo's app container. Echo keeps its own library, database and
/// imports in the Documents and Application Support folders; Mornye's files
/// live in a `Mornye` folder inside each of them so neither app reads or
/// overwrites the other's files.
abstract final class EchoHost {
  /// Whether this build of Mornye is hosted by Echo.
  static bool get isHosted => Platform.isIOS;

  /// Set by Echo's downloader bridge: asks Echo, on whatever screen it
  /// shows, to let a source's verification open now. Completes with
  /// whether it may. Mornye's own screen is often never shown in Echo, so
  /// waiting for it to come to the foreground would wait forever.
  static Future<bool> Function(String extensionId)? verificationGate;

  /// Told when a verification Echo allowed has ended, and whether the
  /// source was verified, so Echo can close its own verification panel.
  static void Function(String extensionId, bool verified)? verificationEnded;

  /// Call before anything asks for a directory.
  static void install() {
    if (!isHosted) return;
    final base = PathProviderPlatform.instance;
    if (base is _EchoScopedPathProvider) return;
    PathProviderPlatform.instance = _EchoScopedPathProvider(base);
  }
}

class _EchoScopedPathProvider extends PathProviderPlatform {
  _EchoScopedPathProvider(this._base);

  static const _folder = 'Mornye';

  final PathProviderPlatform _base;
  final _created = <String, Future<String?>>{};

  Future<String?> _scoped(String key, Future<String?> Function() path) =>
      _created[key] ??= () async {
        final root = await path();
        if (root == null) return null;
        final directory = Directory('$root${Platform.pathSeparator}$_folder');
        await directory.create(recursive: true);
        return directory.path;
      }();

  @override
  Future<String?> getApplicationDocumentsPath() =>
      _scoped('documents', _base.getApplicationDocumentsPath);

  @override
  Future<String?> getApplicationSupportPath() =>
      _scoped('support', _base.getApplicationSupportPath);

  @override
  Future<String?> getLibraryPath() =>
      _scoped('library', _base.getLibraryPath);

  @override
  Future<String?> getApplicationCachePath() =>
      _scoped('cache', _base.getApplicationCachePath);

  @override
  Future<String?> getTemporaryPath() => _base.getTemporaryPath();

  @override
  Future<String?> getExternalStoragePath() => _base.getExternalStoragePath();

  @override
  Future<List<String>?> getExternalCachePaths() =>
      _base.getExternalCachePaths();

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) =>
      _base.getExternalStoragePaths(type: type);

  @override
  Future<String?> getDownloadsPath() => _base.getDownloadsPath();
}
