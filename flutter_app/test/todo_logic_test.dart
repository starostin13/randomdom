import 'package:flutter_test/flutter_test.dart';
import 'package:randomdom_flutter/domain/todo_csv.dart';
import 'package:randomdom_flutter/domain/todo_logic.dart';
import 'package:randomdom_flutter/domain/todo_models.dart';

TodoItem todo(
  String id, {
  String category = 'a',
  DateTime? start,
  DateTime? due,
  RepeatRule repeat = RepeatRule.none,
  String? parentId,
  int created = 0,
}) {
  final at = DateTime.utc(2024, 1, 1).add(Duration(minutes: created));
  return TodoItem(
    id: id,
    title: id,
    category: category,
    startDate: start,
    dueDate: due,
    repeat: repeat,
    parentId: parentId,
    createdAt: at,
    updatedAt: at,
  );
}

void main() {
  final now = DateTime(2024, 6, 15, 12);

  test('todo is hidden until its start date', () {
    expect(isVisible(todo('x', start: DateTime(2024, 6, 16)), now), isFalse);
    expect(isVisible(todo('x', start: DateTime(2024, 6, 14)), now), isTrue);
  });

  test('top todo: start date, then due date, then the rest', () {
    final todos = [
      todo('plain', created: 0),
      todo('due-late', due: DateTime(2024, 7, 1), created: 1),
      todo('due-soon', due: DateTime(2024, 6, 20), created: 2),
      todo('start', start: DateTime(2024, 6, 1), created: 3),
      todo('future', start: DateTime(2024, 7, 1), created: 4),
      todo('other-cat', category: 'b', start: DateTime(2024, 1, 1)),
    ];
    final ordered = visibleTodosForCategory(todos, 'a', now).map((t) => t.id).toList();
    expect(ordered, ['start', 'due-soon', 'due-late', 'plain']);
    expect(topTodoForCategory(todos, 'zzz', now), isNull);
  });

  test('completing a daily todo creates the next occurrence with subtasks', () {
    var n = 0;
    final todos = [
      todo('t',
          start: DateTime(2024, 6, 15),
          due: DateTime(2024, 6, 15),
          repeat: const RepeatRule(type: RepeatType.daily)),
      todo('s', parentId: 't'),
    ];
    final result = completeTodo(todos, 't', now, () => 'n${n++}');
    expect(result.todos.firstWhere((t) => t.id == 't').completed, isTrue);
    expect(result.next!.dueDate, DateTime(2024, 6, 16));
    expect(result.todos.where((t) => t.parentId == result.next!.id), hasLength(1));
  });

  test('every N days counts from completion and monthly clamps day', () {
    final result = completeTodo(
      [todo('t', due: DateTime(2024, 6, 1), repeat: const RepeatRule(type: RepeatType.everyNDays, interval: 3))],
      't',
      now,
      () => 'next',
    );
    expect(result.next!.dueDate, DateTime(2024, 6, 18));
    expect(
      shiftByRepeat(DateTime(2024, 1, 31), const RepeatRule(type: RepeatType.monthly)),
      DateTime(2024, 2, 29),
    );
  });

  test('non-repeating todo creates no next occurrence', () {
    final result = completeTodo([todo('t')], 't', now, () => 'x');
    expect(result.next, isNull);
  });

  test('microsoft todo csv import maps list, dates, steps and quoting', () {
    const csv = 'Title,List,Due Date,Status,Steps\r\n'
        '"Buy milk, eggs",Home,2024-06-20,NotStarted,"one;two"\r\n'
        ',Home,,,\r\n';
    var n = 0;
    final result = importMicrosoftTodoCsv(csv, newId: () => 'i${n++}', now: now);
    expect(result.skipped, 1);
    expect(result.todos, hasLength(3));
    expect(result.todos.first.title, 'Buy milk, eggs');
    expect(result.todos.first.category, 'home');
    expect(result.todos.first.dueDate, DateTime(2024, 6, 20));
    expect(result.todos.where((t) => t.parentId == 'i0'), hasLength(2));
  });
}
