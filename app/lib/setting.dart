import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Notification;
import 'package:stride/api/generated.dart';
import 'package:stride/context.dart';
import 'package:uuid/uuid.dart';
import 'package:uuid/uuid_value.dart';

/// The application settings, stored in the global storage.
@immutable
class Setting {
  static const currentRepositoryKey = 'core.current-repository';
  static const periodicSyncKey = 'app.periodic-sync';
  static const periodicSyncIntervalKey = 'app.periodic-sync-interval';
  static const darkModeKey = 'app.dark-mode';

  static const separateTasksByKey = 'app.separate-tasks-by';
  static const separateTasksByNone = 'none';
  static const separateTasksByProject = 'project';

  static const keys = [
    currentRepositoryKey,
    periodicSyncKey,
    periodicSyncIntervalKey,
    darkModeKey,
    separateTasksByKey,
  ];

  static const _unset = Object();

  final UuidValue? currentRepository;
  final bool periodicSync;
  final int periodicSyncInterval;
  final bool darkMode;
  final String separateTasksBy;

  const Setting({
    this.currentRepository,
    this.periodicSync = false,
    this.periodicSyncInterval = 300,
    this.darkMode = true,
    this.separateTasksBy = separateTasksByNone,
  });

  /// Passing `null` as [currentRepository] clears it.
  Setting copyWith({
    Object? currentRepository = _unset,
    bool? periodicSync,
    int? periodicSyncInterval,
    bool? darkMode,
    String? separateTasksBy,
  }) {
    return Setting(
      currentRepository: identical(currentRepository, _unset)
          ? this.currentRepository
          : currentRepository as UuidValue?,
      periodicSync: periodicSync ?? this.periodicSync,
      periodicSyncInterval: periodicSyncInterval ?? this.periodicSyncInterval,
      darkMode: darkMode ?? this.darkMode,
      separateTasksBy: separateTasksBy ?? this.separateTasksBy,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Setting &&
      other.currentRepository == currentRepository &&
      other.periodicSync == periodicSync &&
      other.periodicSyncInterval == periodicSyncInterval &&
      other.darkMode == darkMode &&
      other.separateTasksBy == separateTasksBy;

  @override
  int get hashCode => Object.hash(
    currentRepository,
    periodicSync,
    periodicSyncInterval,
    darkMode,
    separateTasksBy,
  );
}

/// Keeps a [ValueNotifier] of [Setting] in sync with the global storage.
class SettingStorage {
  SettingStorage._({
    required this.registry,
    required this.notifier,
    required this.currentRepository,
    required this.periodicSync,
    required this.periodicSyncInterval,
    required this.darkMode,
    required this.separateTasksBy,
  }) {
    currentRepository.addListener(_syncFromStorage);
    periodicSync.addListener(_syncFromStorage);
    periodicSyncInterval.addListener(_syncFromStorage);
    darkMode.addListener(_syncFromStorage);
    separateTasksBy.addListener(_syncFromStorage);
    notifier.addListener(_persist);
  }

  final SettingRegistry registry;
  final ValueNotifier<Setting> notifier;
  final SettingValue<UuidValue> currentRepository;
  final SettingValue<bool> periodicSync;
  final SettingValue<int> periodicSyncInterval;
  final SettingValue<bool> darkMode;
  final SettingValue<String> separateTasksBy;
  bool _syncingFromStorage = false;
  int _pendingWrites = 0;

  static Future<SettingStorage> load() async {
    final registry = SettingRegistry();
    final currentRepository = registry.value<UuidValue>(
      Setting.currentRepositoryKey,
    );
    final periodicSync = registry.value<bool>(Setting.periodicSyncKey);
    final periodicSyncInterval = registry.value<int>(
      Setting.periodicSyncIntervalKey,
    );
    final darkMode = registry.value<bool>(Setting.darkModeKey);
    final separateTasksBy = registry.value<String>(Setting.separateTasksByKey);

    await Future.wait([
      currentRepository.get(),
      periodicSync.get(),
      periodicSyncInterval.get(),
      darkMode.get(),
      separateTasksBy.get(),
    ]);

    const defaults = Setting();
    return SettingStorage._(
      registry: registry,
      notifier: ValueNotifier(
        Setting(
          currentRepository: currentRepository.value,
          periodicSync: periodicSync.value ?? defaults.periodicSync,
          periodicSyncInterval:
              periodicSyncInterval.value ?? defaults.periodicSyncInterval,
          darkMode: darkMode.value ?? defaults.darkMode,
          separateTasksBy: separateTasksBy.value ?? defaults.separateTasksBy,
        ),
      ),
      currentRepository: currentRepository,
      periodicSync: periodicSync,
      periodicSyncInterval: periodicSyncInterval,
      darkMode: darkMode,
      separateTasksBy: separateTasksBy,
    );
  }

  Setting get _stored => const Setting().copyWith(
    currentRepository: currentRepository.value,
    periodicSync: periodicSync.value,
    periodicSyncInterval: periodicSyncInterval.value,
    darkMode: darkMode.value,
    separateTasksBy: separateTasksBy.value,
  );

  void _syncFromStorage() {
    if (_pendingWrites > 0) return;

    final stored = _stored;
    if (stored == notifier.value) return;

    _syncingFromStorage = true;
    notifier.value = stored;
    _syncingFromStorage = false;
  }

  Future<void> _persist() async {
    if (_syncingFromStorage) return;

    final setting = notifier.value;
    _pendingWrites++;
    try {
      await Future.wait([
        currentRepository.set(setting.currentRepository),
        periodicSync.set(setting.periodicSync),
        periodicSyncInterval.set(setting.periodicSyncInterval),
        darkMode.set(setting.darkMode),
        separateTasksBy.set(setting.separateTasksBy),
      ]);
    } finally {
      _pendingWrites--;
      if (_pendingWrites == 0) _syncFromStorage();
    }
  }
}

final class SettingValueCodec<T extends Object> {
  const SettingValueCodec({required this.decode, required this.encode});

  final T Function(ConfigValue value) decode;
  final ConfigValue Function(T value) encode;
}

T _decode<T extends Object>(ConfigValue value) {
  final decoded = switch (value) {
    ConfigValue_String(:final value) => value,
    ConfigValue_Uuid(:final value) => value,
    ConfigValue_Bytes(:final value) => value,
    ConfigValue_Url(:final value) => value,
    ConfigValue_Boolean(:final value) => value,
    ConfigValue_Integer(:final value) => value,
  };

  if (decoded is T) return decoded;
  throw FormatException('Stored setting has an incompatible value type');
}

ConfigValue _encode(Object value) {
  return switch (value) {
    ConfigValue() => value,
    String() => ConfigValue.string(value: value),
    UuidValue() => ConfigValue.uuid(value: value),
    Uint8List() => ConfigValue.bytes(value: value),
    Uri() => ConfigValue.url(value: value),
    bool() => ConfigValue.boolean(value: value),
    int() => ConfigValue.integer(value: value),
    _ => throw ArgumentError.value(
      value,
      'value',
      'Unsupported setting type; provide a SettingValueCodec',
    ),
  };
}

abstract interface class _SettingValueEntry {
  void onChanged(ConfigValue? value);

  void dispose();
}

class SettingValue<T extends Object> extends ChangeNotifier
    implements _SettingValueEntry {
  SettingValue._(this.key, this._registry, {this.codec});

  final SettingRegistry _registry;
  final String key;
  final SettingValueCodec<T>? codec;

  UuidValue? get repositoryId => _registry.repositoryId;

  bool _loaded = false;
  bool _disposed = false;
  int _generation = 0;
  ConfigValue? _storedValue;
  T? _value;
  Future<T?>? _loadFuture;

  bool get loaded => _loaded;
  T? get value => _value;

  DefaultedSettingValue<T> defaulted(T defaultValue) =>
      DefaultedSettingValue<T>(this, defaultValue);

  Future<T?> get() {
    _registry._subscribe();
    if (_loaded) return Future.value(_value);
    return _loadFuture ??= _load();
  }

  Future<void> set(T? newValue) {
    _registry._subscribe();
    final storedValue = newValue == null
        ? null
        : codec?.encode(newValue) ?? _encode(newValue);
    return _store(storedValue);
  }

  Future<void> _store(ConfigValue? newValue) async {
    if (_loaded && _storedValue == newValue) return;

    final writeGeneration = ++_generation;
    await StorageSetMethod(
      repositoryId: repositoryId,
      key: key,
      value: newValue,
    ).execute();

    if (_generation == writeGeneration && _apply(newValue)) {
      _notifyListeners();
    }
  }

  Future<T?> _load() async {
    final loadGeneration = _generation;

    try {
      final response = await StorageGetMethod(
        repositoryId: repositoryId,
        items: [key],
      ).execute();

      if (_generation == loadGeneration) {
        final item = response.items
            .where((item) => item.key == key)
            .firstOrNull;
        if (_apply(item?.value)) _notifyListeners();
      }
      return _value;
    } finally {
      _loadFuture = null;
    }
  }

  @override
  void onChanged(ConfigValue? value) {
    _generation += 1;
    if (_apply(value)) _notifyListeners();
  }

  bool _apply(ConfigValue? newValue) {
    final changed = !_loaded || _storedValue != newValue;
    _storedValue = newValue;
    _value = newValue == null
        ? null
        : codec?.decode(newValue) ?? _decode<T>(newValue);
    _loaded = true;
    return changed;
  }

  void _notifyListeners() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class DefaultedSettingValue<T extends Object> extends ChangeNotifier {
  DefaultedSettingValue(this.setting, this.defaultValue) {
    setting.addListener(notifyListeners);
  }

  final SettingValue<T> setting;
  final T defaultValue;

  bool get loaded => setting.loaded;
  T get value => setting.value ?? defaultValue;

  Future<T> get() async => await setting.get() ?? defaultValue;

  Future<void> set(T? value) => setting.set(value);

  @override
  void dispose() {
    setting.removeListener(notifyListeners);
    super.dispose();
  }
}

class SettingRegistry extends ChangeNotifier {
  SettingRegistry({this.repositoryId});

  final UuidValue? repositoryId;
  final Map<String, _SettingValueEntry> _values = {};
  final Map<String, ChangeNotifier> _maps = {};
  StreamSubscription<Notification>? _subscription;

  SettingValue<T> value<T extends Object>(
    String key, {
    SettingValueCodec<T>? codec,
  }) {
    final existing = _values[key];
    if (existing != null) {
      if (existing is! SettingValue<T>) {
        throw StateError("Setting '$key' was registered with another type");
      }
      if (codec != null && existing.codec != codec) {
        throw StateError("Setting '$key' was registered with another codec");
      }
      return existing;
    }

    final setting = SettingValue<T>._(key, this, codec: codec)
      ..addListener(notifyListeners);
    _values[key] = setting;
    return setting;
  }

  SettingValueMap<T> map<T extends Object>(
    String namespace, {
    SettingValueCodec<T>? codec,
  }) {
    final existing = _maps[namespace];
    if (existing != null) {
      if (existing is! SettingValueMap<T>) {
        throw StateError(
          "Setting map '$namespace' was registered with another type",
        );
      }
      if (codec != null && existing.codec != codec) {
        throw StateError(
          "Setting map '$namespace' was registered with another codec",
        );
      }
      return existing;
    }

    final map = SettingValueMap<T>._(namespace, this, codec: codec);
    _maps[namespace] = map;
    return map;
  }

  Future<T?> get<T extends Object>(String key, {SettingValueCodec<T>? codec}) =>
      value<T>(key, codec: codec).get();

  Future<void> set<T extends Object>(
    String key,
    T? value, {
    SettingValueCodec<T>? codec,
  }) => this.value<T>(key, codec: codec).set(value);

  void _subscribe() {
    _subscription ??= RustContext.listenTo<StorageChangedNotification>(_listen);
  }

  void _listen(StorageChangedNotification notification) {
    if (notification.repositoryId != repositoryId) return;
    _values[notification.key]?.onChanged(notification.value);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    for (final map in _maps.values) {
      map.dispose();
    }
    for (final value in _values.values) {
      value.dispose();
    }
    _maps.clear();
    _values.clear();
    super.dispose();
  }
}

class SettingRegistryProvider extends StatefulWidget {
  const SettingRegistryProvider({
    super.key,
    this.repositoryId,
    required this.child,
  });

  final UuidValue? repositoryId;
  final Widget child;

  @override
  State<SettingRegistryProvider> createState() =>
      _SettingRegistryProviderState();
}

class _SettingRegistryProviderState extends State<SettingRegistryProvider> {
  late final SettingRegistry registry = SettingRegistry(
    repositoryId: widget.repositoryId,
  );

  @override
  void dispose() {
    registry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _SettingRegistryScope(registry: registry, child: widget.child);
}

class _SettingRegistryScope extends InheritedWidget {
  const _SettingRegistryScope({required this.registry, required super.child});

  final SettingRegistry registry;

  @override
  bool updateShouldNotify(_SettingRegistryScope oldWidget) =>
      registry != oldWidget.registry;

  static SettingRegistry of(BuildContext context) {
    final scope = context
        .getInheritedWidgetOfExactType<_SettingRegistryScope>();
    if (scope == null) {
      throw FlutterError(
        'SettingRegistryProvider is missing from the widget tree',
      );
    }
    return scope.registry;
  }
}

extension SettingRegistryContext on BuildContext {
  SettingRegistry get settingRegistry => _SettingRegistryScope.of(this);
}

class SettingValueMap<T extends Object> extends ChangeNotifier {
  SettingValueMap._(this.namespace, this._registry, {this.codec});

  final SettingRegistry _registry;
  final String namespace;
  final SettingValueCodec<T>? codec;
  final Map<String, SettingValue<T>> _values = {};
  final Map<String, SettingValueMap<T>> _maps = {};

  UuidValue? get repositoryId => _registry.repositoryId;

  SettingValue<T> operator [](String path) {
    return _values.putIfAbsent(
      path,
      () =>
          _registry.value<T>(_key(path), codec: codec)
            ..addListener(notifyListeners),
    );
  }

  Future<T?> get(String path) => this[path].get();

  Future<void> set(String path, T? value) => this[path].set(value);

  Future<Map<String, T>> list() async {
    _registry._subscribe();
    final response = await StorageListMethod(
      repositoryId: repositoryId,
      key: '$namespace.*',
    ).execute();
    final prefix = '$namespace.';
    final values = <String, T>{};

    for (final item in response.items) {
      if (!item.key.startsWith(prefix)) continue;
      final path = item.key.substring(prefix.length);
      final setting = this[path];
      if (setting._apply(item.value)) setting._notifyListeners();
      values[path] = setting.value!;
    }

    return values;
  }

  SettingValueMap<T> map(String path) {
    return _maps.putIfAbsent(
      path,
      () =>
          _registry.map<T>(_key(path), codec: codec)
            ..addListener(notifyListeners),
    );
  }

  String _key(String path) => '$namespace.$path';

  @override
  void dispose() {
    for (final value in _values.values) {
      value.removeListener(notifyListeners);
    }
    for (final map in _maps.values) {
      map.removeListener(notifyListeners);
    }
    _values.clear();
    _maps.clear();
    super.dispose();
  }
}
