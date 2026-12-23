import 'package:stride/api.dart';
import 'package:stride/context.dart';
import 'package:stride/setting.dart';

const taskContextPrefix = 'context.';
const activeTaskContextKey = 'core.current-context';

const _reservedTaskContextNames = {'define', 'list', 'show', 'none', 'delete'};

typedef TaskContextDefinition = ({String name, String query});

String? taskContextNameError(String name) {
  if (name.isEmpty) return 'Context name is required';
  if (_reservedTaskContextNames.contains(name)) {
    return "Context name '$name' is reserved";
  }
  final valid = name
      .split('.')
      .every(
        (part) => part.isNotEmpty && RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(part),
      );
  return valid ? null : 'Use letters, numbers, hyphens, underscores, and dots';
}

class TaskContextStorage {
  static final _settings = SettingRegistry();
  static final _contexts = _settings.map<String>('context');
  static final _active = _settings.value<String>(activeTaskContextKey);

  static Future<({List<TaskContextDefinition> contexts, String? activeName})>
  load() async {
    final values = await _contexts.list();
    final activeName = await _active.get();

    final contexts = [
      for (final entry in values.entries) (name: entry.key, query: entry.value),
    ]..sort((left, right) => left.name.compareTo(right.name));

    return (contexts: contexts, activeName: activeName);
  }

  static Future<TaskQuery?> loadActiveQuery() async {
    final snapshot = await load();
    if (snapshot.activeName == null) return null;
    final context = snapshot.contexts
        .where((context) => context.name == snapshot.activeName)
        .firstOrNull;
    if (context == null) {
      throw FormatException(
        "Active context '${snapshot.activeName}' is not defined",
      );
    }
    return _parse(context.query);
  }

  static Future<void> set(TaskContextDefinition context) =>
      _contexts.set(context.name, context.query);

  static Future<void> remove({required String name}) =>
      _contexts.set(name, null);

  static Future<void> setActive(TaskContextDefinition? context) async {
    // Never persist a selection that cannot be applied.
    if (context != null) await _parse(context.query);
    await _active.set(context?.name);
  }

  static Future<TaskQuery> _parse(String query) async =>
      (await TaskQueryParseMethod(query: query).execute()).query;
}
