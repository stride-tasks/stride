import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:stride/context.dart';
import 'package:stride/routes/task_query_visual_route.dart';
import 'package:stride/setting.dart';
import 'package:stride/task_context.dart';

class TaskFilterRoute extends StatefulWidget {
  const TaskFilterRoute({super.key});

  @override
  State<TaskFilterRoute> createState() => _TaskFilterRouteState();
}

class _TaskFilterRouteState extends State<TaskFilterRoute> {
  late Future<void> _loading;
  List<TaskContextDefinition> _drafts = [];
  String? _activeName;

  @override
  void initState() {
    super.initState();
    _loading = _load();
  }

  Future<void> _load() async {
    final snapshot = await TaskContextStorage.load();
    _drafts = List.of(snapshot.contexts);
    // A dangling stored name falls back to "Pending tasks".
    _activeName = _drafts.any((draft) => draft.name == snapshot.activeName)
        ? snapshot.activeName
        : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Task filters')),
      body: FutureBuilder(
        future: _loading,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 40),
                    const SizedBox(height: 12),
                    Text('${snapshot.error}', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => setState(() {
                        _loading = _load();
                      }),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          return _body();
        },
      ),
    );
  }

  Widget _body() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            Text('Task context', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            _contextRow(null),
            for (final draft in _drafts) ...[
              const SizedBox(height: 6),
              _contextRow(draft),
            ],
            _addContextRow(),
            const SizedBox(height: 18),
            Text('Display', style: Theme.of(context).textTheme.labelLarge),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              secondary: const Icon(Icons.folder_open, size: 20),
              title: const Text('Group by project'),
              subtitle: const Text('Organize tasks into project sections'),
              value:
                  RustContext.setting.value.separateTasksBy ==
                  Setting.separateTasksByProject,
              onChanged: (value) => setState(() {
                RustContext.setting.value = RustContext.setting.value.copyWith(
                  separateTasksBy: value
                      ? Setting.separateTasksByProject
                      : Setting.separateTasksByNone,
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _addContextRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _drafts.isEmpty ? 'No custom contexts' : '',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          OutlinedButton.icon(
            onPressed: _editContext,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add context'),
          ),
        ],
      ),
    );
  }

  // A null draft is the built-in "Pending tasks" row.
  Widget _contextRow(TaskContextDefinition? draft) {
    final active = draft?.name == _activeName;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(
          color: active ? colors.primary : colors.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () {
          setState(() => _activeName = draft?.name);
          unawaited(_write(() => TaskContextStorage.setActive(draft)));
        },
        child: Semantics(
          selected: draft == null ? null : active,
          button: draft == null ? null : true,
          child: ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.only(
              left: 8,
              right: draft == null ? 8 : 0,
            ),
            leading: Icon(
              active
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: active ? colors.primary : null,
              size: 20,
            ),
            title: Text(draft?.name ?? 'Pending tasks'),
            subtitle: Text(
              draft?.query ?? 'status:pending',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (active)
                  Text(
                    'Active',
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: colors.primary),
                  ),
                if (draft != null) ...[
                  IconButton(
                    tooltip: 'Edit context',
                    onPressed: () => unawaited(_editContext(draft)),
                    icon: const Icon(Icons.edit_outlined, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Delete context',
                    onPressed: () => unawaited(_deleteContext(draft)),
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editContext([TaskContextDefinition? draft]) async {
    final otherNames = _drafts
        .where((item) => item != draft)
        .map((item) => item.name)
        .toSet();
    final updated = await Navigator.of(context).push<TaskContextDefinition>(
      MaterialPageRoute(
        builder: (context) => TaskQueryVisualRoute(
          name: draft?.name ?? '',
          queryText: draft?.query ?? 'status:pending',
          otherNames: otherNames,
        ),
      ),
    );
    if (!mounted || updated == null) return;
    final activate = draft == null || _activeName == draft.name;
    setState(() {
      if (draft == null) {
        _drafts.add(updated);
      } else {
        _drafts[_drafts.indexOf(draft)] = updated;
      }
      if (activate) _activeName = updated.name;
    });
    await _write(() async {
      await TaskContextStorage.set(updated);
      if (activate) await TaskContextStorage.setActive(updated);
      // Removed last so the active name never dangles.
      if (draft != null && draft.name != updated.name) {
        await TaskContextStorage.remove(name: draft.name);
      }
    });
  }

  Future<void> _deleteContext(TaskContextDefinition draft) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete context?'),
        content: Text('Delete "${draft.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final wasActive = _activeName == draft.name;
    setState(() {
      _drafts.remove(draft);
      if (wasActive) _activeName = null;
    });
    await _write(() async {
      if (wasActive) await TaskContextStorage.setActive(null);
      await TaskContextStorage.remove(name: draft.name);
    });
  }

  // TaskController applies the filter when these storage keys change.
  Future<void> _write(Future<void> Function() write) async {
    try {
      await write();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error'), behavior: SnackBarBehavior.floating),
      );
      setState(() {
        _loading = _load();
      });
    }
  }
}
