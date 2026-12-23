import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Notification;
import 'package:stride/api.dart';
import 'package:stride/context.dart';
import 'package:stride/logging.dart';
import 'package:stride/setting.dart';
import 'package:stride/task_context.dart';
import 'package:uuid/uuid.dart';

class TaskState {
  final List<Task> tasks;
  final TaskQuery? query;

  const TaskState({required this.tasks, this.query});
}

class TaskController {
  final ValueNotifier<TaskState> state = ValueNotifier(
    const TaskState(tasks: []),
  );

  UuidValue? repositoryUuid;
  TaskQuery? activeQuery;
  late final Future<void> _activeContextInitialization;
  final List<StreamSubscription<Notification>> _subscriptions = [];

  TaskController() {
    _activeContextInitialization = _loadActiveContext();
    RustContext.repositories.addListener(_onRepositoriesChanged);
    repositoryUuid = _currentRepositoryUuid();

    _subscriptions.add(
      RustContext.listenTo<RepositoryChangedNotification>((event) async {
        if (event.repositoryId == repositoryUuid && event.changes.isNotEmpty) {
          await fetch();
        }
      }),
    );
    _subscriptions.add(
      RustContext.listenTo<RepositoryTaskAddedNotification>((event) async {
        if (event.repositoryId == repositoryUuid) {
          await fetch();
        }
      }),
    );
    _subscriptions.add(
      RustContext.listenTo<RepositoryTaskRemovedNotification>((event) async {
        if (event.repositoryId == repositoryUuid) {
          await fetch();
        }
      }),
    );
    _subscriptions.add(
      RustContext.listenTo<RepositoryTaskUpdatedNotification>((event) async {
        if (event.repositoryId == repositoryUuid) {
          await fetch();
        }
      }),
    );
    _subscriptions.add(
      RustContext.listenTo<StorageChangedNotification>((event) async {
        if (event.repositoryId != null) return;
        if (event.key == Setting.currentRepositoryKey) {
          repositoryUuid = (event.value as ConfigValue_Uuid).value;
          await fetch();
        } else if (_isContextStorageKey(event.key)) {
          await _refreshActiveContext();
        }
      }),
    );
  }

  void _onRepositoriesChanged() {
    unawaited(_dispatch(_handleRepositoriesChanged));
  }

  Future<void> _handleRepositoriesChanged() async {
    final nextRepositoryUuid = _currentRepositoryUuid();
    if (repositoryUuid != nextRepositoryUuid) {
      repositoryUuid = nextRepositoryUuid;
      await fetch();
    }
  }

  UuidValue? _currentRepositoryUuid() {
    final repositories = RustContext.repositories.value;
    final selected = RustContext.setting.value.currentRepository;
    if (selected != null &&
        repositories.any((repository) => repository.id == selected)) {
      return selected;
    }
    return repositories.firstOrNull?.id;
  }

  bool _isContextStorageKey(String key) =>
      key == activeTaskContextKey || key.startsWith(taskContextPrefix);

  Future<void> _loadActiveContext() async {
    try {
      activeQuery = await TaskContextStorage.loadActiveQuery();
    } on Object catch (error, stackTrace) {
      Log.reportError(
        error,
        stackTrace: stackTrace,
        message: 'failed to load active task context',
      );
    }
  }

  Future<void> _refreshActiveContext() async {
    await _loadActiveContext();
    await fetch();
  }

  Future<List<Task>> _tasks() async {
    await _activeContextInitialization;
    final id = repositoryUuid ?? _currentRepositoryUuid();
    if (id == null) return const [];

    final result = await RepositoryTaskQueryMethod(
      repositoryId: id,
      query: activeQuery ?? TaskQuery.status(status: TaskStatus.pending),
    ).execute();
    return result.tasks;
  }

  Future<List<Task>> query(TaskQuery query) async {
    final id = repositoryUuid ?? _currentRepositoryUuid();
    if (id == null) return const [];
    final result = await RepositoryTaskQueryMethod(
      repositoryId: id,
      query: query,
    ).execute();
    return result.tasks;
  }

  UuidValue _requireRepositoryUuid() =>
      repositoryUuid ??
      _currentRepositoryUuid() ??
      (throw StateError('No repository is selected'));

  Future<void> fetch() => _dispatch(() async {
    _updateState(tasks: await _tasks());
  });

  Future<void> addTask(Task task) => _dispatch(() async {
    await RepositoryTaskAddMethod(
      repositoryId: _requireRepositoryUuid(),
      task: task,
    ).execute();
  });

  Future<void> removeTask(Task task) => _dispatch(() async {
    if (task.status == TaskStatus.deleted) {
      await RepositoryTaskRemoveMethod(
        repositoryId: _requireRepositoryUuid(),
        taskId: task.id,
      ).execute();
    } else {
      await RepositoryTaskUpdateMethod(
        repositoryId: _requireRepositoryUuid(),
        task: task.copyWith(status: TaskStatus.deleted),
      ).execute();
    }
  });

  Future<void> removeRepository(UuidValue id) => _dispatch(() async {
    await RepositoryRemoveMethod(repositoryId: id).execute();
    await RustContext.refreshRepositories();
  });

  Future<void> changeStatus(Task task, TaskStatus status) =>
      _dispatch(() async {
        await RepositoryTaskUpdateMethod(
          repositoryId: _requireRepositoryUuid(),
          task: task.copyWith(status: status),
        ).execute();
      });

  Future<void> updateTask(Task task) => _dispatch(() async {
    await RepositoryTaskUpdateMethod(
      repositoryId: _requireRepositoryUuid(),
      task: task,
    ).execute();
  });

  Future<void> sync() => _dispatch(() async {
    try {
      final id = repositoryUuid ?? _currentRepositoryUuid();
      if (id != null) {
        await RepositorySyncMethod(id: id).execute();
      }
    } finally {
      _updateState(tasks: await _tasks());
    }
  });

  Future<void> filter(TaskQuery? query) => _dispatch(() async {
    activeQuery = query;
    _updateState(tasks: await _tasks());
  });

  void _updateState({required List<Task> tasks}) {
    state.value = TaskState(tasks: tasks, query: activeQuery);
  }

  Future<void> _dispatch(Future<void> Function() action) async {
    try {
      await action();
    } catch (error, stackTrace) {
      Log.reportError(error, stackTrace: stackTrace, message: 'task');
    }
  }

  void dispose() {
    RustContext.repositories.removeListener(_onRepositoriesChanged);
    state.dispose();

    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
  }
}

class TaskControllerProvider extends StatefulWidget {
  const TaskControllerProvider({super.key, required this.child});

  final Widget child;

  @override
  State<TaskControllerProvider> createState() => _TaskControllerProviderState();
}

class _TaskControllerProviderState extends State<TaskControllerProvider> {
  late final TaskController controller = TaskController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _TaskControllerScope(controller: controller, child: widget.child);
}

class _TaskControllerScope extends InheritedWidget {
  const _TaskControllerScope({required this.controller, required super.child});

  final TaskController controller;

  @override
  bool updateShouldNotify(_TaskControllerScope oldWidget) =>
      controller != oldWidget.controller;

  static TaskController of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_TaskControllerScope>();
    if (scope == null) {
      throw FlutterError(
        'TaskControllerProvider is missing from the widget tree',
      );
    }
    return scope.controller;
  }
}

extension TaskControllerContext on BuildContext {
  TaskController get taskController => _TaskControllerScope.of(this);
}
