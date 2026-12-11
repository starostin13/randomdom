import 'todo_models.dart';

/// Parses RFC4180-style CSV (quotes, escaped quotes, embedded newlines).
List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var hasData = false;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    if (hasData || row.length > 1 || row.first.isNotEmpty) {
      rows.add(row);
    }
    row = <String>[];
    hasData = false;
  }

  final src = text.startsWith('\uFEFF') ? text.substring(1) : text;
  for (var i = 0; i < src.length; i++) {
    final ch = src[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < src.length && src[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
      hasData = true;
    } else if (ch == ',') {
      endField();
      hasData = true;
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < src.length && src[i + 1] == '\n') {
        i++;
      }
      endRow();
    } else {
      field.write(ch);
      hasData = true;
    }
  }
  if (field.isNotEmpty || row.isNotEmpty || hasData) {
    endRow();
  }
  return rows;
}

DateTime? _parseDate(String raw) {
  final value = raw.trim();
  if (value.isEmpty) {
    return null;
  }
  final iso = DateTime.tryParse(value);
  if (iso != null) {
    return iso;
  }
  final match = RegExp(r'^(\d{1,2})[./](\d{1,2})[./](\d{4})(?:\s+(\d{1,2}):(\d{2}))?$')
      .firstMatch(value);
  if (match != null) {
    final a = int.parse(match.group(1)!);
    final b = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    final hour = int.tryParse(match.group(4) ?? '') ?? 0;
    final minute = int.tryParse(match.group(5) ?? '') ?? 0;
    // Day-first unless that is impossible (e.g. 12/31/2024).
    final dayFirst = b <= 12;
    return dayFirst
        ? DateTime(year, b, a, hour, minute)
        : DateTime(year, a, b, hour, minute);
  }
  return null;
}

RepeatRule _parseRepeat(String raw) {
  final value = raw.trim().toLowerCase();
  if (value.isEmpty) {
    return RepeatRule.none;
  }
  final everyN = RegExp(r'(\d+)').firstMatch(value);
  if (value.contains('daily') || value.contains('ежедневно')) {
    return const RepeatRule(type: RepeatType.daily);
  }
  if (value.contains('week') || value.contains('еженедельно')) {
    return const RepeatRule(type: RepeatType.weekly);
  }
  if (value.contains('month') || value.contains('ежемесячно')) {
    return const RepeatRule(type: RepeatType.monthly);
  }
  if (value.contains('year') || value.contains('ежегодно')) {
    return const RepeatRule(type: RepeatType.yearly);
  }
  if (everyN != null && value.contains('day')) {
    return RepeatRule(type: RepeatType.everyNDays, interval: int.parse(everyN.group(1)!));
  }
  return RepeatRule.none;
}

class CsvImportResult {
  const CsvImportResult({required this.todos, required this.skipped});

  final List<TodoItem> todos;
  final int skipped;
}

/// Imports a Microsoft To Do / Outlook task CSV export. Columns are matched by
/// header name (case-insensitive); the list name becomes the category and
/// "Steps"/"Subtasks" (separated by `;` or newline) become subtasks.
CsvImportResult importMicrosoftTodoCsv(
  String csv, {
  required String Function() newId,
  required DateTime now,
  String defaultCategory = 'imported',
}) {
  final rows = parseCsv(csv);
  if (rows.length < 2) {
    return const CsvImportResult(todos: [], skipped: 0);
  }
  final header = rows.first.map((h) => h.trim().toLowerCase()).toList();

  int col(List<String> names) {
    for (final name in names) {
      final i = header.indexOf(name);
      if (i >= 0) {
        return i;
      }
    }
    return -1;
  }

  final titleCol = col(['title', 'subject', 'task', 'name']);
  final listCol = col(['list', 'list name', 'category', 'categories', 'folder']);
  final startCol = col(['start date', 'startdate', 'start']);
  final dueCol = col(['due date', 'duedate', 'due']);
  final notesCol = col(['notes', 'note', 'body', 'description']);
  final statusCol = col(['status', 'completed']);
  final repeatCol = col(['repeat', 'recurrence', 'recurring']);
  final stepsCol = col(['steps', 'subtasks', 'subtask']);
  final stamp = now.toUtc();

  String cell(List<String> row, int index) =>
      index >= 0 && index < row.length ? row[index].trim() : '';

  final todos = <TodoItem>[];
  var skipped = 0;
  for (final row in rows.skip(1)) {
    final title = cell(row, titleCol);
    if (title.isEmpty) {
      skipped++;
      continue;
    }
    final status = cell(row, statusCol).toLowerCase();
    final done = status == 'completed' || status == 'true' || status == 'done' || status == '1';
    final listName = cell(row, listCol);
    final id = newId();
    todos.add(TodoItem(
      id: id,
      title: title,
      category: categoryKeyOf(listName.isEmpty ? defaultCategory : listName),
      notes: cell(row, notesCol),
      startDate: _parseDate(cell(row, startCol)),
      dueDate: _parseDate(cell(row, dueCol)),
      repeat: _parseRepeat(cell(row, repeatCol)),
      completed: done,
      completedAt: done ? stamp : null,
      createdAt: stamp,
      updatedAt: stamp,
    ));
    for (final step in cell(row, stepsCol).split(RegExp(r'[;\n]'))) {
      final stepTitle = step.trim();
      if (stepTitle.isEmpty) {
        continue;
      }
      todos.add(TodoItem(
        id: newId(),
        title: stepTitle,
        category: todos.firstWhere((t) => t.id == id).category,
        parentId: id,
        completed: done,
        completedAt: done ? stamp : null,
        createdAt: stamp,
        updatedAt: stamp,
      ));
    }
  }
  return CsvImportResult(todos: todos, skipped: skipped);
}
