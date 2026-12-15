import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:randomdom_flutter/domain/engine.dart';
import 'package:randomdom_flutter/domain/models.dart';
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

class FixedRandom implements Random {
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0.55;
  @override
  int nextInt(int max) => 0;
}

void main() {
  final now = DateTime(2024, 6, 15, 12);

  test('mood adjustment uses only recent moods and remains bounded', () {
    expect(moodAdjustment([], now), 0);
    expect(moodAdjustment([MoodEntry(mood: 'bad', at: now)], now), 0.25);
    expect(moodAdjustment([MoodEntry(mood: 'neutral', at: now)], now), -0.25);
    expect(moodAdjustment([
      MoodEntry(mood: 'bad', at: now),
      MoodEntry(mood: 'neutral', at: now),
      MoodEntry(mood: 'bad', at: now.subtract(const Duration(days: 8))),
      MoodEntry(mood: 'bad', at: now.add(const Duration(seconds: 1))),
    ], now), 0);
    final oldStore = TodoStoreData.fromJson({});
    expect(oldStore.moodAdjustmentEnabled, isFalse);
    expect(TodoStoreData.fromJson(oldStore.copyWith(moodAdjustmentEnabled: true).toJson())
        .moodAdjustmentEnabled, isTrue);
  });

  test('mood adjustment changes selection without changing configured weights', () async {
    const fun = RandomDomItem(id: 'fun', type: ItemType.text, value: 'fun', weight: 1, category: ItemCategory.fun);
    const serious = RandomDomItem(id: 'serious', type: ItemType.text, value: 'serious', weight: 1, category: ItemCategory.serious);
    final config = RandomDomConfig(schemaVersion: 2, moodPolicy: MoodPolicy.defaultPolicy(), lists: {
      'main': RandomDomList(name: 'main', items: const [fun, serious]),
    });
    Future<String> pick(double adjustment) async => (await RandomDomEngine(
      config: config, random: FixedRandom(), moodAdjustment: adjustment,
    ).selectFromList(listId: 'main', mood: 'neutral')).item.id;
    expect(await pick(0.25), 'fun');
    expect(await pick(-0.25), 'serious');
    expect(config.lists['main']!.items.map((item) => item.weight), [1, 1]);
  });

  test('sync merge keeps newer changes and tombstones, with server winning ties', () {
    final base = todo('shared');
    final newer = base.copyWith(title: 'newer', updatedAt: base.updatedAt.add(const Duration(seconds: 1)));
    final deleted = todo('deleted').copyWith(deleted: true, updatedAt: now.toUtc());
    final remoteTie = todo('tie').copyWith(title: 'server', updatedAt: base.updatedAt);
    final result = mergeSyncedTodos(
      [newer, deleted, todo('tie'), todo('local')],
      [base, todo('deleted'), remoteTie, todo('remote')],
    );
    final byId = {for (final item in result) item.id: item};
    expect(byId['shared']!.title, 'newer');
    expect(byId['deleted']!.deleted, isTrue);
    expect(byId['tie']!.title, 'server');
    expect(byId.keys, containsAll(['local', 'remote']));
  });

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
