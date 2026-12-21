import 'dart:async';

import 'package:flutter/services.dart';

/// One file shared into the app (Android ACTION_SEND). The native side
/// already copied it into cache, so [path] is a plain readable file.
class SharedFile {
  final String path;
  final String name;
  final String mime;
  const SharedFile(
      {required this.path, required this.name, required this.mime});
}

/// A share payload: text, files, or both.
class SharedPayload {
  final String? text;
  final List<SharedFile> files;
  const SharedPayload({this.text, this.files = const []});

  bool get isEmpty => (text == null || text!.trim().isEmpty) && files.isEmpty;

  static SharedPayload? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final files = <SharedFile>[];
    final rawFiles = raw['files'];
    if (rawFiles is List) {
      for (final f in rawFiles) {
        if (f is Map && f['path'] is String) {
          files.add(SharedFile(
            path: f['path'] as String,
            name: f['name']?.toString() ?? 'shared-file',
            mime: f['mime']?.toString() ?? 'application/octet-stream',
          ));
        }
      }
    }
    final payload = SharedPayload(text: raw['text']?.toString(), files: files);
    return payload.isEmpty ? null : payload;
  }
}

/// Bridge to the native channel (`dev.pantheon/native`) implemented in
/// MainActivity.kt / AppDelegate.swift: share-target receiving,
/// share-out sheet, alternate app icons. Every call degrades to a
/// plain false/null on platforms without the channel (tests, desktop).
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const _channel = MethodChannel('dev.pantheon/native');

  final _shares = StreamController<SharedPayload>.broadcast();
  bool _listening = false;

  /// Warm shares (app already running when the user shares into it).
  Stream<SharedPayload> get shares {
    _ensureListening();
    return _shares.stream;
  }

  void _ensureListening() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShare') {
        final payload = SharedPayload.fromMap(call.arguments);
        if (payload != null) _shares.add(payload);
      }
      return null;
    });
  }

  /// The share that cold-started the app, if any. Consumed once.
  Future<SharedPayload?> initialShare() async {
    _ensureListening();
    try {
      return SharedPayload.fromMap(
          await _channel.invokeMethod<dynamic>('getInitialShare'));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> shareText(String text, {String? subject}) async {
    try {
      return await _channel.invokeMethod<bool>(
              'shareText', {'text': text, 'subject': subject}) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> shareFile(String path, {String? mime, String? subject}) async {
    try {
      return await _channel.invokeMethod<bool>(
              'shareFile', {'path': path, 'mime': mime, 'subject': subject}) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Read one device-data category (calendar / contacts / location)
  /// through the native channel. Returns the payload map, a map with
  /// an `error` key (`no_fix`, `permission_denied`, ...), or null
  /// when this platform has no reader for the category. Callers gate
  /// on server consent and the OS permission first.
  Future<Map<String, dynamic>?> readDeviceData(String category) async {
    try {
      final raw = await _channel
          .invokeMethod<dynamic>('readDeviceData', {'category': category});
      if (raw is Map) return raw.cast<String, dynamic>();
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      return {'error': e.code};
    }
  }

  /// Write one device-data action (calendar `add_event`) through the
  /// native channel. Returns `{"ok": true}` on success, or
  /// `{"ok": false, "error": ...}` with a short reason
  /// (`permission_denied`, `unsupported`, ...). Never throws for a
  /// normal failure: the caller acks the server from this map only.
  Future<Map<String, dynamic>> writeDeviceData(
      String category, String action, Map<String, dynamic> params) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
          'writeDeviceData',
          {'category': category, 'action': action, 'params': params});
      if (raw is Map) return raw.cast<String, dynamic>();
      return {'ok': false, 'error': 'no reply from native'};
    } on MissingPluginException {
      return {'ok': false, 'error': 'unsupported'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.code};
    }
  }

  /// Alternate icon names: default (purple), black, white.
  static const iconNames = ['default', 'black', 'white'];

  Future<String> appIcon() async {
    try {
      return await _channel.invokeMethod<String>('getAppIcon') ?? 'default';
    } on MissingPluginException {
      return 'default';
    } on PlatformException {
      return 'default';
    }
  }

  Future<bool> setAppIcon(String name) async {
    try {
      return await _channel.invokeMethod<bool>('setAppIcon', {'name': name}) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
