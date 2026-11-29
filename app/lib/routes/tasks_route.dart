import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:stride/api.dart';
import 'package:stride/context.dart';
import 'package:stride/controllers/task_controller.dart';
import 'package:stride/routes/initial_route.dart';
import 'package:stride/routes/repository_route.dart';
import 'package:stride/routes/task_route.dart';
import 'package:stride/setting.dart';
import 'package:stride/utils/functions.dart';
import 'package:stride/widgets/custom_app_bar.dart';
import 'package:stride/widgets/infinite_rotation_animation.dart';
import 'package:stride/widgets/task_item_widget.dart';

class TasksRoute extends StatefulWidget {
  const TasksRoute({super.key});

  @override
  State<TasksRoute> createState() => _TasksRouteState();
}

class _TasksRouteState extends State<TasksRoute> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.taskController.fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: RustContext.setting,
      builder: (context, setting, _) => ValueListenableBuilder(
        valueListenable: context.taskController.state,
        builder: (context, state, _) {
          final entries =
              setting.separateTasksBy == Setting.separateTasksByProject
              ? TaskListEntries.byProject(state.tasks)
              : TaskListEntries.tasks(state.tasks);
          return Scaffold(
            drawer: _drawer(),
            appBar: CustomAppBar(title: 'Tasks ( ${state.tasks.length} )'),
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5.0),
              child: Column(
                children: [
                  Expanded(
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.trackpad,
                          PointerDeviceKind.stylus,
                        },
                      ),
                      child: RefreshIndicator(
                        onRefresh: _onRefresh,
                        child: ListView.builder(
                          itemCount: entries.length + 1,
                          itemBuilder: (context, index) {
                            if (index == entries.length) {
                              return const SizedBox(height: 50);
                            }

                            final entry = entries[index];
                            if (entry.task case final task?) {
                              return _taskItem(task, context);
                            }
                            return _projectSeparator(entry.project);
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            floatingActionButton: FloatingActionButton(
              shape: const CircleBorder(),
              onPressed: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (context) => const TaskRoute()),
                );
              },
              child: const Icon(Icons.add_circle, size: 50),
            ),
          );
        },
      ),
    );
  }

  Widget _projectSeparator(String? project) {
    final theme = Theme.of(context);
    final label = project == null || project.trim().isEmpty
        ? 'No project'
        : project;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
      child: Row(
        children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: .w600,
              ),
            ),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }

  Future<void> _onRefresh() async {
    await context.taskController.sync();
  }

  TaskItem _taskItem(Task task, BuildContext context) {
    Future<bool> onSwipeRight() async {
      var status = TaskStatus.done;
      if (task.status == TaskStatus.done || task.status == TaskStatus.deleted) {
        status = TaskStatus.pending;
      }
      await context.taskController.changeStatus(task, status);
      return true;
    }

    Future<bool> onSwipeLeft() async {
      final additionalMessage = task.status == TaskStatus.deleted
          ? ' forever'
          : '';

      return await showAlertDialog<bool>(
            context: context,
            content: Text(
              'Are you sure you want to delete this task$additionalMessage?',
              style: const TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            onConfirm: (context) async {
              await context.taskController.removeTask(task);
              return true;
            },
          ) ??
          false;
    }

    return TaskItem(
      task: task,
      onSwipeRight: onSwipeRight,
      swipeRightIcon:
          (task.status == TaskStatus.done || task.status == TaskStatus.deleted)
          ? const Icon(Icons.calendar_month, color: Colors.white)
          : const Icon(Icons.check, color: Colors.white),
      swipeRightColor:
          (task.status == TaskStatus.done || task.status == TaskStatus.deleted)
          ? Colors.purpleAccent
          : Colors.greenAccent,
      swipeRightText:
          (task.status == TaskStatus.done || task.status == TaskStatus.deleted)
          ? 'Pending'
          : null,
      onSwipeLeft: onSwipeLeft,
      swipeLeftIcon: task.status == TaskStatus.deleted
          ? const Icon(Icons.delete_forever, color: Colors.white)
          : const Icon(Icons.delete, color: Colors.white),
      onLongPress: () {
        Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (context) => TaskRoute(task: task)),
        );
      },
    );
  }

  CustomDrawer _drawer() {
    return CustomDrawer();
  }
}

class TaskListEntries {
  final String? project;
  final Task? task;

  const TaskListEntries.task(this.task) : project = null;
  const TaskListEntries.separator(this.project) : task = null;

  static List<TaskListEntries> tasks(List<Task> tasks) =>
      tasks.map(TaskListEntries.task).toList();

  static List<TaskListEntries> byProject(List<Task> tasks) {
    final grouped = <String?, List<Task>>{};
    for (final task in tasks) {
      final project = task.project?.trim();
      final key = project == null || project.isEmpty ? null : project;
      (grouped[key] ??= []).add(task);
    }

    return [
      for (final entry in grouped.entries) ...[
        TaskListEntries.separator(entry.key),
        ...entry.value.map(TaskListEntries.task),
      ],
    ];
  }
}

class CustomDrawer extends StatefulWidget {
  const CustomDrawer({super.key});

  @override
  State<CustomDrawer> createState() => _CustomDrawerState();
}

class _CustomDrawerState extends State<CustomDrawer> {
  @override
  Widget build(BuildContext context) {
    final taskController = context.taskController;
    return Drawer(
      child: SingleChildScrollView(
        child: ValueListenableBuilder(
          valueListenable: RustContext.repositories,
          builder: (context, repositories, child) {
            return Padding(
              padding: const EdgeInsets.all(10.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Repository',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (context) => const InitialRoute(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  const Divider(),
                  _repositories(repositories, taskController),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _repositories(
    List<RepositoryDescriptor> repositories,
    TaskController taskController,
  ) {
    return ValueListenableBuilder(
      valueListenable: RustContext.syncingRepositories,
      builder: (context, state, _) {
        return ListView.builder(
          shrinkWrap: true,
          itemCount: repositories.length,
          itemBuilder: (context, index) {
            final repository = repositories[index];
            final selected = repository.id == taskController.repositoryUuid;
            return Card(
              child: ListTile(
                title: Wrap(
                  children: [
                    Text(repository.name ?? 'unnamed'),
                    if (state[repository.id]?.syncing ?? false)
                      IconButton(
                        onPressed: () {},
                        icon: const InfiniteRotationAnimation(
                          child: Icon(Icons.sync),
                        ),
                      ),
                  ],
                ),
                subtitle: Text(repository.id.toString()),
                subtitleTextStyle: const TextStyle(fontSize: 8),
                selected: selected,
                selectedColor: Colors.amber[900],
                onTap: selected
                    ? null
                    : () async {
                        RustContext.setting.value = RustContext.setting.value
                            .copyWith(currentRepository: repository.id);
                      },
                onLongPress: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) =>
                          RepositoryRoute(repositoryUuid: repository.id),
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}
