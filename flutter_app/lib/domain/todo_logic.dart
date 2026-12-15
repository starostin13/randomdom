import 'todo_models.dart';

double moodAdjustment(List<MoodEntry> log, DateTime now) {
  final cutoff = now.subtract(const Duration(days: 7));
  final recent = log.where((entry) =>
      !entry.at.isBefore(cutoff) && !entry.at.isAfter(now) &&
      (entry.mood == 'bad' || entry.mood == 'neutral'));
  if (recent.isEmpty) return 0;
  final badCount = recent.where((entry) => entry.mood == 'bad').length;
  return (2 * badCount / recent.length - 1) * 0.25;
}

List<TodoItem> mergeSyncedTodos(List<TodoItem> local, List<TodoItem> remote) {
  final merged = <String, TodoItem>{for (final todo in local) todo.id: todo};
  for (final todo in remote) {
    final existing = merged[todo.id];
    if (existing == null || !existing.updatedAt.isAfter(todo.updatedAt)) {
      merged[todo.id] = todo;
    }
  }
  return merged.values.toList();
}

DateTime _addMonths(DateTime date, int months) {
  final totalMonths = date.year * 12 + (date.month - 1) + months;
  final year = totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  final day = date.day > lastDay ? lastDay : date.day;
  return DateTime(year, month, day, date.hour, date.minute, date.second);
}

DateTime shiftByRepeat(DateTime date, RepeatRule rule, {int times = 1}) {
  switch (rule.type) {
    case RepeatType.none:
      return date;
    case RepeatType.daily:
      return DateTime(date.year, date.month, date.day + times, date.hour, date.minute);
    case RepeatType.weekly:
      return DateTime(date.year, date.month, date.day + 7 * times, date.hour, date.minute);
    case RepeatType.monthly:
      return _addMonths(date, times);
    case RepeatType.yearly:
      return _addMonths(date, 12 * times);
    case RepeatType.everyNDays:
      return DateTime(date.year, date.month, date.day + rule.interval * times, date.hour, date.minute);
  }
}

/// A todo is hidden until its start date.
bool isVisible(TodoItem todo, DateTime now) {
  if (todo.deleted || todo.completed) {
    return false;
  }
  final start = todo.startDate;
  return start == null || !start.isAfter(now);
}

/// Order: todos with a start date (earliest first), then todos with a due date
/// (earliest first), then the rest (oldest first).
int compareTodos(TodoItem a, TodoItem b) {
  int tier(TodoItem t) => t.startDate != null ? 0 : (t.dueDate != null ? 1 : 2);
  final tierA = tier(a);
  final tierB = tier(b);
  if (tierA != tierB) {
    return tierA.compareTo(tierB);
  }
  if (tierA == 0) {
    final byStart = a.startDate!.compareTo(b.startDate!);
    if (byStart != 0) {
      return byStart;
    }
    if (a.dueDate != null && b.dueDate != null) {
      final byDue = a.dueDate!.compareTo(b.dueDate!);
      if (byDue != 0) {
        return byDue;
      }
    } else if (a.dueDate != null) {
      return -1;
    } else if (b.dueDate != null) {
      return 1;
    }
  } else if (tierA == 1) {
    final byDue = a.dueDate!.compareTo(b.dueDate!);
    if (byDue != 0) {
      return byDue;
    }
  }
  return a.createdAt.compareTo(b.createdAt);
}

/// Visible top-level open todos for [category], best first.
List<TodoItem> visibleTodosForCategory(
  List<TodoItem> todos,
  String category,
  DateTime now,
) {
  return todos
      .where((t) => !t.isSubtask && t.category == category && isVisible(t, now))
      .toList()
    ..sort(compareTodos);
}

TodoItem? topTodoForCategory(List<TodoItem> todos, String category, DateTime now) {
  final list = visibleTodosForCategory(todos, category, now);
  return list.isEmpty ? null : list.first;
}

class CompletionResult {
  const CompletionResult({required this.todos, this.next});

  final List<TodoItem> todos;
  final TodoItem? next;
}

/// Marks [id] completed. A repeating todo spawns its next occurrence
/// (with fresh copies of its subtasks), using [newId] to generate ids.
CompletionResult completeTodo(
  List<TodoItem> todos,
  String id,
  DateTime now,
  String Function() newId,
) {
  final index = todos.indexWhere((t) => t.id == id);
  if (index < 0) {
    return CompletionResult(todos: todos);
  }
  final stamp = now.toUtc();
  final target = todos[index];
  final updated = List<TodoItem>.of(todos);
  updated[index] = target.copyWith(completed: true, completedAt: stamp, updatedAt: stamp);

  if (target.isSubtask || !target.repeat.isRepeating) {
    return CompletionResult(todos: updated);
  }

  DateTime? nextStart;
  DateTime? nextDue;
  final rule = target.repeat;
  if (rule.type == RepeatType.everyNDays) {
    final span = (target.startDate != null && target.dueDate != null)
        ? target.dueDate!.difference(target.startDate!)
        : null;
    nextDue = DateTime(now.year, now.month, now.day + rule.interval);
    if (target.startDate != null) {
      nextStart = span != null ? nextDue.subtract(span) : nextDue;
    }
    if (target.dueDate == null) {
      nextDue = null;
      nextStart ??= DateTime(now.year, now.month, now.day + rule.interval);
    }
  } else {
    nextStart = target.startDate == null ? null : shiftByRepeat(target.startDate!, rule);
    nextDue = target.dueDate == null ? null : shiftByRepeat(target.dueDate!, rule);
    if (nextStart == null && nextDue == null) {
      nextStart = shiftByRepeat(DateTime(now.year, now.month, now.day), rule);
    }
  }

  final next = TodoItem(
    id: newId(),
    title: target.title,
    category: target.category,
    notes: target.notes,
    startDate: nextStart,
    dueDate: nextDue,
    attachment: target.attachment,
    repeat: target.repeat,
    createdAt: stamp,
    updatedAt: stamp,
  );
  updated.add(next);
  for (final sub in todos.where((t) => t.parentId == target.id && !t.deleted)) {
    updated.add(TodoItem(
      id: newId(),
      title: sub.title,
      category: sub.category,
      notes: sub.notes,
      attachment: sub.attachment,
      parentId: next.id,
      createdAt: stamp,
      updatedAt: stamp,
    ));
  }
  return CompletionResult(todos: updated, next: next);
}

/// Distinct categories (item values) across all lists, excluding nested-list links.
List<String> collectCategories(Iterable<String> itemValues, Iterable<String> todoCategories) {
  final set = <String>{
    for (final value in itemValues)
      if (value.trim().isNotEmpty) categoryKeyOf(value),
    ...todoCategories.where((c) => c.isNotEmpty),
  };
  return set.toList()..sort();
}
