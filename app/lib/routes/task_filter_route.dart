import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:stride/api.dart';
import 'package:stride/context.dart';
import 'package:stride/controllers/task_controller.dart';
import 'package:stride/setting.dart';

class TaskFilterRoute extends StatefulWidget {
  const TaskFilterRoute({super.key});

  @override
  State<TaskFilterRoute> createState() => _TaskFilterRouteState();
}

class _TaskFilterRouteState extends State<TaskFilterRoute> {
  final TextEditingController searchController = TextEditingController();
  Set<TaskStatus> status = <TaskStatus>{TaskStatus.pending};
  late String separateTasksBy;

  @override
  void initState() {
    super.initState();

    final query = context.taskController.activeQuery;
    if (query case TaskQuery_Filter(:final terms)) {
      for (final term in terms) {
        if (term case TaskQueryTerm_Text(:final text)) {
          searchController.text = text;
          break;
        }
      }
      status = _statusesFromTerms(terms) ?? TaskStatus.values.toSet();
    }
    separateTasksBy = RustContext.setting.value.separateTasksBy;
  }

  Set<TaskStatus>? _statusesFromTerms(List<TaskQueryTerm> terms) {
    Set<TaskStatus>? statuses;
    for (final term in terms) {
      if (term case TaskQueryTerm_Status(:final status)) {
        statuses ??= <TaskStatus>{};
        statuses.add(status);
      } else if (term case TaskQueryTerm_Or(:final terms)) {
        final nestedStatuses = _statusesFromTerms(terms);
        if (terms.isEmpty || nestedStatuses != null) {
          statuses ??= <TaskStatus>{};
          statuses.addAll(nestedStatuses ?? const <TaskStatus>{});
        }
      }
    }
    return statuses;
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMobilePlatform = Platform.isAndroid || Platform.isIOS;
    return Scaffold(
      appBar: AppBar(title: const Text('Filters')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 20.0, horizontal: 10.0),
        child: Column(
          children: [
            TextField(
              controller: searchController,
              autofocus: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Search',
              ),
            ),
            const SizedBox(height: 8.0),
            SegmentedButton<TaskStatus>(
              segments: <ButtonSegment<TaskStatus>>[
                ButtonSegment<TaskStatus>(
                  value: TaskStatus.pending,
                  icon: const Icon(Icons.calendar_month),
                  label: isMobilePlatform ? null : const Text('Pending'),
                  tooltip: 'Pending',
                ),
                ButtonSegment<TaskStatus>(
                  value: TaskStatus.done,
                  icon: const Icon(Icons.check_box),
                  label: isMobilePlatform ? null : const Text('Done'),
                  tooltip: 'Done',
                ),
                ButtonSegment<TaskStatus>(
                  value: TaskStatus.deleted,
                  icon: const Icon(Icons.delete),
                  label: isMobilePlatform ? null : const Text('Deleted'),
                  tooltip: 'Deleted',
                ),
                // TODO: Uncomment when waiting and recurring tasks are implemented.
                // ButtonSegment<TaskStatus>(
                //   value: TaskStatus.waiting,
                //   icon: const Icon(Icons.alarm),
                //   label: isMobilePlatform ? null : const Text('Waiting'),
                //   tooltip: 'Waiting',
                // ),
                // ButtonSegment<TaskStatus>(
                //   value: TaskStatus.recurring,
                //   icon: const Icon(Icons.repeat_on),
                //   label: isMobilePlatform ? null : const Text('Recurring'),
                //   tooltip: 'Recurring',
                // ),
              ],
              selected: status,
              onSelectionChanged: (newSelection) {
                setState(() {
                  status = newSelection;
                });
              },
              multiSelectionEnabled: true,
              showSelectedIcon: !isMobilePlatform,
              selectedIcon: const Icon(Icons.check),
            ),
            const SizedBox(height: 10.0),
            DropdownButtonFormField<String>(
              initialValue: separateTasksBy,
              decoration: const InputDecoration(
                labelText: 'Separate tasks by',
                prefixIcon: Icon(Icons.folder_open),
              ),
              items: [
                const DropdownMenuItem(
                  value: Setting.separateTasksByNone,
                  child: Text('None'),
                ),
                const DropdownMenuItem(
                  value: Setting.separateTasksByProject,
                  child: Text('Project'),
                ),
                if (separateTasksBy != Setting.separateTasksByNone &&
                    separateTasksBy != Setting.separateTasksByProject)
                  DropdownMenuItem(
                    value: separateTasksBy,
                    child: Text('Unknown: $separateTasksBy'),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  separateTasksBy = value;
                });
              },
            ),
            const SizedBox(height: 10.0),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: _actions(context),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context) {
    return [
      ElevatedButton.icon(
        icon: const Icon(Icons.check),
        label: const Text('Apply'),
        onPressed: () async {
          RustContext.setting.value = RustContext.setting.value.copyWith(
            separateTasksBy: separateTasksBy,
          );
          await context.taskController.filter(
            TaskQuery.filter(
              terms: [
                if (searchController.text.isNotEmpty)
                  TaskQueryTerm.text(text: searchController.text),
                if (status.length != TaskStatus.values.length)
                  TaskQueryTerm.or(
                    terms: status
                        .map((value) => TaskQueryTerm.status(status: value))
                        .toList(),
                  ),
              ],
            ),
          );
          if (context.mounted) {
            Navigator.popUntil(context, (route) => route.isFirst);
          }
        },
      ),
    ];
  }
}
