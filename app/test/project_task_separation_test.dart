import 'package:flutter_test/flutter_test.dart';
import 'package:stride/api.dart';
import 'package:stride/routes/tasks_route.dart';
import 'package:stride/setting.dart';
import 'package:uuid/uuid.dart';

void main() {
  // ignore: use_named_constants
  const id = UuidValue.fromNamespace(Namespace.nil);

  test('tasks are grouped by project in first-seen order', () {
    final homeOne = Task(id: id, title: 'Home one', project: 'Home');
    final work = Task(id: id, title: 'Work', project: 'Work');
    final homeTwo = Task(id: id, title: 'Home two', project: ' Home ');
    final unassigned = Task(id: id, title: 'Unassigned');

    final entries = TaskListEntries.byProject([
      homeOne,
      work,
      homeTwo,
      unassigned,
    ]);

    expect(entries.map((entry) => entry.project), [
      'Home',
      null,
      null,
      'Work',
      null,
      null,
      null,
    ]);
    expect(entries.map((entry) => entry.task), [
      null,
      homeOne,
      homeTwo,
      null,
      work,
      null,
      unassigned,
    ]);
  });

  test('ungrouped and empty task lists have no project headings', () {
    final first = Task(id: id, title: 'First', project: 'Work');
    final second = Task(id: id, title: 'Second');

    expect(TaskListEntries.byProject([]), isEmpty);
    final entries = TaskListEntries.tasks([first, second]);
    expect(entries.map((entry) => entry.task), [first, second]);
  });
}
