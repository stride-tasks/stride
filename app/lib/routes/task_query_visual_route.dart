import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:stride/api.dart';
import 'package:stride/bridge.dart';
import 'package:stride/context.dart';
import 'package:stride/task_context.dart';

class TaskQueryVisualRoute extends StatefulWidget {
  const TaskQueryVisualRoute({
    super.key,
    required this.name,
    required this.queryText,
    this.otherNames = const {},
  });

  final String name;
  final String queryText;
  final Set<String> otherNames;

  @override
  State<TaskQueryVisualRoute> createState() => _TaskQueryVisualRouteState();
}

class _TaskQueryVisualRouteState extends State<TaskQueryVisualRoute> {
  late final TextEditingController _nameController;
  late final TextEditingController _queryController;
  TaskQuery _query = const TaskQuery.and();
  bool _validatingQuery = true;
  bool _showNameError = false;
  String? _queryError;
  int _queryRevision = 0;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.name);
    _queryController = TextEditingController(text: widget.queryText);
    unawaited(_parseText(widget.queryText));
  }

  @override
  void dispose() {
    _nameController.dispose();
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name.isEmpty ? 'Add context' : 'Edit context'),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: widget.name.isEmpty ? 'Add context' : 'Save context',
        shape: const CircleBorder(),
        onPressed: !_validatingQuery && _queryError == null ? _save : null,
        child: Icon(
          widget.name.isEmpty ? Icons.add_rounded : Icons.check_rounded,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
        children: [
          TextField(
            controller: _nameController,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Name',
              border: const OutlineInputBorder(),
              errorText: _showNameError ? _nameError : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _queryController,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: 'Query',
              border: const OutlineInputBorder(),
              errorText: _queryError,
              suffixIcon: _validatingQuery
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
            ),
            onChanged: _parseText,
          ),
          const SizedBox(height: 12),
          _node(_query, _setQuery),
        ],
      ),
    );
  }

  // A null onRemove marks the root node.
  Widget _node(
    TaskQuery query,
    ValueChanged<TaskQuery> onChanged, [
    VoidCallback? onRemove,
  ]) {
    Widget group(
      _BlockKind kind,
      List<TaskQuery> terms,
      _GroupFactory create,
    ) => _group(query, kind, terms, create, onChanged, onRemove);
    Widget leaf(_BlockKind kind, String value) =>
        _leaf(query, kind, value, onChanged, onRemove);

    return switch (query) {
      TaskQuery_And(:final terms) => group(
        _BlockKind.and,
        terms,
        TaskQuery.and,
      ),
      TaskQuery_Or(:final terms) => group(_BlockKind.or, terms, TaskQuery.or),
      TaskQuery_Not(:final terms) => group(
        _BlockKind.not,
        terms,
        TaskQuery.not,
      ),
      TaskQuery_Id(:final id) => leaf(_BlockKind.id, '$id'),
      TaskQuery_Tag(:final tag) => leaf(_BlockKind.tag, tag),
      TaskQuery_Project(:final project) => leaf(_BlockKind.project, project),
      TaskQuery_Priority(:final priority) => leaf(
        _BlockKind.priority,
        priority.name,
      ),
      TaskQuery_Status(:final status) => leaf(_BlockKind.status, status.name),
      TaskQuery_Due(:final due) => leaf(
        _BlockKind.due,
        due ? 'any date' : 'no date',
      ),
      TaskQuery_Text(:final text) => leaf(_BlockKind.text, text),
    };
  }

  Widget _group(
    TaskQuery query,
    _BlockKind kind,
    List<TaskQuery> terms,
    _GroupFactory create,
    ValueChanged<TaskQuery> onChanged,
    VoidCallback? onRemove,
  ) {
    final colors = Theme.of(context).colorScheme;
    final empty = terms.isEmpty;
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(kind.icon, size: 19),
        const SizedBox(width: 8),
        Text(kind.label, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    );
    return Material(
      color: switch (kind) {
        _BlockKind.and => colors.primaryContainer,
        _BlockKind.or => colors.tertiaryContainer,
        _ => colors.errorContainer,
      },
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: empty ? colors.error : colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 2, 5, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: kind == _BlockKind.not
                      ? title
                      : PopupMenuButton<_BlockKind>(
                          tooltip: 'Change group type',
                          onSelected: (selected) {
                            if (selected == kind) return;
                            onChanged(
                              selected == _BlockKind.and
                                  ? TaskQuery.and(terms: terms)
                                  : TaskQuery.or(terms: terms),
                            );
                          },
                          itemBuilder: (context) => [
                            for (final option in const [
                              _BlockKind.and,
                              _BlockKind.or,
                            ])
                              CheckedPopupMenuItem(
                                value: option,
                                checked: option == kind,
                                child: Text(option.label),
                              ),
                          ],
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              title,
                              const SizedBox(width: 2),
                              const Icon(Icons.arrow_drop_down, size: 18),
                            ],
                          ),
                        ),
                ),
                if (!empty) _addMenu(query, onChanged),
                if (onRemove != null)
                  IconButton(
                    tooltip: 'Remove group',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: onRemove,
                  ),
              ],
            ),
            if (empty)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 0, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'No terms yet',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                    _addMenu(query, onChanged, labeled: true),
                  ],
                ),
              )
            else
              Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.only(left: 8),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(color: colors.outlineVariant),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, term) in terms.indexed) ...[
                      if (index > 0) const SizedBox(height: 4),
                      _node(
                        term,
                        (updated) => onChanged(
                          create(terms: [...terms]..[index] = updated),
                        ),
                        () => onChanged(
                          create(terms: [...terms]..removeAt(index)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _addMenu(
    TaskQuery target,
    ValueChanged<TaskQuery> onChanged, {
    bool labeled = false,
  }) {
    return PopupMenuButton<_BlockKind>(
      tooltip: 'Add term',
      onSelected: (kind) => unawaited(_addTerm(target, kind, onChanged)),
      itemBuilder: (context) => [
        for (final kind in _BlockKind.values.skip(1)) ...[
          if (kind == _BlockKind.text)
            const PopupMenuItem(enabled: false, child: Text('Conditions')),
          if (kind == _BlockKind.and) ...const [
            PopupMenuDivider(),
            PopupMenuItem(enabled: false, child: Text('Logic groups')),
          ],
          PopupMenuItem(
            value: kind,
            child: Row(
              children: [
                Icon(kind.icon, size: 19),
                const SizedBox(width: 10),
                Text(kind.label),
              ],
            ),
          ),
        ],
      ],
      child: labeled
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add, size: 18),
                  SizedBox(width: 4),
                  Text('Add term'),
                ],
              ),
            )
          : const SizedBox.square(dimension: 40, child: Icon(Icons.add)),
    );
  }

  Widget _leaf(
    TaskQuery query,
    _BlockKind kind,
    String value,
    ValueChanged<TaskQuery> onChanged,
    VoidCallback? onRemove,
  ) {
    final colors = Theme.of(context).colorScheme;
    final editable = kind != _BlockKind.id;
    return Material(
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: editable
            ? () async {
                final edited = await _editTerm(query, kind);
                if (mounted && edited != null) onChanged(edited);
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
          child: Row(
            children: [
              Icon(kind.icon, size: 18),
              const SizedBox(width: 6),
              Text(
                '${kind.label}:',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Tooltip(
                  message: value,
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              if (editable) const Icon(Icons.edit, size: 16),
              if (onRemove == null)
                _addMenu(query, onChanged)
              else
                IconButton(
                  tooltip: 'Remove term',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: onRemove,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<TaskQuery?> _editTerm(TaskQuery query, _BlockKind kind) {
    var draft = query;
    final decoration = InputDecoration(
      labelText: kind.label,
      border: const OutlineInputBorder(),
    );
    return showDialog<TaskQuery>(
      context: context,
      builder: (context) {
        Widget textField(String text, TaskQuery Function(String) create) =>
            TextFormField(
              initialValue: text,
              autofocus: true,
              decoration: decoration,
              onChanged: (value) => draft = create(value),
              onFieldSubmitted: (_) => Navigator.pop(context, draft),
            );
        Widget dropdown<T extends Enum>(
          T selected,
          List<T> values,
          TaskQuery Function(T) create,
        ) => DropdownButtonFormField<T>(
          initialValue: selected,
          decoration: decoration,
          items: [
            for (final value in values)
              DropdownMenuItem(value: value, child: Text(value.name)),
          ],
          onChanged: (value) {
            if (value != null) draft = create(value);
          },
        );

        return AlertDialog(
          title: Text('Edit ${kind.label}'),
          content: switch (query) {
            TaskQuery_Tag(:final tag) => textField(
              tag,
              (value) => TaskQuery.tag(tag: value),
            ),
            TaskQuery_Project(:final project) => textField(
              project,
              (value) => TaskQuery.project(project: value),
            ),
            TaskQuery_Text(:final text) => textField(
              text,
              (value) => TaskQuery.text(text: value),
            ),
            TaskQuery_Priority(:final priority) => dropdown(
              priority,
              TaskPriority.values,
              (value) => TaskQuery.priority(priority: value),
            ),
            TaskQuery_Status(:final status) => dropdown(
              status,
              TaskStatus.values,
              (value) => TaskQuery.status(status: value),
            ),
            TaskQuery_Due() => StatefulBuilder(
              builder: (context, setDialogState) => SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Has date')),
                  ButtonSegment(value: false, label: Text('No date')),
                ],
                selected: {(draft as TaskQuery_Due).due},
                onSelectionChanged: (selection) => setDialogState(() {
                  draft = TaskQuery.due(due: selection.single);
                }),
              ),
            ),
            _ => null,
          },
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, draft),
              child: const Text('Update'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _addTerm(
    TaskQuery target,
    _BlockKind kind,
    ValueChanged<TaskQuery> onChanged,
  ) async {
    final term = kind.isGroup
        ? kind.initialQuery
        : await _editTerm(kind.initialQuery, kind);
    if (!mounted || term == null) return;
    onChanged(switch (target) {
      TaskQuery_And(:final terms) => TaskQuery.and(terms: [...terms, term]),
      TaskQuery_Or(:final terms) => TaskQuery.or(terms: [...terms, term]),
      TaskQuery_Not(terms: []) => TaskQuery.not(terms: [term]),
      TaskQuery_Not(:final terms) => TaskQuery.not(
        terms: [
          TaskQuery.and(terms: [...terms, term]),
        ],
      ),
      _ => TaskQuery.and(terms: [target, term]),
    });
  }

  Future<void> _setQuery(TaskQuery query) {
    _query = query;
    return _run(
      TaskQueryFormatMethod(query: query).execute(),
      (response) => _queryController.text = response.query,
    );
  }

  Future<void> _parseText(String text) => _run(
    TaskQueryParseMethod(query: text).execute(),
    (response) => _query = response.query,
  );

  // Only the latest request may update the state.
  Future<void> _run<T>(Future<T> request, void Function(T) apply) async {
    final revision = ++_queryRevision;
    setState(() {
      _validatingQuery = true;
      _queryError = null;
    });
    try {
      final response = await request;
      if (!mounted || revision != _queryRevision) return;
      setState(() {
        apply(response);
        _validatingQuery = false;
      });
    } on Object catch (error) {
      if (!mounted || revision != _queryRevision) return;
      setState(() {
        _validatingQuery = false;
        _queryError = error is RustException ? error.message : '$error';
      });
    }
  }

  void _save() {
    setState(() => _showNameError = true);
    if (_nameError != null) return;
    Navigator.pop(context, (
      name: _nameController.text.trim(),
      query: _queryController.text.trim(),
    ));
  }

  String? get _nameError {
    final name = _nameController.text.trim();
    return taskContextNameError(name) ??
        (widget.otherNames.contains(name)
            ? 'Context name must be unique'
            : null);
  }
}

typedef _GroupFactory = TaskQuery Function({List<TaskQuery> terms});

// Order matters: id is not addable, and groups come last.
enum _BlockKind {
  id('ID', Icons.fingerprint),
  text('Text', Icons.text_fields),
  tag('Tag', Icons.sell),
  project('Project', Icons.folder_open),
  priority('Priority', Icons.priority_high),
  status('Status', Icons.circle),
  due('Due', Icons.event),
  and('All', Icons.call_merge),
  or('Any', Icons.call_split),
  not('Not', Icons.do_not_disturb);

  const _BlockKind(this.label, this.icon);

  final String label;
  final IconData icon;

  bool get isGroup => index >= and.index;

  TaskQuery get initialQuery => switch (this) {
    _BlockKind.id => throw UnsupportedError('ID terms cannot be added'),
    _BlockKind.text => TaskQuery.text(text: 'text'),
    _BlockKind.tag => TaskQuery.tag(tag: 'tag'),
    _BlockKind.project => TaskQuery.project(project: 'project'),
    _BlockKind.priority => TaskQuery.priority(priority: TaskPriority.medium),
    _BlockKind.status => TaskQuery.status(status: TaskStatus.pending),
    _BlockKind.due => TaskQuery.due(due: true),
    _BlockKind.and => const TaskQuery.and(),
    _BlockKind.or => const TaskQuery.or(),
    _BlockKind.not => TaskQuery.not(terms: [TaskQuery.text(text: 'text')]),
  };
}
