import 'package:flutter/services.dart';

import 'models.dart';

/// Talks to the Kotlin core. All state lives there, because downloads started from the
/// share menu run without this UI.
abstract final class Bridge {
  static const _state = EventChannel('pulldown/state');
  static const _actions = MethodChannel('pulldown/actions');

  static Stream<Snapshot> snapshots() =>
      _state.receiveBroadcastStream().map((e) => Snapshot.parse(e as String));

  /// Returns false when this link is already downloading in the same format.
  static Future<bool> add(String text, Spec spec) async =>
      await _actions.invokeMethod<bool>('add', {'text': text, ...spec.toMap()}) ?? false;

  static Future<void> cancel(String id) => _call('cancel', {'id': id});
  static Future<void> retry(String id) => _call('retry', {'id': id});
  static Future<void> remove(String id, {required bool deleteFiles}) =>
      _call('remove', {'id': id, 'deleteFiles': deleteFiles});
  static Future<void> open(String id, [int index = 0]) =>
      _call('open', {'id': id, 'index': index});
  static Future<void> share(String id) => _call('share', {'id': id});

  static Future<void> setDefault(Spec spec) => _call('setDefault', spec.toMap());
  static Future<void> setMaxItems(int value) => _call('setMaxItems', {'value': value});

  /// videoFormat, audioFormat or audioLanguage.
  static Future<void> setOption(String key, String value) =>
      _call('setOption', {'key': key, 'value': value});

  /// iPhone: hands a ready-made "Download with Pulldown" shortcut to the Shortcuts app.
  static Future<void> installShortcut() => _call('installShortcut', {});

  static Future<void> saveShortcut(String? id, String name, Spec spec) =>
      _call('saveShortcut', {'id': id, 'name': name, ...spec.toMap()});
  static Future<void> deleteShortcut(String id) => _call('deleteShortcut', {'id': id});
  static Future<bool> pinShortcut(String id) async =>
      await _actions.invokeMethod<bool>('pinShortcut', {'id': id}) ?? false;

  static Future<void> login(String domain) => _call('login', {'domain': domain});
  static Future<void> logout(String domain) => _call('logout', {'domain': domain});

  /// Returns true when a newer version was installed.
  static Future<bool> updateEngine() async =>
      await _actions.invokeMethod<bool>('updateEngine') ?? false;

  static Future<void> _call(String method, Map<String, Object?> args) =>
      _actions.invokeMethod<void>(method, args);
}
